package chat.liuxin.missionbook;

import chat.liuxin.missionbook.common.error.ApiErrorCode;
import chat.liuxin.missionbook.common.error.ApiException;
import chat.liuxin.missionbook.sync.DomainSyncController;
import chat.liuxin.missionbook.sync.DomainSyncStore;
import chat.liuxin.missionbook.sync.SyncDomain;
import chat.liuxin.missionbook.user.service.UserDeviceService;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.mock.web.MockFilterChain;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.mock.web.MockHttpServletResponse;
import tools.jackson.databind.ObjectMapper;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.time.Instant;
import java.util.Base64;
import java.util.EnumMap;
import java.util.HexFormat;
import java.util.Map;
import java.util.zip.GZIPOutputStream;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class DomainSyncControllerTests {
    private final UserDeviceService users = mock(UserDeviceService.class);
    private final DomainSyncStore store = mock(DomainSyncStore.class);
    private final ObjectMapper mapper = new ObjectMapper();
    private final DomainSyncController controller = new DomainSyncController(users, store, mapper);
    private final String sha = "a".repeat(64);

    @Test
    @SuppressWarnings("unchecked")
    void commitsMultiDomainSnapshotAndPassesAttachmentSizesToStore() throws Exception {
        when(users.requireSyncAuthorizedAccountId(null)).thenReturn("account");
        byte[] goalsGz = domainSnapshot("goals", "");
        byte[] tasksGz = domainSnapshot("tasks", "{\"key\":\"evidence/1\",\"bytes\":7,\"sha256\":\"" + sha + "\"}");
        String goalsSha = digest(goalsGz);
        String tasksSha = digest(tasksGz);

        Map<SyncDomain, DomainSyncStore.DomainHead> heads = new EnumMap<>(SyncDomain.class);
        heads.put(SyncDomain.GOALS, new DomainSyncStore.DomainHead(
                SyncDomain.GOALS, 1, goalsSha, goalsGz.length, 21, "fingerprint", "device", Instant.now(), 1, goalsGz.length));
        heads.put(SyncDomain.TASKS, new DomainSyncStore.DomainHead(
                SyncDomain.TASKS, 1, tasksSha, tasksGz.length, 21, "fingerprint", "device", Instant.now(), 1, tasksGz.length));
        when(store.commit(eq("account"), eq("commit-1"), eq("device"), eq(21), eq("fingerprint"),
                any(), eq(Map.of()), eq(false)))
                .thenReturn(new DomainSyncStore.CommitResult(
                        heads,
                        new DomainSyncStore.SyncHeadSummary(heads, 7, new DomainSyncStore.ModelConfigSummary(false, 0)),
                        true));

        String body = mapper.writeValueAsString(Map.of(
                "commitId", "commit-1",
                "deviceId", "device",
                "schemaVersion", 21,
                "schemaFingerprint", "fingerprint",
                "domains", Map.of(
                        "goals", Map.of("baseVersion", 0, "sha256", goalsSha, "gzipBase64", Base64.getEncoder().encodeToString(goalsGz)),
                        "tasks", Map.of("baseVersion", 0, "sha256", tasksSha, "gzipBase64", Base64.getEncoder().encodeToString(tasksGz))
                )));

        var response = controller.commit(null, new ByteArrayInputStream(body.getBytes(StandardCharsets.UTF_8)));
        assertThat(response.getStatusCode().value()).isEqualTo(200);
        assertThat(response.getBody()).isNotNull();
        assertThat(response.getBody().committed()).containsKeys("goals", "tasks");
        assertThat(response.getBody().head().fileBytes()).isEqualTo(7);

        ArgumentCaptor<Map<SyncDomain, DomainSyncStore.DomainUploadInput>> captor = ArgumentCaptor.forClass(Map.class);
        verify(store).commit(eq("account"), eq("commit-1"), eq("device"), eq(21), eq("fingerprint"),
                captor.capture(), eq(Map.of()), eq(false));
        assertThat(captor.getValue().get(SyncDomain.TASKS).attachmentSizes()).isEqualTo(Map.of(sha, 7L));
        assertThat(captor.getValue().get(SyncDomain.GOALS).attachmentSizes()).isEmpty();
    }

    @Test
    void rejectsDomainMismatchInsideSnapshotPayload() throws Exception {
        when(users.requireSyncAuthorizedAccountId(null)).thenReturn("account");
        byte[] wrongDomainGz = domainSnapshot("sessions", "");
        String body = mapper.writeValueAsString(Map.of(
                "commitId", "commit-bad",
                "deviceId", "device",
                "schemaVersion", 21,
                "schemaFingerprint", "fingerprint",
                "domains", Map.of(
                        "tasks", Map.of("baseVersion", 0, "sha256", digest(wrongDomainGz),
                                "gzipBase64", Base64.getEncoder().encodeToString(wrongDomainGz))
                )));

        assertThatThrownBy(() -> controller.commit(null, new ByteArrayInputStream(body.getBytes(StandardCharsets.UTF_8))))
                .isInstanceOf(ApiException.class)
                .extracting(ex -> ((ApiException) ex).errorCode())
                .isEqualTo(ApiErrorCode.BAD_REQUEST);
    }

    @Test
    void rejectsConflictingAttachmentSizesForSameHash() throws Exception {
        when(users.requireSyncAuthorizedAccountId(null)).thenReturn("account");
        byte[] badGz = domainSnapshot("records",
                "{\"key\":\"one\",\"bytes\":7,\"sha256\":\"" + sha + "\"},"
                        + "{\"key\":\"two\",\"bytes\":8,\"sha256\":\"" + sha + "\"}");
        String body = mapper.writeValueAsString(Map.of(
                "commitId", "commit-dup",
                "deviceId", "device",
                "schemaVersion", 21,
                "schemaFingerprint", "fingerprint",
                "domains", Map.of(
                        "records", Map.of("baseVersion", 0, "sha256", digest(badGz),
                                "gzipBase64", Base64.getEncoder().encodeToString(badGz))
                )));

        assertThatThrownBy(() -> controller.commit(null, new ByteArrayInputStream(body.getBytes(StandardCharsets.UTF_8))))
                .isInstanceOf(ApiException.class)
                .extracting(ex -> ((ApiException) ex).errorCode())
                .isEqualTo(ApiErrorCode.BAD_REQUEST);
    }

    @Test
    void rejectsPruneDomainsWithoutCleanupFlag() throws Exception {
        when(users.requireSyncAuthorizedAccountId(null)).thenReturn("account");
        String body = mapper.writeValueAsString(Map.of(
                "commitId", "commit-prune",
                "deviceId", "device",
                "schemaVersion", 21,
                "schemaFingerprint", "fingerprint",
                "pruneDomains", Map.of("sessions", 3)));

        assertThatThrownBy(() -> controller.commit(null, new ByteArrayInputStream(body.getBytes(StandardCharsets.UTF_8))))
                .isInstanceOf(ApiException.class)
                .extracting(ex -> ((ApiException) ex).errorCode())
                .isEqualTo(ApiErrorCode.BAD_REQUEST);
    }

    @Test
    void allowsPureHistoryPruneWhenCleanupIsTrue() throws Exception {
        when(users.requireSyncAuthorizedAccountId(null)).thenReturn("account");
        Map<SyncDomain, DomainSyncStore.DomainHead> heads = new EnumMap<>(SyncDomain.class);
        heads.put(SyncDomain.SESSIONS, new DomainSyncStore.DomainHead(
                SyncDomain.SESSIONS, 3, sha, 128, 21, "fingerprint", "device", Instant.now(), 1, 128));
        when(store.commit(eq("account"), eq("commit-prune"), eq("device"), eq(21), eq("fingerprint"),
                eq(Map.of()), eq(Map.of(SyncDomain.SESSIONS, 3L)), eq(true)))
                .thenReturn(new DomainSyncStore.CommitResult(
                        heads,
                        new DomainSyncStore.SyncHeadSummary(heads, 0, new DomainSyncStore.ModelConfigSummary(false, 0)),
                        true));

        String body = mapper.writeValueAsString(Map.of(
                "commitId", "commit-prune",
                "deviceId", "device",
                "schemaVersion", 21,
                "schemaFingerprint", "fingerprint",
                "cleanup", true,
                "pruneDomains", Map.of("sessions", 3)));

        var response = controller.commit(null, new ByteArrayInputStream(body.getBytes(StandardCharsets.UTF_8)));
        assertThat(response.getStatusCode().value()).isEqualTo(200);
        verify(store).commit(eq("account"), eq("commit-prune"), eq("device"), eq(21), eq("fingerprint"),
                eq(Map.of()), eq(Map.of(SyncDomain.SESSIONS, 3L)), eq(true));
    }

    @Test
    void modelConfigEndpointsDelegateToUnifiedStore() throws Exception {
        when(users.requireSyncAuthorizedAccountId(null)).thenReturn("account");
        when(store.setModelConfigEnabled("account", true))
                .thenReturn(new DomainSyncStore.ModelConfigState(true, 1, null));
        when(store.putModelConfig(eq("account"), eq(1L), any()))
                .thenReturn(new DomainSyncStore.ModelConfigState(true, 2, "{\"providers\":[]}"));

        var enabledResp = controller.updateModelConfigSettings(
                null, new ByteArrayInputStream("{\"enabled\":true}".getBytes(StandardCharsets.UTF_8)));
        assertThat(enabledResp.getBody()).isNotNull();
        assertThat(enabledResp.getBody().enabled()).isTrue();
        assertThat(enabledResp.getBody().version()).isEqualTo(1);

        var putResp = controller.putModelConfig(
                null, new ByteArrayInputStream("{\"baseVersion\":1,\"payload\":{\"providers\":[]}}".getBytes(StandardCharsets.UTF_8)));
        assertThat(putResp.getBody()).isNotNull();
        assertThat(putResp.getBody().version()).isEqualTo(2);
        assertThat(putResp.getBody().payload().get("providers").isArray()).isTrue();
    }

    @Test
    void syncNoStoreFilterCoversAllV2SyncPaths() throws Exception {
        SyncNoStoreFilter filter = new SyncNoStoreFilter();
        MockHttpServletRequest syncReq = new MockHttpServletRequest("GET", "/api/v2/sync/model-config");
        MockHttpServletResponse syncRes = new MockHttpServletResponse();
        filter.doFilter(syncReq, syncRes, new MockFilterChain());
        assertThat(syncRes.getHeader("Cache-Control")).isEqualTo("no-store");

        MockHttpServletRequest headReq = new MockHttpServletRequest("GET", "/api/v2/sync/head");
        MockHttpServletResponse headRes = new MockHttpServletResponse();
        filter.doFilter(headReq, headRes, new MockFilterChain());
        assertThat(headRes.getHeader("Cache-Control")).isEqualTo("no-store");

        MockHttpServletRequest otherReq = new MockHttpServletRequest("GET", "/api/v1/releases/latest");
        MockHttpServletResponse otherRes = new MockHttpServletResponse();
        filter.doFilter(otherReq, otherRes, new MockFilterChain());
        assertThat(otherRes.getHeader("Cache-Control")).isNull();
    }

    private byte[] domainSnapshot(String domain, String attachments) throws Exception {
        String json = "{\"format\":\"mission-book-domain-snapshot\",\"formatVersion\":2,"
                + "\"domain\":\"" + domain + "\","
                + "\"schemaVersion\":21,\"schemaFingerprint\":\"fingerprint\","
                + "\"deviceId\":\"device\",\"createdAt\":\"2026-01-01T00:00:00Z\","
                + "\"tables\":{},\"attachments\":[" + attachments + "]}";
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        try (GZIPOutputStream gzip = new GZIPOutputStream(output)) {
            gzip.write(json.getBytes(StandardCharsets.UTF_8));
        }
        return output.toByteArray();
    }

    private String digest(byte[] bytes) throws Exception {
        return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes));
    }
}
