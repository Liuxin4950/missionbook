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
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.patch;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * 任务同步模块与用户设备授权红线的真实 PostgreSQL 全链路集成测试（自动回滚）。
 */
@SpringBootTest
@AutoConfigureMockMvc
@Transactional
class MissionSyncIntegrationTests {

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private ObjectMapper objectMapper;

    @Autowired
    private JdbcClient jdbcClient;

    @Test
    void enforcesSyncEnabledRedLineAndSupportsOptimisticConcurrencyAndTombstones() throws Exception {
        String email = "sync-" + UUID.randomUUID() + "@example.com";
        String deviceA = "sync-dev-a-" + UUID.randomUUID();
        String deviceB = "sync-dev-b-" + UUID.randomUUID();
        String missionId = "mission-" + UUID.randomUUID();

        // 未登录访问同步 -> 401
        mockMvc.perform(get("/api/v1/sync/missions"))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("UNAUTHENTICATED"));

        register(email, "Password123");
        String tokenA = login(email, "Password123", deviceA, "Android Phone", "android");
        String tokenB = login(email, "Password123", deviceB, "Windows PC", "windows");

        // 红线验证：新登录设备 syncEnabled 默认 false -> 读写同步均返回 403 SYNC_NOT_AUTHORIZED
        mockMvc.perform(get("/api/v1/sync/missions")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("SYNC_NOT_AUTHORIZED"));

        mockMvc.perform(put("/api/v1/sync/missions/{id}", missionId)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(writePayload(0, "未授权时禁止上传", "2026-12-21")))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("SYNC_NOT_AUTHORIZED"));

        // 显式开启设备 A 与设备 B 的同步授权
        setSyncEnabled(tokenA, deviceA, true);
        setSyncEnabled(tokenB, deviceB, true);

        // 1. 设备 A 上传新任务（baseRevision=0 -> revision=1）
        mockMvc.perform(put("/api/v1/sync/missions/{id}", missionId)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(writePayload(0, "整理架构文档", "2026-12-21")))
                .andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.id").value(missionId))
                .andExpect(jsonPath("$.revision").value(1))
                .andExpect(jsonPath("$.task.title").value("整理架构文档"));

        // 2. 相同内容幂等重试（baseRevision=0）-> 仍返回 revision=1，不产生冲突
        mockMvc.perform(put("/api/v1/sync/missions/{id}", missionId)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(writePayload(0, "整理架构文档", "2026-12-21")))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.revision").value(1));

        // 3. 设备 B 拉取到设备 A 上传的快照
        mockMvc.perform(get("/api/v1/sync/missions")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenB))
                .andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.missions", hasSize(1)))
                .andExpect(jsonPath("$.missions[0].id").value(missionId))
                .andExpect(jsonPath("$.missions[0].revision").value(1))
                .andExpect(jsonPath("$.missions[0].task.title").value("整理架构文档"));

        // 4. 设备 B 基于 revision=1 更新为 revision=2
        mockMvc.perform(put("/api/v1/sync/missions/{id}", missionId)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenB)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(writePayload(1, "整理架构文档 v2", "2026-12-22")))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.revision").value(2));

        // 5. 设备 A 拿落后版本 baseRevision=1 写入不同内容 -> 409 CONFLICT
        mockMvc.perform(put("/api/v1/sync/missions/{id}", missionId)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(writePayload(1, "冲突标题", "2026-12-23")))
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value("CONFLICT"));

        // 6. 删除任务写入墓碑（task=null, baseRevision=2 -> revision=3）
        mockMvc.perform(put("/api/v1/sync/missions/{id}", missionId)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"baseRevision\":2,\"task\":null}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.revision").value(3))
                .andExpect(jsonPath("$.task").isEmpty());

        // 6.1 墓碑不可被普通快照复活（baseRevision=0 重新插入同 id -> 409）
        mockMvc.perform(put("/api/v1/sync/missions/{id}", missionId)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(writePayload(0, "试图复活墓碑", "2026-12-24")))
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value("CONFLICT"));

        // 6.2 远程踢出设备 B 后，其未过期 Access Token 立即失去同步权限（无需等待 JWT 过期）
        mockMvc.perform(post("/api/v1/users/me/devices/{deviceId}/revoke", deviceB)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isNoContent());
        mockMvc.perform(get("/api/v1/sync/missions")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenB))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("UNAUTHENTICATED"));

        // 7. 显式关闭设备 A 同步授权后，立即恢复拦截 -> 403 SYNC_NOT_AUTHORIZED
        setSyncEnabled(tokenA, deviceA, false);
        mockMvc.perform(get("/api/v1/sync/missions")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("SYNC_NOT_AUTHORIZED"));
    }

    @Test
    void paginatesIsolatesAccountsRejectsMalformedRequestsAndDisabledAccounts() throws Exception {
        String emailA = "sync-page-" + UUID.randomUUID() + "@example.com";
        String emailB = "sync-other-" + UUID.randomUUID() + "@example.com";
        String deviceA = "sync-page-a-" + UUID.randomUUID();
        String deviceB = "sync-other-b-" + UUID.randomUUID();
        register(emailA, "Password123");
        register(emailB, "Password123");
        String tokenA = login(emailA, "Password123", deviceA, "Android Phone", "android");
        String tokenB = login(emailB, "Password123", deviceB, "Windows PC", "windows");
        setSyncEnabled(tokenA, deviceA, true);
        setSyncEnabled(tokenB, deviceB, true);

        // 非法 id -> 400 BAD_REQUEST
        mockMvc.perform(put("/api/v1/sync/missions/{id}", "bad.id")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(writePayload(0, "非法编号", "2026-12-21")))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.code").value("BAD_REQUEST"));

        // 请求体超过 2 MiB -> 413 PAYLOAD_TOO_LARGE
        String oversized = "{\"baseRevision\":0,\"task\":null,\"padding\":\""
                + "x".repeat(2 * 1024 * 1024) + "\"}";
        mockMvc.perform(put("/api/v1/sync/missions/{id}", "mission-oversized")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(oversized))
                .andExpect(status().isPayloadTooLarge())
                .andExpect(jsonPath("$.code").value("PAYLOAD_TOO_LARGE"));

        // 上传 13 条，验证 12 条分页与游标续页
        for (int index = 0; index < 13; index++) {
            String id = "mission-page-%02d".formatted(index);
            mockMvc.perform(put("/api/v1/sync/missions/{id}", id)
                            .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                            .contentType(MediaType.APPLICATION_JSON)
                            .content(writePayload(0, "分页任务 " + index, "2026-12-21")))
                    .andExpect(status().isOk());
        }
        mockMvc.perform(get("/api/v1/sync/missions")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.missions", hasSize(12)))
                .andExpect(jsonPath("$.nextAfter").value("mission-page-11"));
        mockMvc.perform(get("/api/v1/sync/missions")
                        .param("after", "mission-page-11")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.missions", hasSize(1)))
                .andExpect(jsonPath("$.missions[0].id").value("mission-page-12"))
                .andExpect(jsonPath("$.nextAfter").isEmpty());

        // 跨用户隔离：另一个账号看不到上述任务
        mockMvc.perform(get("/api/v1/sync/missions")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenB))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.missions", hasSize(0)));

        // 账号被停用 -> 403 ACCOUNT_DISABLED（与设备未授权区分）
        jdbcClient.sql("UPDATE users SET status = 'DISABLED' WHERE email = :email")
                .param("email", emailA)
                .update();
        mockMvc.perform(get("/api/v1/sync/missions")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("ACCOUNT_DISABLED"));
    }

    private void register(String email, String password) throws Exception {
        mockMvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"email\":\"%s\",\"password\":\"%s\"}".formatted(email, password)))
                .andExpect(status().isCreated());
    }

    private String login(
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
                .andReturn();
        JsonNode json = objectMapper.readTree(result.getResponse().getContentAsString());
        return json.path("accessToken").asString();
    }

    private void setSyncEnabled(String accessToken, String deviceId, boolean enabled) throws Exception {
        mockMvc.perform(patch("/api/v1/users/me/devices/{deviceId}/sync", deviceId)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + accessToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"syncEnabled\":" + enabled + "}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.syncEnabled").value(enabled));
    }

    private static String writePayload(long baseRevision, String title, String scheduledDate) {
        return """
                {
                  "baseRevision": %d,
                  "task": {
                    "title": "%s",
                    "description": "任务说明",
                    "why": "保持前后端契约一致",
                    "location": "工作室",
                    "verificationPolicy": "OPTIONAL_EVIDENCE",
                    "scheduledDate": "%s",
                    "timeZone": "Asia/Shanghai",
                    "plannedDurationMinutes": 45,
                    "objective": "完成任务快照校验",
                    "steps": ["编写用例", "执行验证"],
                    "verificationCriteria": "测试全部通过",
                    "notes": "备注内容",
                    "createdAt": 1766200000000,
                    "cancelledAt": null
                  }
                }
                """.formatted(baseRevision, title, scheduledDate);
    }
}
