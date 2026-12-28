package chat.liuxin.missionbook.sync;

import chat.liuxin.missionbook.common.error.ApiErrorCode;
import chat.liuxin.missionbook.common.error.ApiException;
import chat.liuxin.missionbook.user.security.AuthenticatedUser;
import chat.liuxin.missionbook.user.security.CurrentUser;
import chat.liuxin.missionbook.user.service.UserDeviceService;
import org.springframework.dao.DataAccessException;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.transaction.TransactionException;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestMethod;
import org.springframework.web.bind.annotation.RestController;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

import java.io.IOException;
import java.io.InputStream;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.time.format.DateTimeParseException;
import java.util.HashMap;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * 整库快照同步控制器：{@code /api/v1/sync/snapshots} 与 {@code /api/v1/sync/files/{sha256}}。
 *
 * <p>鉴权沿用 {@code @CurrentUser} 与 {@link UserDeviceService#requireSyncAuthorizedAccountId}，
 * 账号停用、设备未授权分别返回 403 {@code ACCOUNT_DISABLED} / {@code SYNC_NOT_AUTHORIZED}。
 */
@RestController
@RequestMapping("/api/v1/sync")
public class SnapshotSyncController {

    private static final Pattern IDENTIFIER = Pattern.compile("[A-Za-z0-9][A-Za-z0-9_:-]{0,127}");
    private static final Pattern SHA256 = Pattern.compile("[0-9a-f]{64}");
    private static final Pattern FINGERPRINT = Pattern.compile("[A-Za-z0-9._:-]{1,128}");
    private static final String SNAPSHOT_FORMAT = "mission-book-snapshot";
    private static final int SNAPSHOT_FORMAT_VERSION = 1;
    private static final MediaType GZIP = MediaType.parseMediaType("application/gzip");

    private final UserDeviceService userDeviceService;
    private final SnapshotSyncStore store;
    private final ObjectMapper mapper;

    public SnapshotSyncController(
            UserDeviceService userDeviceService,
            SnapshotSyncStore store,
            ObjectMapper mapper) {
        this.userDeviceService = userDeviceService;
        this.store = store;
        this.mapper = mapper;
    }

    @GetMapping("/snapshots/head")
    public ResponseEntity<HeadResponse> head(@CurrentUser AuthenticatedUser currentUser) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            SnapshotSyncStore.Head head = store.head(account);
            if (head == null) {
                return ResponseEntity.noContent().cacheControl(CacheControl.noStore()).build();
            }
            return ResponseEntity.ok()
                    .cacheControl(CacheControl.noStore())
                    .body(HeadResponse.from(head));
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    @GetMapping("/snapshots/{version}")
    public ResponseEntity<byte[]> download(
            @CurrentUser AuthenticatedUser currentUser,
            @PathVariable String version) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            long parsed = parseVersion(version);
            SnapshotSyncStore.Download download = store.download(account, parsed);
            if (download == null) {
                throw new ApiException(ApiErrorCode.NOT_FOUND);
            }
            return ResponseEntity.ok()
                    .cacheControl(CacheControl.noStore())
                    .contentType(GZIP)
                    .contentLength(download.bytes().length)
                    .body(download.bytes());
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    @GetMapping("/storage")
    public ResponseEntity<SnapshotSyncStore.StorageUsage> storage(@CurrentUser AuthenticatedUser currentUser) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(store.storageUsage(account));
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    /** 独立路径避免旧服务端误将清理当作普通上传并保留被删数据。 */
    @PutMapping("/snapshots/cleanup")
    public ResponseEntity<HeadResponse> cleanup(@CurrentUser AuthenticatedUser currentUser,
            @RequestHeader HttpHeaders headers, InputStream input) {
        return save(currentUser, headers.getFirst("X-Base-Version"), headers.getFirst("X-Upload-Id"),
                headers.getFirst("X-Device-Id"), headers.getFirst("X-Schema-Version"),
                headers.getFirst("X-Schema-Fingerprint"), headers.getFirst("X-Snapshot-Sha256"), input, true);
    }

    @PutMapping("/snapshots")
    public ResponseEntity<HeadResponse> upload(
            @CurrentUser AuthenticatedUser currentUser,
            @RequestHeader(value = "X-Base-Version", required = false) String baseVersionHeader,
            @RequestHeader(value = "X-Upload-Id", required = false) String uploadId,
            @RequestHeader(value = "X-Device-Id", required = false) String deviceId,
            @RequestHeader(value = "X-Schema-Version", required = false) String schemaVersionHeader,
            @RequestHeader(value = "X-Schema-Fingerprint", required = false) String fingerprint,
            @RequestHeader(value = "X-Snapshot-Sha256", required = false) String snapshotSha256,
            InputStream input) {
        return save(currentUser, baseVersionHeader, uploadId, deviceId, schemaVersionHeader,
                fingerprint, snapshotSha256, input, false);
    }

    private ResponseEntity<HeadResponse> save(AuthenticatedUser currentUser, String baseVersionHeader,
            String uploadId, String deviceId, String schemaVersionHeader, String fingerprint,
            String snapshotSha256, InputStream input, boolean cleanup) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            long baseVersion = parseBaseVersion(baseVersionHeader);
            if ((cleanup && baseVersion == 0)
                    || !validIdentifier(uploadId)
                    || !validIdentifier(deviceId)
                    || fingerprint == null
                    || !FINGERPRINT.matcher(fingerprint).matches()
                    || snapshotSha256 == null
                    || !SHA256.matcher(snapshotSha256).matches()) {
                throw new ApiException(ApiErrorCode.BAD_REQUEST);
            }
            int schemaVersion = parseSchemaVersion(schemaVersionHeader);
            byte[] bytes = readCapped(input, SnapshotSyncStore.MAX_SNAPSHOT_BYTES);
            String digest = sha256(bytes);
            if (!digest.equals(snapshotSha256)) {
                throw new ApiException(ApiErrorCode.BAD_REQUEST);
            }
            Map<String, Long> attachmentSizes = validateSnapshot(
                    bytes, schemaVersion, fingerprint, deviceId);
            SnapshotSyncStore.Upload uploaded = cleanup
                    ? store.save(account, baseVersion, uploadId, deviceId, schemaVersion, fingerprint,
                            digest, bytes, attachmentSizes, true)
                    : store.upload(account, baseVersion, uploadId, deviceId, schemaVersion, fingerprint,
                            digest, bytes, attachmentSizes);
            return ResponseEntity.ok()
                    .cacheControl(CacheControl.noStore())
                    .body(HeadResponse.from(uploaded.head()));
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    @RequestMapping(value = "/files/{sha256}", method = RequestMethod.HEAD)
    public ResponseEntity<Void> headFile(
            @CurrentUser AuthenticatedUser currentUser,
            @PathVariable String sha256) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            requireSha256(sha256);
            SnapshotSyncStore.FileInfo info = store.fileInfo(account, sha256);
            if (info == null) {
                return ResponseEntity.notFound().cacheControl(CacheControl.noStore()).build();
            }
            return ResponseEntity.ok()
                    .cacheControl(CacheControl.noStore())
                    .contentLength(info.size())
                    .build();
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    @GetMapping("/files/{sha256}")
    public ResponseEntity<byte[]> getFile(
            @CurrentUser AuthenticatedUser currentUser,
            @PathVariable String sha256) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            requireSha256(sha256);
            byte[] bytes = store.readFile(account, sha256);
            if (bytes == null) {
                throw new ApiException(ApiErrorCode.NOT_FOUND);
            }
            return ResponseEntity.ok()
                    .cacheControl(CacheControl.noStore())
                    .contentType(MediaType.APPLICATION_OCTET_STREAM)
                    .contentLength(bytes.length)
                    .body(bytes);
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    @PutMapping("/files/{sha256}")
    public ResponseEntity<FileResponse> putFile(
            @CurrentUser AuthenticatedUser currentUser,
            @PathVariable String sha256,
            InputStream input) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            requireSha256(sha256);
            byte[] bytes = readCapped(input, SnapshotSyncStore.MAX_FILE_BYTES);
            if (bytes.length == 0 || !sha256(bytes).equals(sha256)) {
                throw new ApiException(ApiErrorCode.BAD_REQUEST);
            }
            SnapshotSyncStore.FileInfo info = store.putFile(account, sha256, bytes);
            return ResponseEntity.ok()
                    .cacheControl(CacheControl.noStore())
                    .body(new FileResponse(info.sha256(), info.size(), info.createdAt().toString()));
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    /** 校验快照 JSON 结构并返回清单中引用的附件哈希和大小。 */
    private Map<String, Long> validateSnapshot(
            byte[] compressed, int schemaVersion, String fingerprint, String deviceId) {
        try {
            byte[] uncompressed = SnapshotSyncStore.gunzip(compressed);
            JsonNode root = mapper.readTree(uncompressed);
            if (root == null || !root.isObject()) badRequest();
            JsonNode format = root.get("format");
            JsonNode formatVersion = root.get("formatVersion");
            JsonNode schema = root.get("schemaVersion");
            JsonNode schemaFingerprint = root.get("schemaFingerprint");
            JsonNode snapshotDevice = root.get("deviceId");
            JsonNode createdAt = root.get("createdAt");
            if (format == null || !format.isString() || !SNAPSHOT_FORMAT.equals(format.asString())
                    || formatVersion == null || !formatVersion.isIntegralNumber()
                    || formatVersion.asInt() != SNAPSHOT_FORMAT_VERSION
                    || schema == null || !schema.isIntegralNumber() || schema.asInt() != schemaVersion
                    || schemaFingerprint == null || !schemaFingerprint.isString()
                    || !fingerprint.equals(schemaFingerprint.asString())
                    || snapshotDevice == null || !snapshotDevice.isString()
                    || !deviceId.equals(snapshotDevice.asString())
                    || createdAt == null || !createdAt.isString()) {
                badRequest();
            }
            try {
                Instant.parse(createdAt.asString());
            } catch (DateTimeParseException exception) {
                badRequest();
            }
            JsonNode tables = root.get("tables");
            if (tables == null || !tables.isObject()) badRequest();
            for (Map.Entry<String, JsonNode> table : tables.properties()) {
                if (table.getKey().isEmpty() || !table.getValue().isArray()) badRequest();
                for (JsonNode row : table.getValue()) {
                    if (row == null || !row.isObject()) badRequest();
                    for (Map.Entry<String, JsonNode> field : row.properties()) {
                        if (field.getValue() == null || !field.getValue().isValueNode()) {
                            badRequest();
                        }
                    }
                }
            }
            JsonNode attachments = root.get("attachments");
            if (attachments == null || !attachments.isArray()) badRequest();
            Set<String> keys = new HashSet<>();
            Map<String, Long> sizes = new HashMap<>();
            for (JsonNode item : attachments) {
                if (item == null || !item.isObject()) badRequest();
                JsonNode key = item.get("key");
                JsonNode bytes = item.get("bytes");
                JsonNode sha = item.get("sha256");
                if (key == null || !key.isString() || key.asString().isEmpty()
                        || !keys.add(key.asString())
                        || bytes == null || !bytes.isIntegralNumber() || bytes.asLong() <= 0
                        || bytes.asLong() > SnapshotSyncStore.MAX_FILE_BYTES
                        || sha == null || !sha.isString()
                        || !SHA256.matcher(sha.asString()).matches()) {
                    badRequest();
                }
                Long previousSize = sizes.putIfAbsent(sha.asString(), bytes.asLong());
                if (previousSize != null && previousSize.longValue() != bytes.asLong()) badRequest();
            }
            return sizes;
        } catch (IOException | RuntimeException exception) {
            if (exception instanceof ApiException api) throw api;
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
    }

    private static void badRequest() {
        throw new ApiException(ApiErrorCode.BAD_REQUEST);
    }

    private static byte[] readCapped(InputStream input, int limit) {
        try {
            byte[] bytes = input.readNBytes(limit + 1);
            if (bytes.length > limit) {
                throw new ApiException(ApiErrorCode.PAYLOAD_TOO_LARGE);
            }
            if (bytes.length == 0) {
                throw new ApiException(ApiErrorCode.BAD_REQUEST);
            }
            return bytes;
        } catch (IOException exception) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
    }

    private static long parseBaseVersion(String value) {
        if (value == null || !value.matches("[0-9]{1,18}")) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
        try {
            return Long.parseLong(value);
        } catch (NumberFormatException exception) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
    }

    private static long parseVersion(String value) {
        if (value == null || !value.matches("[1-9][0-9]{0,17}")) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
        try {
            return Long.parseLong(value);
        } catch (NumberFormatException exception) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
    }

    private static int parseSchemaVersion(String value) {
        if (value == null || !value.matches("[1-9][0-9]{0,8}")) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
        try {
            return Integer.parseInt(value);
        } catch (NumberFormatException exception) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
    }

    private static boolean validIdentifier(String value) {
        return value != null && IDENTIFIER.matcher(value).matches();
    }

    private static void requireSha256(String value) {
        if (value == null || !SHA256.matcher(value).matches()) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
    }

    static String sha256(byte[] bytes) {
        try {
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes));
        } catch (NoSuchAlgorithmException exception) {
            throw new IllegalStateException(exception);
        }
    }

    public record HeadResponse(
            long version,
            String sha256,
            long size,
            int schemaVersion,
            String schemaFingerprint,
            String deviceId,
            String createdAt) {

        static HeadResponse from(SnapshotSyncStore.Head head) {
            return new HeadResponse(head.version(), head.sha256(), head.size(),
                    head.schemaVersion(), head.schemaFingerprint(), head.deviceId(),
                    head.createdAt().toString());
        }
    }

    public record FileResponse(String sha256, long size, String createdAt) {
    }
}
