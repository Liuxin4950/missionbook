package chat.liuxin.missionbook;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.transaction.annotation.Transactional;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.Base64;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.zip.GZIPOutputStream;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.head;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.patch;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * 统一分域同步（{@code /api/v2/sync}）的真实 PostgreSQL 全链路集成测试：
 * 覆盖多域原子提交、正交域零冲突、幂等重试、跨域附件 GC、按域清理以及模型配置开关与擦除。
 */
@SpringBootTest
@AutoConfigureMockMvc
@Transactional
class DomainSyncIntegrationTests {

    private static final String SCHEMA_FINGERPRINT = "a".repeat(64);

    @DynamicPropertySource
    static void storageDirectory(DynamicPropertyRegistry registry) throws IOException {
        var directory = Files.createTempDirectory("missionbook-domain-sync-");
        registry.add("missionbook.sync.storage-dir", directory::toString);
    }

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private ObjectMapper objectMapper;

    @Test
    void enforcesAuthOrthogonalDomainsAtomicCommitAndModelConfig() throws Exception {
        String email = "domain-" + UUID.randomUUID() + "@example.com";
        String deviceA = "dev-a-" + UUID.randomUUID();
        String deviceB = "dev-b-" + UUID.randomUUID();
        register(email, "Password123");
        String tokenA = login(email, "Password123", deviceA, "Phone", "android");
        String tokenB = login(email, "Password123", deviceB, "Desktop", "windows");

        // 未登录 -> 401 且带 no-store
        mockMvc.perform(get("/api/v2/sync/head"))
                .andExpect(status().isUnauthorized())
                .andExpect(header().string(HttpHeaders.CACHE_CONTROL, "no-store"))
                .andExpect(jsonPath("$.code").value("UNAUTHENTICATED"));

        // 新设备默认未授权 -> 403
        mockMvc.perform(get("/api/v2/sync/head")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("SYNC_NOT_AUTHORIZED"));

        authorizeDevice(tokenA, deviceA);
        authorizeDevice(tokenB, deviceB);

        // 初始空头视图
        mockMvc.perform(get("/api/v2/sync/head")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.domains").isEmpty())
                .andExpect(jsonPath("$.fileBytes").value(0))
                .andExpect(jsonPath("$.modelConfig.enabled").value(false))
                .andExpect(jsonPath("$.modelConfig.version").value(0));

        // 1. 手机原子提交 goals + tasks（带附件）
        byte[] taskFile = "task-evidence".getBytes(StandardCharsets.UTF_8);
        String taskFileSha = sha256(taskFile);
        mockMvc.perform(put("/api/v2/sync/files/{sha}", taskFileSha)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_OCTET_STREAM)
                        .content(taskFile))
                .andExpect(status().isOk());

        byte[] goalsV1 = gzipDomain("goals", deviceA, Map.of("goals", List.of(Map.of("id", "g1"))), List.of());
        byte[] tasksV1 = gzipDomain("tasks", deviceA, Map.of("missions", List.of(Map.of("id", "m1"))),
                List.of(Map.of("key", "evidence/1", "bytes", taskFile.length, "sha256", taskFileSha)));
        String commit1 = "c1-" + UUID.randomUUID();

        mockMvc.perform(put("/api/v2/sync/commit")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(commitPayload(commit1, deviceA, false, Map.of(
                                "goals", uploadEntry(0, goalsV1),
                                "tasks", uploadEntry(0, tasksV1)), Map.of())))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.committed.goals.version").value(1))
                .andExpect(jsonPath("$.committed.tasks.version").value(1))
                .andExpect(jsonPath("$.head.fileBytes").value(taskFile.length));

        // 相同 commitId 幂等重试返回原版本
        mockMvc.perform(put("/api/v2/sync/commit")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(commitPayload(commit1, deviceA, false, Map.of(
                                "goals", uploadEntry(0, goalsV1),
                                "tasks", uploadEntry(0, tasksV1)), Map.of())))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.committed.goals.version").value(1))
                .andExpect(jsonPath("$.committed.tasks.version").value(1));

        // 2. 电脑正交提交 sessions（即使不感知 goals/tasks 也不发生 409）
        byte[] sessionFile = "session-img".getBytes(StandardCharsets.UTF_8);
        String sessionFileSha = sha256(sessionFile);
        mockMvc.perform(put("/api/v2/sync/files/{sha}", sessionFileSha)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenB)
                        .contentType(MediaType.APPLICATION_OCTET_STREAM)
                        .content(sessionFile))
                .andExpect(status().isOk());

        byte[] sessionsV1 = gzipDomain("sessions", deviceB,
                Map.of("assistant_sessions", List.of(Map.of("id", "s1"))),
                List.of(Map.of("key", "sessions/1", "bytes", sessionFile.length, "sha256", sessionFileSha)));
        mockMvc.perform(put("/api/v2/sync/commit")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenB)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(commitPayload("c2-" + UUID.randomUUID(), deviceB, false,
                                Map.of("sessions", uploadEntry(0, sessionsV1)), Map.of())))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.committed.sessions.version").value(1))
                .andExpect(jsonPath("$.head.domains.tasks.version").value(1));

        // 3. 手机紧接着基于 tasks=1 提交 tasks=2：因为 sessions 正交，零冲突！
        byte[] tasksV2 = gzipDomain("tasks", deviceA, Map.of("missions", List.of(Map.of("id", "m1"), Map.of("id", "m2"))),
                List.of(Map.of("key", "evidence/1", "bytes", taskFile.length, "sha256", taskFileSha)));
        mockMvc.perform(put("/api/v2/sync/commit")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(commitPayload("c3-" + UUID.randomUUID(), deviceA, false,
                                Map.of("tasks", uploadEntry(1, tasksV2)), Map.of())))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.committed.tasks.version").value(2));

        // 4. 下载单域快照校验字节一致
        mockMvc.perform(get("/api/v2/sync/domains/sessions/snapshots/1")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenB))
                .andExpect(status().isOk())
                .andExpect(content().bytes(sessionsV1));

        // 5. 单独清理云端 sessions：裁剪 sessions 历史并回收 sessionFile，但保留 taskFile！
        byte[] sessionsEmpty = gzipDomain("sessions", deviceB, Map.of("assistant_sessions", List.of()), List.of());
        mockMvc.perform(put("/api/v2/sync/commit")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenB)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(commitPayload("c4-" + UUID.randomUUID(), deviceB, true,
                                Map.of("sessions", uploadEntry(1, sessionsEmpty)), Map.of())))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.committed.sessions.version").value(2))
                .andExpect(jsonPath("$.committed.sessions.historyCount").value(1))
                .andExpect(jsonPath("$.head.fileBytes").value(taskFile.length));

        mockMvc.perform(head("/api/v2/sync/files/{sha}", sessionFileSha)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenB))
                .andExpect(status().isNotFound());
        mockMvc.perform(head("/api/v2/sync/files/{sha}", taskFileSha)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isOk());

        // 6. 统一控制器内的模型配置同步：开启、写入、关闭立即擦除
        mockMvc.perform(patch("/api/v2/sync/model-config/settings")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"enabled\":true}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.enabled").value(true))
                .andExpect(jsonPath("$.version").value(1));

        mockMvc.perform(put("/api/v2/sync/model-config")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"baseVersion\":1,\"payload\":{\"providers\":[{\"id\":\"p1\"}]}}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.version").value(2))
                .andExpect(jsonPath("$.payload.providers[0].id").value("p1"));

        mockMvc.perform(patch("/api/v2/sync/model-config/settings")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"enabled\":false}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.enabled").value(false))
                .andExpect(jsonPath("$.version").value(3))
                .andExpect(jsonPath("$.payload").doesNotExist());

        // 旧版 /v1 同步路由彻底下线
        mockMvc.perform(get("/api/v1/sync/snapshots/head")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isNotFound());
        mockMvc.perform(get("/api/v1/sync/missions")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isNotFound());
    }

    private void register(String email, String password) throws Exception {
        mockMvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(Map.of(
                                "email", email,
                                "password", password,
                                "nickname", "Tester"))))
                .andExpect(status().isCreated());
    }

    private String login(String email, String password, String deviceId, String deviceName, String platform)
            throws Exception {
        MvcResult result = mockMvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(objectMapper.writeValueAsString(Map.of(
                                "email", email,
                                "password", password,
                                "deviceId", deviceId,
                                "deviceName", deviceName,
                                "platform", platform))))
                .andExpect(status().isOk())
                .andReturn();
        JsonNode node = objectMapper.readTree(result.getResponse().getContentAsString());
        String token = node.get("accessToken").asString();
        assertThat(token).isNotBlank();
        return token;
    }

    private void authorizeDevice(String token, String deviceId) throws Exception {
        mockMvc.perform(patch("/api/v1/users/me/devices/{deviceId}/sync", deviceId)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + token)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"syncEnabled\":true}"))
                .andExpect(status().isOk());
    }

    private String commitPayload(
            String commitId,
            String deviceId,
            boolean cleanup,
            Map<String, Object> domains,
            Map<String, Object> pruneDomains) throws Exception {
        Map<String, Object> root = new LinkedHashMap<>();
        root.put("commitId", commitId);
        root.put("deviceId", deviceId);
        root.put("schemaVersion", 21);
        root.put("schemaFingerprint", SCHEMA_FINGERPRINT);
        root.put("cleanup", cleanup);
        if (!domains.isEmpty()) root.put("domains", domains);
        if (!pruneDomains.isEmpty()) root.put("pruneDomains", pruneDomains);
        return objectMapper.writeValueAsString(root);
    }

    private Map<String, Object> uploadEntry(long baseVersion, byte[] gzipBytes) throws Exception {
        return Map.of(
                "baseVersion", baseVersion,
                "sha256", sha256(gzipBytes),
                "gzipBase64", Base64.getEncoder().encodeToString(gzipBytes));
    }

    private byte[] gzipDomain(
            String domain,
            String deviceId,
            Map<String, Object> tables,
            List<Map<String, Object>> attachments) throws Exception {
        Map<String, Object> doc = new LinkedHashMap<>();
        doc.put("format", "mission-book-domain-snapshot");
        doc.put("formatVersion", 2);
        doc.put("domain", domain);
        doc.put("schemaVersion", 21);
        doc.put("schemaFingerprint", SCHEMA_FINGERPRINT);
        doc.put("deviceId", deviceId);
        doc.put("createdAt", "2026-01-01T00:00:00Z");
        doc.put("tables", tables);
        doc.put("attachments", attachments);
        byte[] json = objectMapper.writeValueAsBytes(doc);
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        try (GZIPOutputStream gzip = new GZIPOutputStream(out)) {
            gzip.write(json);
        }
        return out.toByteArray();
    }

    private static String sha256(byte[] bytes) throws Exception {
        return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes));
    }
}
