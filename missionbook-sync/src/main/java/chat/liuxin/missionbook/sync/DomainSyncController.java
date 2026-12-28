package chat.liuxin.missionbook.sync;

import chat.liuxin.missionbook.common.error.ApiErrorCode;
import chat.liuxin.missionbook.common.error.ApiException;
import chat.liuxin.missionbook.user.security.AuthenticatedUser;
import chat.liuxin.missionbook.user.security.CurrentUser;
import chat.liuxin.missionbook.user.service.UserDeviceService;
import org.springframework.dao.DataAccessException;
import org.springframework.http.CacheControl;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.transaction.TransactionException;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestMethod;
import org.springframework.web.bind.annotation.RestController;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.DeserializationFeature;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;
import tools.jackson.databind.ObjectReader;

import java.io.IOException;
import java.io.InputStream;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.Instant;
import java.time.format.DateTimeParseException;
import java.util.Base64;
import java.util.EnumMap;
import java.util.HashMap;
import java.util.HashSet;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * 统一云端同步控制器：{@code /api/v2/sync}。
 *
 * <ul>
 *   <li>{@code GET /head}：返回全部业务域最新版本与按域空间占用、附件总大小及模型配置摘要；</li>
 *   <li>{@code GET /domains/{domain}/snapshots/{version}}：按需下载单个业务域快照；</li>
 *   <li>{@code PUT /commit}：单事务多域原子提交（支持普通同步与按域/历史清理）；</li>
 *   <li>{@code HEAD/GET/PUT /files/{sha256}}：内容寻址附件；</li>
 *   <li>{@code GET/PUT /model-config} 与 {@code PATCH /model-config/settings}：零历史、关闭即擦除的模型配置同步。</li>
 * </ul>
 */
@RestController
@RequestMapping("/api/v2/sync")
public class DomainSyncController {

    private static final Pattern IDENTIFIER = Pattern.compile("[A-Za-z0-9][A-Za-z0-9_:-]{0,127}");
    private static final Pattern SHA256 = Pattern.compile("[0-9a-f]{64}");
    private static final Pattern FINGERPRINT = Pattern.compile("[A-Za-z0-9._:-]{1,128}");
    private static final String DOMAIN_SNAPSHOT_FORMAT = "mission-book-domain-snapshot";
    private static final int DOMAIN_SNAPSHOT_FORMAT_VERSION = 2;
    private static final int MAX_MODEL_CONFIG_REQUEST_BYTES = 2 * 1024 * 1024;
    private static final MediaType GZIP = MediaType.parseMediaType("application/gzip");

    private final UserDeviceService userDeviceService;
    private final DomainSyncStore store;
    private final ObjectMapper mapper;
    private final ObjectReader strictJson;

    public DomainSyncController(
            UserDeviceService userDeviceService,
            DomainSyncStore store,
            ObjectMapper mapper) {
        this.userDeviceService = userDeviceService;
        this.store = store;
        this.mapper = mapper;
        this.strictJson = mapper.readerFor(JsonNode.class)
                .with(DeserializationFeature.FAIL_ON_TRAILING_TOKENS);
    }

    // -------------------------------------------------------------------------
    // 1. 统一头视图与分域快照拉取 / 原子提交
    // -------------------------------------------------------------------------

    @GetMapping("/head")
    public ResponseEntity<HeadSummaryResponse> head(@CurrentUser AuthenticatedUser currentUser) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            return ResponseEntity.ok()
                    .cacheControl(CacheControl.noStore())
                    .body(HeadSummaryResponse.from(store.head(account)));
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    @GetMapping("/domains/{domain}/snapshots/{version}")
    public ResponseEntity<byte[]> downloadDomainSnapshot(
            @CurrentUser AuthenticatedUser currentUser,
            @PathVariable String domain,
            @PathVariable String version) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            SyncDomain parsedDomain = SyncDomain.parse(domain);
            long parsedVersion = parseVersion(version);
            DomainSyncStore.DomainDownload download = store.download(account, parsedDomain, parsedVersion);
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

    @PutMapping(value = "/commit", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<CommitResponse> commit(
            @CurrentUser AuthenticatedUser currentUser,
            InputStream input) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            JsonNode root = readJson(input, DomainSyncStore.MAX_COMMIT_REQUEST_BYTES);
            if (!root.isObject()) badRequest();

            String commitId = requireString(root, "commitId");
            String deviceId = requireString(root, "deviceId");
            int schemaVersion = requirePositiveInt(root, "schemaVersion");
            String fingerprint = requireString(root, "schemaFingerprint");
            if (!validIdentifier(commitId)
                    || !validIdentifier(deviceId)
                    || !FINGERPRINT.matcher(fingerprint).matches()) {
                badRequest();
            }
            boolean cleanup = false;
            JsonNode cleanupNode = root.get("cleanup");
            if (cleanupNode != null && !cleanupNode.isNull()) {
                if (!cleanupNode.isBoolean()) badRequest();
                cleanup = cleanupNode.asBoolean();
            }

            Map<SyncDomain, DomainSyncStore.DomainUploadInput> uploads = new EnumMap<>(SyncDomain.class);
            JsonNode domainsNode = root.get("domains");
            if (domainsNode != null && !domainsNode.isNull()) {
                if (!domainsNode.isObject()) badRequest();
                for (Map.Entry<String, JsonNode> entry : domainsNode.properties()) {
                    SyncDomain domain = SyncDomain.parse(entry.getKey());
                    JsonNode item = entry.getValue();
                    if (item == null || !item.isObject()) badRequest();
                    long baseVersion = requireNonNegativeLong(item, "baseVersion");
                    String expectedSha = requireString(item, "sha256");
                    String gzipBase64 = requireString(item, "gzipBase64");
                    if (!SHA256.matcher(expectedSha).matches() || gzipBase64.isEmpty()) {
                        badRequest();
                    }
                    byte[] bytes;
                    try {
                        bytes = Base64.getDecoder().decode(gzipBase64);
                    } catch (IllegalArgumentException exception) {
                        throw new ApiException(ApiErrorCode.BAD_REQUEST);
                    }
                    if (bytes.length == 0) badRequest();
                    if (bytes.length > DomainSyncStore.MAX_DOMAIN_SNAPSHOT_BYTES) {
                        throw new ApiException(ApiErrorCode.PAYLOAD_TOO_LARGE);
                    }
                    if (!sha256(bytes).equals(expectedSha)) badRequest();
                    Map<String, Long> attachmentSizes = validateDomainSnapshot(
                            bytes, domain, schemaVersion, fingerprint, deviceId);
                    uploads.put(domain, new DomainSyncStore.DomainUploadInput(
                            baseVersion, expectedSha, bytes, attachmentSizes));
                }
            }

            Map<SyncDomain, Long> pruneDomains = new EnumMap<>(SyncDomain.class);
            JsonNode pruneNode = root.get("pruneDomains");
            if (pruneNode != null && !pruneNode.isNull()) {
                if (!cleanup || !pruneNode.isObject()) badRequest();
                for (Map.Entry<String, JsonNode> entry : pruneNode.properties()) {
                    SyncDomain domain = SyncDomain.parse(entry.getKey());
                    if (uploads.containsKey(domain)) badRequest();
                    JsonNode expected = entry.getValue();
                    if (expected == null || !expected.isIntegralNumber()
                            || !expected.canConvertToLong() || expected.asLong() <= 0) {
                        badRequest();
                    }
                    pruneDomains.put(domain, expected.asLong());
                }
            }

            if (uploads.isEmpty() && (!cleanup || pruneDomains.isEmpty())) {
                badRequest();
            }

            DomainSyncStore.CommitResult committed = store.commit(
                    account, commitId, deviceId, schemaVersion, fingerprint,
                    uploads, pruneDomains, cleanup);
            return ResponseEntity.ok()
                    .cacheControl(CacheControl.noStore())
                    .body(CommitResponse.from(committed));
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    // -------------------------------------------------------------------------
    // 2. 内容寻址附件
    // -------------------------------------------------------------------------

    @RequestMapping(value = "/files/{sha256}", method = RequestMethod.HEAD)
    public ResponseEntity<Void> headFile(
            @CurrentUser AuthenticatedUser currentUser,
            @PathVariable String sha256) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            requireSha256(sha256);
            DomainSyncStore.FileInfo info = store.fileInfo(account, sha256);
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
            byte[] bytes = readCapped(input, DomainSyncStore.MAX_FILE_BYTES);
            if (bytes.length == 0 || !sha256(bytes).equals(sha256)) {
                throw new ApiException(ApiErrorCode.BAD_REQUEST);
            }
            DomainSyncStore.FileInfo info = store.putFile(account, sha256, bytes);
            return ResponseEntity.ok()
                    .cacheControl(CacheControl.noStore())
                    .body(new FileResponse(info.sha256(), info.size(), info.createdAt().toString()));
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    // -------------------------------------------------------------------------
    // 3. 模型配置域（零历史版本、关闭即擦除）
    // -------------------------------------------------------------------------

    @GetMapping({"/model-config", "/model-config/settings"})
    public ResponseEntity<ModelConfigResponse> getModelConfig(@CurrentUser AuthenticatedUser currentUser) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            return modelConfigResponse(store.getModelConfig(account));
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    @PatchMapping(value = "/model-config/settings", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ModelConfigResponse> updateModelConfigSettings(
            @CurrentUser AuthenticatedUser currentUser,
            InputStream input) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            JsonNode request = readJson(input, MAX_MODEL_CONFIG_REQUEST_BYTES);
            if (!request.isObject() || request.size() != 1
                    || request.get("enabled") == null
                    || !request.get("enabled").isBoolean()) {
                badRequest();
            }
            return modelConfigResponse(store.setModelConfigEnabled(account, request.get("enabled").asBoolean()));
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    @PutMapping(value = "/model-config", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<ModelConfigResponse> putModelConfig(
            @CurrentUser AuthenticatedUser currentUser,
            InputStream input) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            JsonNode request = readJson(input, MAX_MODEL_CONFIG_REQUEST_BYTES);
            JsonNode version = request.get("baseVersion");
            JsonNode payload = request.get("payload");
            if (!request.isObject() || request.size() != 2
                    || version == null || !version.isIntegralNumber()
                    || !version.canConvertToLong() || version.asLong() < 0
                    || payload == null || !payload.isObject()) {
                badRequest();
            }
            return modelConfigResponse(store.putModelConfig(
                    account, version.asLong(), mapper.writeValueAsString(payload)));
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    private ResponseEntity<ModelConfigResponse> modelConfigResponse(DomainSyncStore.ModelConfigState state) {
        JsonNode payload = state.payload() == null ? null : mapper.readTree(state.payload());
        return ResponseEntity.ok()
                .cacheControl(CacheControl.noStore())
                .body(new ModelConfigResponse(state.enabled(), state.version(), payload));
    }

    // -------------------------------------------------------------------------
    // 校验与解析辅助
    // -------------------------------------------------------------------------

    static Map<String, Long> validateDomainSnapshot(
            ObjectMapper mapper,
            byte[] compressed,
            SyncDomain expectedDomain,
            int schemaVersion,
            String fingerprint,
            String deviceId) {
        try {
            byte[] uncompressed = DomainSyncStore.gunzip(compressed);
            JsonNode root = mapper.readTree(uncompressed);
            if (root == null || !root.isObject()) badRequest();
            JsonNode format = root.get("format");
            JsonNode formatVersion = root.get("formatVersion");
            JsonNode domainNode = root.get("domain");
            JsonNode schema = root.get("schemaVersion");
            JsonNode schemaFingerprint = root.get("schemaFingerprint");
            JsonNode snapshotDevice = root.get("deviceId");
            JsonNode createdAt = root.get("createdAt");
            if (format == null || !format.isString() || !DOMAIN_SNAPSHOT_FORMAT.equals(format.asString())
                    || formatVersion == null || !formatVersion.isIntegralNumber()
                    || formatVersion.asInt() != DOMAIN_SNAPSHOT_FORMAT_VERSION
                    || domainNode == null || !domainNode.isString()
                    || !expectedDomain.wireName().equals(domainNode.asString())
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
                        || bytes.asLong() > DomainSyncStore.MAX_FILE_BYTES
                        || sha == null || !sha.isString()
                        || !SHA256.matcher(sha.asString()).matches()) {
                    badRequest();
                }
                Long previousSize = sizes.putIfAbsent(sha.asString(), bytes.asLong());
                if (previousSize != null && previousSize.longValue() != bytes.asLong()) {
                    badRequest();
                }
            }
            return sizes;
        } catch (IOException | RuntimeException exception) {
            if (exception instanceof ApiException api) throw api;
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
    }

    private Map<String, Long> validateDomainSnapshot(
            byte[] compressed,
            SyncDomain expectedDomain,
            int schemaVersion,
            String fingerprint,
            String deviceId) {
        return validateDomainSnapshot(mapper, compressed, expectedDomain, schemaVersion, fingerprint, deviceId);
    }

    private JsonNode readJson(InputStream input, int maxBytes) {
        byte[] bytes = readCapped(input, maxBytes);
        try {
            JsonNode value = strictJson.readValue(bytes);
            if (value == null) badRequest();
            return value;
        } catch (JacksonException exception) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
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

    private static String requireString(JsonNode parent, String field) {
        JsonNode node = parent.get(field);
        if (node == null || !node.isString() || node.asString().isEmpty()) {
            badRequest();
        }
        return node.asString();
    }

    private static int requirePositiveInt(JsonNode parent, String field) {
        JsonNode node = parent.get(field);
        if (node == null || !node.isIntegralNumber() || !node.canConvertToInt() || node.asInt() < 1) {
            badRequest();
        }
        return node.asInt();
    }

    private static long requireNonNegativeLong(JsonNode parent, String field) {
        JsonNode node = parent.get(field);
        if (node == null || !node.isIntegralNumber() || !node.canConvertToLong() || node.asLong() < 0) {
            badRequest();
        }
        return node.asLong();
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

    private static boolean validIdentifier(String value) {
        return value != null && IDENTIFIER.matcher(value).matches();
    }

    private static void requireSha256(String value) {
        if (value == null || !SHA256.matcher(value).matches()) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
    }

    private static void badRequest() {
        throw new ApiException(ApiErrorCode.BAD_REQUEST);
    }

    static String sha256(byte[] bytes) {
        try {
            return HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(bytes));
        } catch (NoSuchAlgorithmException exception) {
            throw new IllegalStateException(exception);
        }
    }

    // -------------------------------------------------------------------------
    // 响应 DTO
    // -------------------------------------------------------------------------

    public record DomainHeadResponse(
            long version,
            String sha256,
            long size,
            int schemaVersion,
            String schemaFingerprint,
            String deviceId,
            String createdAt,
            long historyCount,
            long historyBytes) {

        static DomainHeadResponse from(DomainSyncStore.DomainHead head) {
            return new DomainHeadResponse(
                    head.version(),
                    head.sha256(),
                    head.size(),
                    head.schemaVersion(),
                    head.schemaFingerprint(),
                    head.deviceId(),
                    head.createdAt().toString(),
                    head.historyCount(),
                    head.historyBytes());
        }
    }

    public record ModelConfigSummaryResponse(boolean enabled, long version) {
        static ModelConfigSummaryResponse from(DomainSyncStore.ModelConfigSummary summary) {
            return new ModelConfigSummaryResponse(summary.enabled(), summary.version());
        }
    }

    public record HeadSummaryResponse(
            Map<String, DomainHeadResponse> domains,
            long fileBytes,
            ModelConfigSummaryResponse modelConfig) {

        static HeadSummaryResponse from(DomainSyncStore.SyncHeadSummary summary) {
            Map<String, DomainHeadResponse> domains = new LinkedHashMap<>();
            for (SyncDomain domain : SyncDomain.values()) {
                DomainSyncStore.DomainHead head = summary.domains().get(domain);
                if (head != null) {
                    domains.put(domain.wireName(), DomainHeadResponse.from(head));
                }
            }
            return new HeadSummaryResponse(
                    domains,
                    summary.fileBytes(),
                    ModelConfigSummaryResponse.from(summary.modelConfig()));
        }
    }

    public record CommitResponse(
            Map<String, DomainHeadResponse> committed,
            HeadSummaryResponse head) {

        static CommitResponse from(DomainSyncStore.CommitResult result) {
            Map<String, DomainHeadResponse> committed = new LinkedHashMap<>();
            for (SyncDomain domain : SyncDomain.values()) {
                DomainSyncStore.DomainHead head = result.committed().get(domain);
                if (head != null) {
                    committed.put(domain.wireName(), DomainHeadResponse.from(head));
                }
            }
            return new CommitResponse(committed, HeadSummaryResponse.from(result.head()));
        }
    }

    public record FileResponse(String sha256, long size, String createdAt) {
    }

    public record ModelConfigResponse(boolean enabled, long version, JsonNode payload) {
    }
}
