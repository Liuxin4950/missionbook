package chat.liuxin.missionbook;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.transaction.annotation.Transactional;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

import java.util.UUID;

import static org.hamcrest.Matchers.hasSize;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.patch;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * 真实 PostgreSQL 全链路集成测试：覆盖注册、登录、多设备同步红线、Refresh Token 轮换与重放检测、
 * 资料更新、改密、按设备踢出、单端/全端登出、禁用拦截以及跨用户设备隔离。
 *
 * <p>测试类标注 {@code @Transactional}，每条用例结束自动回滚，不在真实库留下测试数据。
 */
@SpringBootTest
@AutoConfigureMockMvc
@Transactional
class UserAuthFlowIntegrationTests {

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private ObjectMapper objectMapper;

    @Autowired
    private JdbcClient jdbcClient;

    @Test
    void fullAuthProfileAndDeviceLifecycleAgainstRealPostgres() throws Exception {
        String email = "flow-" + UUID.randomUUID() + "@example.com";
        String initialPassword = "Password123";
        String updatedPassword = "NewPassword456";
        String deviceA = "device-a-" + UUID.randomUUID();
        String deviceB = "device-b-" + UUID.randomUUID();

        // 1. 注册（含大小写与空白归一化）+ 重复注册 409
        mockMvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "email": "  %s  ",
                                  "password": "%s",
                                  "nickname": "初始昵称"
                                }
                                """.formatted(email.toUpperCase(), initialPassword)))
                .andExpect(status().isCreated())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.email").value(email))
                .andExpect(jsonPath("$.nickname").value("初始昵称"))
                .andExpect(jsonPath("$.role").value("USER"))
                .andExpect(jsonPath("$.status").value("ACTIVE"))
                .andExpect(jsonPath("$.passwordHash").doesNotExist());

        mockMvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "email": "%s",
                                  "password": "%s"
                                }
                                """.formatted(email, initialPassword)))
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value("CONFLICT"));

        // 2. 错误密码登录 -> 401
        mockMvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "email": "%s",
                                  "password": "WrongPassword999",
                                  "deviceId": "%s",
                                  "deviceName": "Pixel 9",
                                  "platform": "Android"
                                }
                                """.formatted(email, deviceA)))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("UNAUTHENTICATED"));

        // 3. 设备 A 首次登录 -> syncEnabled 必须默认 false（红线）
        JsonNode loginA1 = loginAndReadJson(email, initialPassword, deviceA, "Pixel 9", "Android");
        String accessA1 = loginA1.path("accessToken").asString();
        String refreshA1 = loginA1.path("refreshToken").asString();
        assertNotNull(accessA1);
        assertFalse(loginA1.path("device").path("syncEnabled").asBoolean());

        // 4. 未携带 Token 访问 /me -> 401；携带有效 Token -> 200
        mockMvc.perform(get("/api/v1/users/me"))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("UNAUTHENTICATED"));

        mockMvc.perform(get("/api/v1/users/me")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + accessA1))
                .andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.email").value(email))
                .andExpect(jsonPath("$.nickname").value("初始昵称"));

        // 5. 更新昵称
        mockMvc.perform(patch("/api/v1/users/me")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + accessA1)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"nickname\":\"  新昵称  \"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.nickname").value("新昵称"));

        // 6. 显式开启设备 A 云端同步授权
        mockMvc.perform(patch("/api/v1/users/me/devices/{deviceId}/sync", deviceA)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + accessA1)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"syncEnabled\":true}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.deviceId").value(deviceA))
                .andExpect(jsonPath("$.syncEnabled").value(true))
                .andExpect(jsonPath("$.currentDevice").value(true));

        // 7. 设备 A 重新登录：设备名更新，syncEnabled 保持 true，旧 refreshA1 被作废
        JsonNode loginA2 = loginAndReadJson(email, initialPassword, deviceA, "Pixel 9 Pro", "android");
        String accessA2 = loginA2.path("accessToken").asString();
        String refreshA2 = loginA2.path("refreshToken").asString();
        assertNotEquals(refreshA1, refreshA2);
        mockMvc.perform(get("/api/v1/users/me/devices")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + accessA2))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(1)))
                .andExpect(jsonPath("$[0].deviceName").value("Pixel 9 Pro"))
                .andExpect(jsonPath("$[0].syncEnabled").value(true));

        // 8. 设备 B 首次登录 -> 设备 B 的 syncEnabled 仍为 false，与设备 A 互不影响
        JsonNode loginB1 = loginAndReadJson(email, initialPassword, deviceB, "Windows 台式机", "windows");
        String refreshB1 = loginB1.path("refreshToken").asString();
        assertFalse(loginB1.path("device").path("syncEnabled").asBoolean());

        mockMvc.perform(get("/api/v1/users/me/devices")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + accessA2))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$", hasSize(2)));

        // 9. Refresh Token 轮换 + 重放检测
        MvcResult refreshBResult = mockMvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "refreshToken": "%s",
                                  "deviceId": "%s"
                                }
                                """.formatted(refreshB1, deviceB)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.tokenType").value("Bearer"))
                .andReturn();
        JsonNode refreshedB = objectMapper.readTree(refreshBResult.getResponse().getContentAsString());
        String refreshB2 = refreshedB.path("refreshToken").asString();
        assertNotEquals(refreshB1, refreshB2);

        // 重放已轮换的 refreshB1 -> 401，且触发设备 B 防御性全量吊销（连带新签发的 refreshB2 也失效）
        mockMvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "refreshToken": "%s",
                                  "deviceId": "%s"
                                }
                                """.formatted(refreshB1, deviceB)))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("UNAUTHENTICATED"));

        mockMvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "refreshToken": "%s",
                                  "deviceId": "%s"
                                }
                                """.formatted(refreshB2, deviceB)))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("UNAUTHENTICATED"));

        // 10. 设备 B 重新登录后，在设备 A 上修改密码：旧密码错误 -> 403 INVALID_CURRENT_PASSWORD；正确改密 -> 204 且自动踢掉设备 B
        JsonNode loginB2 = loginAndReadJson(email, initialPassword, deviceB, "Windows 台式机", "windows");
        String refreshB3 = loginB2.path("refreshToken").asString();

        mockMvc.perform(put("/api/v1/users/me/password")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + accessA2)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "currentPassword": "WrongCurrentPassword",
                                  "newPassword": "%s"
                                }
                                """.formatted(updatedPassword)))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("INVALID_CURRENT_PASSWORD"));

        mockMvc.perform(put("/api/v1/users/me/password")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + accessA2)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "currentPassword": "%s",
                                  "newPassword": "%s"
                                }
                                """.formatted(initialPassword, updatedPassword)))
                .andExpect(status().isNoContent());

        // 改密后：设备 B 会话已被吊销，旧密码不能登录，新密码可以登录
        mockMvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "refreshToken": "%s",
                                  "deviceId": "%s"
                                }
                                """.formatted(refreshB3, deviceB)))
                .andExpect(status().isUnauthorized());

        mockMvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "email": "%s",
                                  "password": "%s",
                                  "deviceId": "%s",
                                  "deviceName": "Windows 台式机",
                                  "platform": "windows"
                                }
                                """.formatted(email, initialPassword, deviceB)))
                .andExpect(status().isUnauthorized());

        JsonNode loginBNewPass = loginAndReadJson(email, updatedPassword, deviceB, "Windows 台式机", "windows");
        String refreshB4 = loginBNewPass.path("refreshToken").asString();

        // 旧会话不能借同一设备的新登录恢复访问，也不能吊销新会话。
        mockMvc.perform(get("/api/v1/users/me")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + loginB2.path("accessToken").asString()))
                .andExpect(status().isUnauthorized());
        mockMvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {"refreshToken":"%s","deviceId":"%s"}
                                """.formatted(refreshB3, deviceB)))
                .andExpect(status().isUnauthorized());
        mockMvc.perform(get("/api/v1/users/me")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + loginBNewPass.path("accessToken").asString()))
                .andExpect(status().isOk());

        // 11. 在设备 A 上远程吊销设备 B 会话
        mockMvc.perform(post("/api/v1/users/me/devices/{deviceId}/revoke", deviceB)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + accessA2))
                .andExpect(status().isNoContent());

        mockMvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "refreshToken": "%s",
                                  "deviceId": "%s"
                                }
                                """.formatted(refreshB4, deviceB)))
                .andExpect(status().isUnauthorized());

        // 12. 单端登出与全端登出
        mockMvc.perform(post("/api/v1/auth/logout")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + accessA2))
                .andExpect(status().isNoContent());

        mockMvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "refreshToken": "%s",
                                  "deviceId": "%s"
                                }
                                """.formatted(refreshA2, deviceA)))
                .andExpect(status().isUnauthorized());

        JsonNode loginA3 = loginAndReadJson(email, updatedPassword, deviceA, "Pixel 9 Pro", "android");
        JsonNode loginB5 = loginAndReadJson(email, updatedPassword, deviceB, "Windows 台式机", "windows");

        mockMvc.perform(post("/api/v1/auth/logout-all")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + loginA3.path("accessToken").asString()))
                .andExpect(status().isNoContent());

        mockMvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "refreshToken": "%s",
                                  "deviceId": "%s"
                                }
                                """.formatted(loginA3.path("refreshToken").asString(), deviceA)))
                .andExpect(status().isUnauthorized());

        mockMvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "refreshToken": "%s",
                                  "deviceId": "%s"
                                }
                                """.formatted(loginB5.path("refreshToken").asString(), deviceB)))
                .andExpect(status().isUnauthorized());
    }

    @Test
    void disabledAccountCannotLoginRefreshOrAccessProfile() throws Exception {
        String email = "disabled-" + UUID.randomUUID() + "@example.com";
        String password = "Password123";
        String deviceId = "dev-" + UUID.randomUUID();

        register(email, password);
        JsonNode login = loginAndReadJson(email, password, deviceId, "Web Browser", "web");
        String accessToken = login.path("accessToken").asString();
        String refreshToken = login.path("refreshToken").asString();

        jdbcClient.sql("UPDATE users SET status = 'DISABLED' WHERE email = :email")
                .param("email", email)
                .update();

        mockMvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "email": "%s",
                                  "password": "%s",
                                  "deviceId": "%s",
                                  "deviceName": "Web Browser",
                                  "platform": "web"
                                }
                                """.formatted(email, password, deviceId)))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("FORBIDDEN"));

        mockMvc.perform(get("/api/v1/users/me")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + accessToken))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("FORBIDDEN"));

        // 禁用账号改密返回明确的 ACCOUNT_DISABLED，而不是误报当前密码错误
        mockMvc.perform(put("/api/v1/users/me/password")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + accessToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "currentPassword": "%s",
                                  "newPassword": "NewPassword456"
                                }
                                """.formatted(password)))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("ACCOUNT_DISABLED"));

        mockMvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "refreshToken": "%s",
                                  "deviceId": "%s"
                                }
                                """.formatted(refreshToken, deviceId)))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("FORBIDDEN"));
    }

    @Test
    void crossUserDeviceIsolationPreventsAccessingOtherUsersDevice() throws Exception {
        String user1Email = "u1-" + UUID.randomUUID() + "@example.com";
        String user2Email = "u2-" + UUID.randomUUID() + "@example.com";
        String device1 = "d1-" + UUID.randomUUID();
        String device2 = "d2-" + UUID.randomUUID();

        register(user1Email, "Password123");
        register(user2Email, "Password123");

        JsonNode login1 = loginAndReadJson(user1Email, "Password123", device1, "MacBook", "macos");
        JsonNode login2 = loginAndReadJson(user2Email, "Password123", device2, "iPhone", "ios");

        // 用户 1 尝试操作用户 2 的设备 -> 404
        mockMvc.perform(patch("/api/v1/users/me/devices/{deviceId}/sync", device2)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + login1.path("accessToken").asString())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"syncEnabled\":true}"))
                .andExpect(status().isNotFound())
                .andExpect(jsonPath("$.code").value("NOT_FOUND"));

        mockMvc.perform(post("/api/v1/users/me/devices/{deviceId}/revoke", device2)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + login1.path("accessToken").asString()))
                .andExpect(status().isNotFound())
                .andExpect(jsonPath("$.code").value("NOT_FOUND"));

        // 用户 2 的会话不受影响，可正常刷新
        mockMvc.perform(post("/api/v1/auth/refresh")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "refreshToken": "%s",
                                  "deviceId": "%s"
                                }
                                """.formatted(login2.path("refreshToken").asString(), device2)))
                .andExpect(status().isOk());
    }

    private void register(String email, String password) throws Exception {
        mockMvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "email": "%s",
                                  "password": "%s"
                                }
                                """.formatted(email, password)))
                .andExpect(status().isCreated());
    }

    private JsonNode loginAndReadJson(
            String email, String password, String deviceId, String deviceName, String platform) throws Exception {
        MvcResult result = mockMvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "email": "%s",
                                  "password": "%s",
                                  "deviceId": "%s",
                                  "deviceName": "%s",
                                  "platform": "%s"
                                }
                                """.formatted(email, password, deviceId, deviceName, platform)))
                .andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.tokenType").value("Bearer"))
                .andReturn();
        return objectMapper.readTree(result.getResponse().getContentAsString());
    }
}
