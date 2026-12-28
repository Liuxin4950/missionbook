package chat.liuxin.missionbook;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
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
 * 整库快照与附件同步的真实 PostgreSQL 全链路集成测试。
 */
@SpringBootTest
@AutoConfigureMockMvc
@Transactional
class SnapshotSyncIntegrationTests {

    private static final String SCHEMA_FINGERPRINT = "a".repeat(64);

    @DynamicPropertySource
    static void storageDirectory(DynamicPropertyRegistry registry) throws IOException {
        var directory = Files.createTempDirectory("missionbook-sync-storage-");
        registry.add("missionbook.sync.storage-dir", directory::toString);
    }

    @Autowired
    private MockMvc mockMvc;

    @Autowired
    private ObjectMapper objectMapper;

    @Autowired
    private JdbcClient jdbcClient;

    @Test
    void enforcesAuthorizationIsolationAndSnapshotLifecycle() throws Exception {
        String emailA = "snap-" + UUID.randomUUID() + "@example.com";
        String emailB = "snap-other-" + UUID.randomUUID() + "@example.com";
        String deviceA = "snap-dev-a-" + UUID.randomUUID();
        String deviceB = "snap-dev-b-" + UUID.randomUUID();
        register(emailA, "Password123");
        register(emailB, "Password123");
        String tokenA = login(emailA, "Password123", deviceA, "Android Phone", "android");
        String tokenB = login(emailB, "Password123", deviceB, "Tablet", "android");

        // 未登录 -> 401
        mockMvc.perform(get("/api/v1/sync/snapshots/head"))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("UNAUTHENTICATED"));
        mockMvc.perform(get("/api/v1/sync/snapshots/1"))
                .andExpect(status().isUnauthorized());
        mockMvc.perform(head("/api/v1/sync/files/" + sha256("x".getBytes(StandardCharsets.UTF_8))))
                .andExpect(status().isUnauthorized());

        // 新设备默认未授权 -> 403 SYNC_NOT_AUTHORIZED
        mockMvc.perform(get("/api/v1/sync/snapshots/head")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("SYNC_NOT_AUTHORIZED"));
        mockMvc.perform(put("/api/v1/sync/snapshots")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("SYNC_NOT_AUTHORIZED"));

        setSyncEnabled(tokenA, deviceA, true);
        setSyncEnabled(tokenB, deviceB, true);

        // 空账号 head 返回 204
        mockMvc.perform(get("/api/v1/sync/snapshots/head")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isNoContent())
                .andExpect(header().string("Cache-Control", "no-store"));

        // 附件上传、HEAD/GET、幂等重复上传
        byte[] fileBytes = "图片原件内容".getBytes(StandardCharsets.UTF_8);
        String fileSha = sha256(fileBytes);
        mockMvc.perform(putFile(tokenA, fileSha, fileBytes))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.sha256").value(fileSha))
                .andExpect(jsonPath("$.size").value(fileBytes.length));
        mockMvc.perform(putFile(tokenA, fileSha, fileBytes)).andExpect(status().isOk());
        mockMvc.perform(head("/api/v1/sync/files/{sha}", fileSha)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isOk())
                .andExpect(header().longValue("Content-Length", fileBytes.length));
        mockMvc.perform(get("/api/v1/sync/files/{sha}", fileSha)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isOk())
                .andExpect(content().bytes(fileBytes));

        // 附件 sha256 与路径不符 -> 400
        mockMvc.perform(putFile(tokenA, fileSha, "被篡改".getBytes(StandardCharsets.UTF_8)))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.code").value("BAD_REQUEST"));
        // 单附件超过 20 MiB -> 413
        byte[] oversizedFile = new byte[20 * 1024 * 1024 + 1];
        mockMvc.perform(putFile(tokenA, sha256(oversizedFile), oversizedFile))
                .andExpect(status().isPayloadTooLarge())
                .andExpect(jsonPath("$.code").value("PAYLOAD_TOO_LARGE"));

        // 快照 manifest 引用未上传附件 -> 400 拒绝
        byte[] missingBytes = "从未上传的附件".getBytes(StandardCharsets.UTF_8);
        String missingSha = sha256(missingBytes);
        byte[] missingAttachment = snapshotBytes(List.of(attachment(missingSha, missingBytes.length)),
                21, SCHEMA_FINGERPRINT, deviceA);
        mockMvc.perform(uploadSnapshot(tokenA, 0, "upload-missing-" + UUID.randomUUID(),
                        missingAttachment, 21, SCHEMA_FINGERPRINT, deviceA))
                .andExpect(status().isBadRequest());

        // 已上传附件的清单大小必须准确；磁盘文件损坏时不得接受无法恢复的快照。
        byte[] wrongSize = snapshotBytes(List.of(attachment(fileSha, fileBytes.length + 1)),
                21, SCHEMA_FINGERPRINT, deviceA);
        mockMvc.perform(uploadSnapshot(tokenA, 0, "upload-size-" + UUID.randomUUID(),
                        wrongSize, 21, SCHEMA_FINGERPRINT, deviceA))
                .andExpect(status().isBadRequest());
        String originalPath = jdbcClient.sql("""
                        SELECT storage_path FROM sync_files
                        WHERE account_id = (SELECT id::text FROM users WHERE email = :email) AND sha256 = :sha
                        """)
                .param("email", emailA).param("sha", fileSha).query(String.class).single();
        jdbcClient.sql("""
                        UPDATE sync_files SET storage_path = :path
                        WHERE account_id = (SELECT id::text FROM users WHERE email = :email) AND sha256 = :sha
                        """)
                .param("path", originalPath + ".missing").param("email", emailA).param("sha", fileSha).update();
        byte[] validManifest = snapshotBytes(List.of(attachment(fileSha, fileBytes.length)),
                21, SCHEMA_FINGERPRINT, deviceA);
        mockMvc.perform(uploadSnapshot(tokenA, 0, "upload-unavailable-" + UUID.randomUUID(),
                        validManifest, 21, SCHEMA_FINGERPRINT, deviceA))
                .andExpect(status().isServiceUnavailable());
        jdbcClient.sql("""
                        UPDATE sync_files SET storage_path = :path
                        WHERE account_id = (SELECT id::text FROM users WHERE email = :email) AND sha256 = :sha
                        """)
                .param("path", originalPath).param("email", emailA).param("sha", fileSha).update();

        // 快照 sha256 不符 -> 400
        byte[] snapshot = snapshotBytes(List.of(attachment(fileSha, fileBytes.length)), 21,
                SCHEMA_FINGERPRINT, deviceA);
        mockMvc.perform(put("/api/v1/sync/snapshots")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA)
                        .header("X-Base-Version", "0")
                        .header("X-Upload-Id", "upload-sha-" + UUID.randomUUID())
                        .header("X-Device-Id", deviceA)
                        .header("X-Schema-Version", "21")
                        .header("X-Schema-Fingerprint", SCHEMA_FINGERPRINT)
                        .header("X-Snapshot-Sha256", "b".repeat(64))
                        .contentType(MediaType.APPLICATION_OCTET_STREAM)
                        .content(snapshot))
                .andExpect(status().isBadRequest());

        // 非 gzip -> 400
        byte[] notGzip = "not-gzip".getBytes(StandardCharsets.UTF_8);
        mockMvc.perform(uploadSnapshot(tokenA, 0, "upload-gzip-" + UUID.randomUUID(), notGzip, 21,
                        SCHEMA_FINGERPRINT, deviceA))
                .andExpect(status().isBadRequest());

        // JSON 结构不符合客户端契约（tables 非对象 / deviceId 与请求头不一致）-> 400
        byte[] badTables = snapshotBytesWith(
                Map.of("tables", "oops"), List.of(), 21, SCHEMA_FINGERPRINT, deviceA);
        mockMvc.perform(uploadSnapshot(tokenA, 0, "upload-structure-" + UUID.randomUUID(),
                        badTables, 21, SCHEMA_FINGERPRINT, deviceA))
                .andExpect(status().isBadRequest());
        byte[] badDevice = snapshotBytesWith(
                Map.of("tables", Map.of()), List.of(), 21, SCHEMA_FINGERPRINT, "other-device");
        mockMvc.perform(uploadSnapshot(tokenA, 0, "upload-device-" + UUID.randomUUID(),
                        badDevice, 21, SCHEMA_FINGERPRINT, deviceA))
                .andExpect(status().isBadRequest());

        // 正常上传 v1
        String uploadId = "upload-" + UUID.randomUUID();
        mockMvc.perform(uploadSnapshot(tokenA, 0, uploadId, snapshot, 21, SCHEMA_FINGERPRINT, deviceA))
                .andExpect(status().isOk())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.version").value(1))
                .andExpect(jsonPath("$.sha256").value(sha256(snapshot)))
                .andExpect(jsonPath("$.size").value(snapshot.length))
                .andExpect(jsonPath("$.schemaVersion").value(21))
                .andExpect(jsonPath("$.schemaFingerprint").value(SCHEMA_FINGERPRINT))
                .andExpect(jsonPath("$.deviceId").value(deviceA))
                .andExpect(jsonPath("$.createdAt").isNotEmpty());

        // 同一 uploadId 重复提交（即使响应丢失后用旧 baseVersion）返回原结果，不产生新版本
        mockMvc.perform(uploadSnapshot(tokenA, 0, uploadId, snapshot, 21, SCHEMA_FINGERPRINT, deviceA))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.version").value(1));

        // 不同 uploadId 基于旧版本 0 再次上传 -> 409 CONFLICT
        mockMvc.perform(uploadSnapshot(tokenA, 0, "upload-stale-" + UUID.randomUUID(), snapshot,
                        21, SCHEMA_FINGERPRINT, deviceA))
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value("CONFLICT"));

        // head 与下载
        mockMvc.perform(get("/api/v1/sync/snapshots/head")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.version").value(1))
                .andExpect(jsonPath("$.sha256").value(sha256(snapshot)))
                .andExpect(jsonPath("$.schemaVersion").value(21))
                .andExpect(jsonPath("$.deviceId").value(deviceA));
        mockMvc.perform(get("/api/v1/sync/snapshots/1")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isOk())
                .andExpect(header().string("Content-Type", "application/gzip"))
                .andExpect(content().bytes(snapshot));
        mockMvc.perform(get("/api/v1/sync/snapshots/2")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isNotFound());

        // 跨账号隔离：另一个账号看不到快照与附件
        mockMvc.perform(get("/api/v1/sync/snapshots/head")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenB))
                .andExpect(status().isNoContent());
        mockMvc.perform(get("/api/v1/sync/snapshots/1")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenB))
                .andExpect(status().isNotFound());
        mockMvc.perform(head("/api/v1/sync/files/{sha}", fileSha)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenB))
                .andExpect(status().isNotFound());
        mockMvc.perform(get("/api/v1/sync/files/{sha}", fileSha)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenB))
                .andExpect(status().isNotFound());

        // 账号停用 -> 403 ACCOUNT_DISABLED
        jdbcClient.sql("UPDATE users SET status = 'DISABLED' WHERE email = :email")
                .param("email", emailA)
                .update();
        mockMvc.perform(get("/api/v1/sync/snapshots/head")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + tokenA))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.code").value("ACCOUNT_DISABLED"));
    }

    @Test
    void cleanupRequiresCurrentVersionAndPrunesOnlyThisAccountsHistory() throws Exception {
        String device = "snap-dev-" + UUID.randomUUID();
        String email = "cleanup-" + UUID.randomUUID() + "@example.com";
        register(email, "Password123");
        String token = login(email, "Password123", device, "Android Phone", "android");
        String endpoint = "/api/v1/sync/storage";
        mockMvc.perform(get(endpoint).header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                .andExpect(status().isForbidden());
        setSyncEnabled(token, device, true);
        byte[] file = "obsolete".getBytes(StandardCharsets.UTF_8);
        String hash = sha256(file);
        mockMvc.perform(putFile(token, hash, file)).andExpect(status().isOk());
        byte[] original = snapshotBytes(List.of(attachment(hash, file.length)), 21, SCHEMA_FINGERPRINT, device);
        mockMvc.perform(uploadSnapshot(token, 0, "first", original, 21, SCHEMA_FINGERPRINT, device))
                .andExpect(status().isOk());
        mockMvc.perform(get(endpoint).header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                .andExpect(jsonPath("$.snapshotBytes").value(original.length))
                .andExpect(jsonPath("$.fileBytes").value(file.length));
        String other = "other-" + UUID.randomUUID() + "@example.com";
        register(other, "Password123");
        String otherDevice = "other-dev-" + UUID.randomUUID();
        String otherToken = login(other, "Password123", otherDevice, "Other", "android");
        setSyncEnabled(otherToken, otherDevice, true);
        mockMvc.perform(putFile(otherToken, hash, file)).andExpect(status().isOk());
        mockMvc.perform(get(endpoint).header(HttpHeaders.AUTHORIZATION, "Bearer " + otherToken))
                .andExpect(jsonPath("$.snapshots").value(0));
        byte[] clean = snapshotBytes(List.of(), 21, SCHEMA_FINGERPRINT, device);
        mockMvc.perform(uploadSnapshot(token, 2, "stale", clean, 21, SCHEMA_FINGERPRINT, device, true))
                .andExpect(status().isConflict());
        mockMvc.perform(get("/api/v1/sync/snapshots/1").header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                .andExpect(status().isOk());
        mockMvc.perform(uploadSnapshot(token, 1, "clean", clean, 21, SCHEMA_FINGERPRINT, device, true))
                .andExpect(status().isOk()).andExpect(jsonPath("$.version").value(2));
        mockMvc.perform(get(endpoint).header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                .andExpect(jsonPath("$.version").value(2)).andExpect(jsonPath("$.snapshots").value(1))
                .andExpect(jsonPath("$.fileBytes").value(0));
        mockMvc.perform(get("/api/v1/sync/snapshots/1").header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                .andExpect(status().isNotFound());
        mockMvc.perform(get(endpoint).header(HttpHeaders.AUTHORIZATION, "Bearer " + otherToken))
                .andExpect(jsonPath("$.fileBytes").value(file.length));
    }

    @Test
    void retainsTwentyVersionsAndPrunesUnreferencedFiles() throws Exception {
        String email = "snap-retain-" + UUID.randomUUID() + "@example.com";
        String device = "snap-dev-" + UUID.randomUUID();
        register(email, "Password123");
        String token = login(email, "Password123", device, "Android Phone", "android");
        setSyncEnabled(token, device, true);

        byte[] fileBytes = "被淘汰附件".getBytes(StandardCharsets.UTF_8);
        String fileSha = sha256(fileBytes);
        mockMvc.perform(putFile(token, fileSha, fileBytes)).andExpect(status().isOk());
        byte[] retainedBytes = "仍被保留版本引用的附件".getBytes(StandardCharsets.UTF_8);
        String retainedSha = sha256(retainedBytes);
        mockMvc.perform(putFile(token, retainedSha, retainedBytes)).andExpect(status().isOk());

        // v1 只引用会被淘汰的附件，v2 引用仍在保留窗口内的附件；v3..v22 不再引用。
        byte[] first = snapshotBytes(List.of(attachment(fileSha, fileBytes.length)), 21,
                SCHEMA_FINGERPRINT, device);
        mockMvc.perform(uploadSnapshot(token, 0, "retain-0-" + UUID.randomUUID(), first, 21,
                        SCHEMA_FINGERPRINT, device))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.version").value(1));

        for (int version = 2; version <= 22; version++) {
            byte[] snapshot = snapshotBytes(
                    version == 2
                            ? List.of(attachment(retainedSha, retainedBytes.length))
                            : List.of(),
                    21, SCHEMA_FINGERPRINT, device);
            mockMvc.perform(uploadSnapshot(token, version - 1, "retain-" + version + "-" + UUID.randomUUID(),
                            snapshot, 21, SCHEMA_FINGERPRINT, device))
                    .andExpect(status().isOk())
                    .andExpect(jsonPath("$.version").value(version));
            if (version == 21) {
                // 此时保留窗口为 v2..v21：v1 已被清理，v2 引用的附件仍保留。
                mockMvc.perform(get("/api/v1/sync/snapshots/head")
                                .header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                        .andExpect(status().isOk())
                        .andExpect(jsonPath("$.version").value(21))
                        .andExpect(jsonPath("$.deviceId").value(device));
                mockMvc.perform(get("/api/v1/sync/snapshots/1")
                                .header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                        .andExpect(status().isNotFound());
                mockMvc.perform(get("/api/v1/sync/snapshots/2")
                                .header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                        .andExpect(status().isOk());
                mockMvc.perform(head("/api/v1/sync/files/{sha}", fileSha)
                                .header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                        .andExpect(status().isNotFound());
                mockMvc.perform(get("/api/v1/sync/files/{sha}", retainedSha)
                                .header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                        .andExpect(status().isOk())
                        .andExpect(content().bytes(retainedBytes));
            }
        }

        // 上传 v22 后 v2 也滑出保留窗口，其附件随即回收。
        mockMvc.perform(get("/api/v1/sync/snapshots/head")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.version").value(22));
        mockMvc.perform(get("/api/v1/sync/snapshots/2")
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                .andExpect(status().isNotFound());
        mockMvc.perform(head("/api/v1/sync/files/{sha}", retainedSha)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                .andExpect(status().isNotFound());
        mockMvc.perform(get("/api/v1/sync/files/{sha}", retainedSha)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                .andExpect(status().isNotFound());
    }

    @Test
    @Transactional(propagation = Propagation.NOT_SUPPORTED)
    void concurrentUploadsOnlyOneSucceeds() throws Exception {
        String email = "snap-race-" + UUID.randomUUID() + "@example.com";
        String device = "snap-race-" + UUID.randomUUID();
        register(email, "Password123");
        String token = login(email, "Password123", device, "Android Phone", "android");
        setSyncEnabled(token, device, true);
        byte[] first = snapshotBytes(List.of(), 21, SCHEMA_FINGERPRINT, device);
        byte[] second = snapshotBytes(List.of(), 21, SCHEMA_FINGERPRINT, device);
        CountDownLatch ready = new CountDownLatch(2);
        CountDownLatch go = new CountDownLatch(1);
        ExecutorService pool = Executors.newFixedThreadPool(2);
        List<Integer> statuses = new ArrayList<>();
        try {
            List<Future<Integer>> futures = new ArrayList<>();
            for (byte[] body : List.of(first, second)) {
                futures.add(pool.submit(() -> {
                    ready.countDown();
                    go.await();
                    MvcResult result = mockMvc.perform(uploadSnapshot(token, 0,
                                    "race-" + UUID.randomUUID(), body, 21, SCHEMA_FINGERPRINT, device))
                            .andReturn();
                    return result.getResponse().getStatus();
                }));
            }
            ready.await();
            go.countDown();
            for (Future<Integer> future : futures) statuses.add(future.get());
        } finally {
            pool.shutdownNow();
            String account = jdbcClient.sql("SELECT id::text FROM users WHERE email = :email")
                    .param("email", email).query(String.class).single();
            jdbcClient.sql("DELETE FROM sync_snapshots WHERE account_id = :account")
                    .param("account", account).update();
            jdbcClient.sql("DELETE FROM sync_files WHERE account_id = :account")
                    .param("account", account).update();
        }
        statuses.sort(Integer::compareTo);
        assertThat(statuses).containsExactly(200, 409);
    }

    private MockHttpServletRequestBuilder uploadSnapshot(
            String token, long baseVersion, String uploadId, byte[] bytes, int schemaVersion,
            String fingerprint, String deviceId) {
        return uploadSnapshot(token, baseVersion, uploadId, bytes, schemaVersion, fingerprint, deviceId, false);
    }

    private MockHttpServletRequestBuilder uploadSnapshot(
            String token, long baseVersion, String uploadId, byte[] bytes, int schemaVersion,
            String fingerprint, String deviceId, boolean cleanup) {
        return put(cleanup ? "/api/v1/sync/snapshots/cleanup" : "/api/v1/sync/snapshots")
                .header(HttpHeaders.AUTHORIZATION, "Bearer " + token)
                .header("X-Base-Version", Long.toString(baseVersion))
                .header("X-Upload-Id", uploadId)
                .header("X-Device-Id", deviceId)
                .header("X-Schema-Version", Integer.toString(schemaVersion))
                .header("X-Schema-Fingerprint", fingerprint)
                .header("X-Snapshot-Sha256", sha256(bytes))
                .contentType(MediaType.APPLICATION_OCTET_STREAM)
                .content(bytes);
    }

    private MockHttpServletRequestBuilder putFile(
            String token, String sha, byte[] bytes) {
        return put("/api/v1/sync/files/{sha}", sha)
                .header(HttpHeaders.AUTHORIZATION, "Bearer " + token)
                .contentType(MediaType.APPLICATION_OCTET_STREAM)
                .content(bytes);
    }

    private byte[] snapshotBytes(
            List<Map<String, Object>> attachments, int schemaVersion, String fingerprint,
            String deviceId) throws IOException {
        return snapshotBytesWith(Map.of(), attachments, schemaVersion, fingerprint, deviceId);
    }

    private byte[] snapshotBytesWith(
            Map<String, Object> overrides, List<Map<String, Object>> attachments, int schemaVersion,
            String fingerprint, String deviceId) throws IOException {
        Map<String, Object> json = new LinkedHashMap<>();
        json.put("format", "mission-book-snapshot");
        json.put("formatVersion", 1);
        json.put("schemaVersion", schemaVersion);
        json.put("schemaFingerprint", fingerprint);
        json.put("deviceId", deviceId);
        json.put("createdAt", "2026-12-21T00:00:00Z");
        json.put("tables", Map.of());
        json.put("attachments", attachments);
        json.putAll(overrides);
        byte[] raw = objectMapper.writeValueAsBytes(json);
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        try (GZIPOutputStream gzip = new GZIPOutputStream(output)) {
            gzip.write(raw);
        }
        return output.toByteArray();
    }

    private static Map<String, Object> attachment(String sha, long bytes) {
        return Map.of("key", "attachments/owner/file.png", "bytes", bytes, "sha256", sha);
    }

    private static String sha256(byte[] bytes) {
        try {
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes));
        } catch (Exception exception) {
            throw new IllegalStateException(exception);
        }
    }

    private void register(String email, String password) throws Exception {
        mockMvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"email\":\"%s\",\"password\":\"%s\"}".formatted(email, password)))
                .andExpect(status().isCreated());
    }

    private String login(
            String email, String password, String deviceId, String deviceName, String platform)
            throws Exception {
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

    private void setSyncEnabled(String accessToken, String deviceId, boolean enabled)
            throws Exception {
        mockMvc.perform(patch("/api/v1/users/me/devices/{deviceId}/sync", deviceId)
                        .header(HttpHeaders.AUTHORIZATION, "Bearer " + accessToken)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"syncEnabled\":" + enabled + "}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.syncEnabled").value(enabled));
    }
}
