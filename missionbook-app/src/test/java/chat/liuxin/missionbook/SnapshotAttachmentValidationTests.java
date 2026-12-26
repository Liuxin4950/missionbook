package chat.liuxin.missionbook;

import chat.liuxin.missionbook.common.error.ApiException;
import chat.liuxin.missionbook.sync.SnapshotSyncController;
import chat.liuxin.missionbook.sync.SnapshotSyncStore;
import chat.liuxin.missionbook.user.service.UserDeviceService;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.ObjectMapper;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.time.Instant;
import java.util.HexFormat;
import java.util.Map;
import java.util.zip.GZIPOutputStream;

import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

class SnapshotAttachmentValidationTests {
    private final UserDeviceService users = mock(UserDeviceService.class);
    private final SnapshotSyncStore store = mock(SnapshotSyncStore.class);
    private final SnapshotSyncController controller = new SnapshotSyncController(users, store, new ObjectMapper());
    private final String sha = "a".repeat(64);

    @Test
    void passesAttachmentSizesToStore() throws Exception {
        when(users.requireSyncAuthorizedAccountId(null)).thenReturn("account");
        when(store.upload(eq("account"), eq(0L), eq("upload"), eq("device"), eq(21),
                eq("fingerprint"), any(), any(), any()))
                .thenReturn(new SnapshotSyncStore.Upload(new SnapshotSyncStore.Head(
                        1, sha, 1, 21, "fingerprint", "device", Instant.now()), true));
        byte[] body = snapshot("{\"key\":\"file\",\"bytes\":7,\"sha256\":\"" + sha + "\"}");
        controller.upload(null, "0", "upload", "device", "21", "fingerprint", digest(body),
                new ByteArrayInputStream(body));
        verify(store).upload(eq("account"), eq(0L), eq("upload"), eq("device"), eq(21),
                eq("fingerprint"), any(), any(), eq(Map.of(sha, 7L)));
    }

    @Test
    void rejectsConflictingSizesForSameHash() throws Exception {
        when(users.requireSyncAuthorizedAccountId(null)).thenReturn("account");
        byte[] body = snapshot("{\"key\":\"one\",\"bytes\":7,\"sha256\":\"" + sha + "\"},"
                + "{\"key\":\"two\",\"bytes\":8,\"sha256\":\"" + sha + "\"}");
        assertThatThrownBy(() -> controller.upload(null, "0", "upload", "device", "21", "fingerprint",
                digest(body), new ByteArrayInputStream(body))).isInstanceOf(ApiException.class);
    }

    private byte[] snapshot(String attachments) throws Exception {
        String json = "{\"format\":\"mission-book-snapshot\",\"formatVersion\":1,"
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
