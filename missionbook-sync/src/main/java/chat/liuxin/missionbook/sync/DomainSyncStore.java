package chat.liuxin.missionbook.sync;

import chat.liuxin.missionbook.common.error.ApiErrorCode;
import chat.liuxin.missionbook.common.error.ApiException;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.stereotype.Repository;
import org.springframework.transaction.support.TransactionTemplate;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;

import javax.sql.DataSource;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.file.AtomicMoveNotSupportedException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.sql.Timestamp;
import java.time.Instant;
import java.util.ArrayList;
import java.util.EnumMap;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.atomic.AtomicReference;
import java.util.regex.Pattern;
import java.util.zip.GZIPInputStream;

/**
 * 统一云端同步仓储：
 * <ul>
 *   <li>6 个业务域的分域快照版本链（{@code sync_domain_snapshots}），支持单事务多域原子提交与独立版本并发；</li>
 *   <li>按内容寻址的去重附件（{@code sync_files}），跨全部域联合计算引用计数并安全回收孤儿文件；</li>
 *   <li>模型配置单版本覆盖与关闭即擦除（{@code sync_model_config}）。</li>
 * </ul>
 */
@Repository
public class DomainSyncStore {

    /** 每个业务域保留最近 20 个快照版本。 */
    static final int RETAINED_SNAPSHOTS = 20;
    /** 单域快照 gzip 字节上限 32 MiB。 */
    static final int MAX_DOMAIN_SNAPSHOT_BYTES = 32 * 1024 * 1024;
    /** 单次多域原子提交 JSON 请求上限 64 MiB。 */
    static final int MAX_COMMIT_REQUEST_BYTES = 64 * 1024 * 1024;
    /** 单个附件上限 20 MiB。 */
    static final int MAX_FILE_BYTES = 20 * 1024 * 1024;
    /** 单域解压后上限 128 MiB，防止压缩炸弹耗尽内存。 */
    private static final int MAX_UNCOMPRESSED_BYTES = 128 * 1024 * 1024;
    private static final Pattern SHA256 = Pattern.compile("[0-9a-f]{64}");

    private final JdbcTemplate jdbc;
    private final TransactionTemplate transactions;
    private final Path root;
    private final ObjectMapper mapper;

    public DomainSyncStore(
            DataSource dataSource,
            ObjectMapper mapper,
            @Value("${missionbook.sync.storage-dir:}") String storageDirectory) {
        this.mapper = mapper;
        this.jdbc = new JdbcTemplate(dataSource);
        this.jdbc.setQueryTimeout(30);
        this.transactions = new TransactionTemplate(new DataSourceTransactionManager(dataSource));
        Path configured = storageDirectory == null || storageDirectory.isBlank()
                ? Path.of(System.getProperty("user.home"), ".missionbook-sync")
                : Path.of(storageDirectory);
        this.root = configured.toAbsolutePath().normalize();
    }

    /** 统一读视图：返回各域最新头信息、各域历史空间、去重附件总字节及模型配置摘要。 */
    public SyncHeadSummary head(String account) {
        SyncHeadSummary summary = transactions.execute(status -> readHeadSummary(account));
        if (summary == null) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
        return summary;
    }

    private SyncHeadSummary readHeadSummary(String account) {
        List<DomainHead> rows = jdbc.query("""
                WITH stats AS (
                    SELECT domain, COUNT(*) AS history_count, COALESCE(SUM(size), 0) AS history_bytes
                    FROM sync_domain_snapshots
                    WHERE account_id = ?
                    GROUP BY domain
                ),
                latest AS (
                    SELECT DISTINCT ON (domain)
                           domain, version, sha256, size, schema_version, schema_fingerprint, device_id, created_at
                    FROM sync_domain_snapshots
                    WHERE account_id = ?
                    ORDER BY domain, version DESC
                )
                SELECT l.domain, l.version, l.sha256, l.size, l.schema_version, l.schema_fingerprint,
                       l.device_id, l.created_at, s.history_count, s.history_bytes
                FROM latest l
                JOIN stats s ON s.domain = l.domain
                ORDER BY l.domain
                """, domainHeadMapper(), account, account);
        Map<SyncDomain, DomainHead> domains = new EnumMap<>(SyncDomain.class);
        for (DomainHead row : rows) {
            domains.put(row.domain(), row);
        }
        Long fileBytesValue = jdbc.queryForObject(
                "SELECT COALESCE(SUM(size), 0) FROM sync_files WHERE account_id = ?",
                Long.class, account);
        long fileBytes = fileBytesValue == null ? 0L : fileBytesValue;
        ModelConfigState modelState = getModelConfigRaw(account);
        return new SyncHeadSummary(
                domains,
                fileBytes,
                new ModelConfigSummary(modelState.enabled(), modelState.version()));
    }

    public DomainDownload download(String account, SyncDomain domain, long version) {
        List<StoredRow> rows = jdbc.query("""
                SELECT domain, version, sha256, size, schema_version, schema_fingerprint, device_id, created_at, storage_path
                FROM sync_domain_snapshots
                WHERE account_id = ? AND domain = ? AND version = ?
                """, storedMapper(), account, domain.wireName(), version);
        if (rows.isEmpty()) return null;
        StoredRow row = rows.getFirst();
        Path path = resolve(row.storagePath());
        try {
            if (!Files.isRegularFile(path) || Files.size(path) != row.size()) {
                throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
            }
            byte[] bytes = Files.readAllBytes(path);
            return new DomainDownload(
                    new DomainHead(row.domain(), row.version(), row.sha256(), row.size(),
                            row.schemaVersion(), row.schemaFingerprint(), row.deviceId(),
                            row.createdAt(), 1, row.size()),
                    bytes);
        } catch (IOException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    /**
     * 单事务多域原子提交：
     * <ul>
     *   <li>仅校验并推进本次提交涉及的域，正交域永不互相 409 冲突；</li>
     *   <li>同一 {@code commitId} 幂等重试返回原提交结果；</li>
     *   <li>跨全部 6 域保留版本联合计算附件引用，精准回收无引用附件。</li>
     * </ul>
     */
    public CommitResult commit(
            String account,
            String commitId,
            String deviceId,
            int schemaVersion,
            String schemaFingerprint,
            Map<SyncDomain, DomainUploadInput> uploads,
            Map<SyncDomain, Long> pruneDomains,
            boolean cleanup) {
        if (uploads.isEmpty() && (!cleanup || pruneDomains.isEmpty())) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
        for (DomainUploadInput upload : uploads.values()) {
            if (upload.bytes().length == 0 || upload.bytes().length > MAX_DOMAIN_SNAPSHOT_BYTES) {
                throw new ApiException(ApiErrorCode.PAYLOAD_TOO_LARGE);
            }
        }
        List<Path> writtenTargets = new ArrayList<>();
        LockedCommit locked;
        try {
            locked = transactions.execute(status -> commitLocked(
                    account, commitId, deviceId, schemaVersion, schemaFingerprint,
                    uploads, pruneDomains, cleanup, writtenTargets));
        } catch (RuntimeException exception) {
            for (Path target : writtenTargets) {
                deleteQuietly(target);
            }
            throw exception;
        }
        if (locked == null) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
        for (Path path : locked.snapshotDeletions()) {
            deleteQuietly(path);
        }
        for (FilePrune prune : locked.filePrunes()) {
            pruneOrphanFile(account, prune);
        }
        return locked.result();
    }

    private LockedCommit commitLocked(
            String account,
            String commitId,
            String deviceId,
            int schemaVersion,
            String schemaFingerprint,
            Map<SyncDomain, DomainUploadInput> uploads,
            Map<SyncDomain, Long> pruneDomains,
            boolean cleanup,
            List<Path> writtenTargets) {
        lockAccount(account);

        // 1. 幂等检查：相同 commitId 已提交时校验域与摘要一致并直接返回。
        if (!uploads.isEmpty()) {
            List<StoredRow> previous = jdbc.query("""
                    SELECT domain, version, sha256, size, schema_version, schema_fingerprint, device_id, created_at, storage_path
                    FROM sync_domain_snapshots
                    WHERE account_id = ? AND commit_id = ?
                    """, storedMapper(), account, commitId);
            if (!previous.isEmpty()) {
                if (previous.size() != uploads.size()) {
                    throw new ApiException(ApiErrorCode.BAD_REQUEST);
                }
                for (StoredRow row : previous) {
                    DomainUploadInput expected = uploads.get(row.domain());
                    if (expected == null || !expected.sha256().equals(row.sha256())) {
                        throw new ApiException(ApiErrorCode.BAD_REQUEST);
                    }
                }
                SyncHeadSummary summary = readHeadSummary(account);
                Map<SyncDomain, DomainHead> committed = new EnumMap<>(SyncDomain.class);
                for (StoredRow row : previous) {
                    DomainHead head = summary.domains().get(row.domain());
                    committed.put(row.domain(), head != null ? head : new DomainHead(
                            row.domain(), row.version(), row.sha256(), row.size(),
                            row.schemaVersion(), row.schemaFingerprint(), row.deviceId(),
                            row.createdAt(), 1, row.size()));
                }
                return new LockedCommit(new CommitResult(committed, summary, false), List.of(), List.of());
            }
        }

        // 2. 跨版本基线隔离 + 乐观并发校验。
        SyncHeadSummary existingHead = readHeadSummary(account);
        if (!existingHead.domains().isEmpty()) {
            for (DomainHead head : existingHead.domains().values()) {
                if (head.schemaVersion() != schemaVersion
                        || !head.schemaFingerprint().equals(schemaFingerprint)) {
                    throw new ApiException(ApiErrorCode.CONFLICT);
                }
            }
        }
        Map<SyncDomain, Long> currentVersions = readCurrentVersions(account);
        for (Map.Entry<SyncDomain, DomainUploadInput> entry : uploads.entrySet()) {
            SyncDomain domain = entry.getKey();
            DomainUploadInput upload = entry.getValue();
            long current = currentVersions.getOrDefault(domain, 0L);
            if (cleanup && upload.baseVersion() == 0) {
                throw new ApiException(ApiErrorCode.BAD_REQUEST);
            }
            if (current != upload.baseVersion()) {
                throw new ApiException(ApiErrorCode.CONFLICT);
            }
        }
        for (Map.Entry<SyncDomain, Long> entry : pruneDomains.entrySet()) {
            SyncDomain domain = entry.getKey();
            long expectedVersion = entry.getValue();
            long current = currentVersions.getOrDefault(domain, 0L);
            if (expectedVersion <= 0 || current != expectedVersion) {
                throw new ApiException(ApiErrorCode.CONFLICT);
            }
        }

        // 3. 附件齐全校验（合并本次所有上传域引用的附件）。
        Map<String, Long> requiredAttachments = new HashMap<>();
        for (DomainUploadInput upload : uploads.values()) {
            for (Map.Entry<String, Long> entry : upload.attachmentSizes().entrySet()) {
                Long prev = requiredAttachments.putIfAbsent(entry.getKey(), entry.getValue());
                if (prev != null && prev.longValue() != entry.getValue().longValue()) {
                    throw new ApiException(ApiErrorCode.BAD_REQUEST);
                }
            }
        }
        if (!requiredAttachments.isEmpty()) {
            List<FileRow> files = jdbc.query("""
                    SELECT sha256, size, storage_path, created_at
                    FROM sync_files
                    WHERE account_id = ?
                    """, fileMapper(), account);
            Map<String, FileRow> available = new HashMap<>();
            for (FileRow file : files) {
                available.put(file.sha256(), file);
            }
            for (Map.Entry<String, Long> entry : requiredAttachments.entrySet()) {
                FileRow file = available.get(entry.getKey());
                if (file == null || file.size() != entry.getValue()) {
                    throw new ApiException(ApiErrorCode.BAD_REQUEST);
                }
                if (needsRepair(resolve(file.storagePath()), file.size())) {
                    throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
                }
            }
        }

        // 4. 原子写入所有上传域的快照文件与数据库记录。
        Instant createdAt = Instant.now();
        for (SyncDomain domain : SyncDomain.values()) {
            DomainUploadInput upload = uploads.get(domain);
            if (upload == null) continue;
            long nextVersion = currentVersions.getOrDefault(domain, 0L) + 1;
            String relative = account + "/domains/" + domain.wireName()
                    + "/v" + nextVersion + "-" + upload.sha256() + ".json.gz";
            Path target = resolve(relative);
            writeAtomic(target, upload.bytes());
            writtenTargets.add(target);
            jdbc.update("""
                    INSERT INTO sync_domain_snapshots
                        (account_id, domain, version, sha256, size, schema_version, schema_fingerprint,
                         device_id, commit_id, storage_path, created_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, account, domain.wireName(), nextVersion, upload.sha256(), upload.bytes().length,
                    schemaVersion, schemaFingerprint, deviceId, commitId, relative, Timestamp.from(createdAt));
        }

        // 5. 按域裁剪历史快照，并在有快照被淘汰或清理模式时联合全量保留快照做附件 GC。
        Map<SyncDomain, Integer> pruneLimits = new EnumMap<>(SyncDomain.class);
        for (SyncDomain domain : uploads.keySet()) {
            pruneLimits.put(domain, cleanup ? 1 : RETAINED_SNAPSHOTS);
        }
        for (SyncDomain domain : pruneDomains.keySet()) {
            pruneLimits.put(domain, 1);
        }
        PruneResult prune = pruneLocked(account, pruneLimits, cleanup);

        // 6. 读取提交后的最新头视图。
        SyncHeadSummary summary = readHeadSummary(account);
        Map<SyncDomain, DomainHead> committed = new EnumMap<>(SyncDomain.class);
        for (SyncDomain domain : uploads.keySet()) {
            DomainHead head = summary.domains().get(domain);
            if (head != null) {
                committed.put(domain, head);
            }
        }
        for (SyncDomain domain : pruneDomains.keySet()) {
            DomainHead head = summary.domains().get(domain);
            if (head != null) {
                committed.put(domain, head);
            }
        }
        return new LockedCommit(
                new CommitResult(committed, summary, true),
                prune.snapshotDeletions(),
                prune.filePrunes());
    }

    private Map<SyncDomain, Long> readCurrentVersions(String account) {
        List<Map.Entry<SyncDomain, Long>> rows = jdbc.query("""
                SELECT domain, MAX(version) AS version
                FROM sync_domain_snapshots
                WHERE account_id = ?
                GROUP BY domain
                """, (rs, index) -> Map.entry(
                SyncDomain.parse(rs.getString("domain")),
                rs.getLong("version")), account);
        Map<SyncDomain, Long> map = new EnumMap<>(SyncDomain.class);
        for (Map.Entry<SyncDomain, Long> entry : rows) {
            map.put(entry.getKey(), entry.getValue());
        }
        return map;
    }

    private PruneResult pruneLocked(String account, Map<SyncDomain, Integer> pruneLimits, boolean strictGc) {
        List<Path> snapshotDeletions = new ArrayList<>();
        for (Map.Entry<SyncDomain, Integer> entry : pruneLimits.entrySet()) {
            SyncDomain domain = entry.getKey();
            int retain = entry.getValue();
            List<StoredRow> rows = jdbc.query("""
                    SELECT domain, version, sha256, size, schema_version, schema_fingerprint, device_id, created_at, storage_path
                    FROM sync_domain_snapshots
                    WHERE account_id = ? AND domain = ?
                    ORDER BY version DESC
                    """, storedMapper(), account, domain.wireName());
            if (rows.size() <= retain) continue;
            for (int i = retain; i < rows.size(); i++) {
                StoredRow row = rows.get(i);
                jdbc.update("DELETE FROM sync_domain_snapshots WHERE account_id = ? AND domain = ? AND version = ?",
                        account, domain.wireName(), row.version());
                snapshotDeletions.add(resolve(row.storagePath()));
            }
        }
        if (snapshotDeletions.isEmpty() && !strictGc) {
            return new PruneResult(List.of(), List.of());
        }
        // 联合账号下所有域的全部保留快照计算附件引用并集，防止误删其他域引用的共享附件。
        List<StoredRow> allRetained = jdbc.query("""
                SELECT domain, version, sha256, size, schema_version, schema_fingerprint, device_id, created_at, storage_path
                FROM sync_domain_snapshots
                WHERE account_id = ?
                """, storedMapper(), account);
        Set<String> referenced = new HashSet<>();
        for (StoredRow row : allRetained) {
            Set<String> hashes = attachmentHashesFromFile(resolve(row.storagePath()));
            if (hashes == null) {
                if (strictGc) {
                    throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
                }
                return new PruneResult(snapshotDeletions, List.of());
            }
            referenced.addAll(hashes);
        }
        List<FilePrune> filePrunes = new ArrayList<>();
        List<FileRow> files = jdbc.query("""
                SELECT sha256, size, storage_path, created_at
                FROM sync_files
                WHERE account_id = ?
                """, fileMapper(), account);
        for (FileRow file : files) {
            if (!referenced.contains(file.sha256())) {
                jdbc.update("DELETE FROM sync_files WHERE account_id = ? AND sha256 = ?",
                        account, file.sha256());
                filePrunes.add(new FilePrune(file.sha256(), resolve(file.storagePath())));
            }
        }
        return new PruneResult(snapshotDeletions, filePrunes);
    }

    private Set<String> attachmentHashesFromFile(Path path) {
        try {
            if (!Files.isRegularFile(path)) return null;
            byte[] compressed = Files.readAllBytes(path);
            JsonNode rootNode = mapper.readTree(gunzip(compressed));
            if (rootNode == null || !rootNode.isObject()) return null;
            JsonNode attachments = rootNode.get("attachments");
            if (attachments == null || !attachments.isArray()) return null;
            Set<String> hashes = new HashSet<>();
            for (JsonNode item : attachments) {
                if (item == null || !item.isObject()) return null;
                JsonNode sha = item.get("sha256");
                if (sha == null || !sha.isString() || !SHA256.matcher(sha.asString()).matches()) {
                    return null;
                }
                hashes.add(sha.asString());
            }
            return hashes;
        } catch (IOException | RuntimeException exception) {
            return null;
        }
    }

    private void pruneOrphanFile(String account, FilePrune prune) {
        try {
            transactions.execute(status -> {
                lockAccount(account);
                List<String> rows = jdbc.query("""
                        SELECT sha256
                        FROM sync_files
                        WHERE account_id = ? AND sha256 = ?
                        """, (result, index) -> result.getString("sha256").trim(), account, prune.sha256());
                if (rows.isEmpty()) {
                    deleteQuietly(prune.path());
                }
                return null;
            });
        } catch (RuntimeException ignored) {
            // 清理失败仅保留无引用文件，不影响已提交的同步数据。
        }
    }

    // -------------------------------------------------------------------------
    // 内容寻址附件（sync_files）
    // -------------------------------------------------------------------------

    public FileInfo fileInfo(String account, String sha256) {
        List<FileRow> rows = jdbc.query("""
                SELECT sha256, size, storage_path, created_at
                FROM sync_files
                WHERE account_id = ? AND sha256 = ?
                """, fileMapper(), account, sha256);
        if (rows.isEmpty()) return null;
        FileRow row = rows.getFirst();
        Path path = resolve(row.storagePath());
        try {
            if (!Files.isRegularFile(path) || Files.size(path) != row.size()) return null;
        } catch (IOException exception) {
            return null;
        }
        return new FileInfo(row.sha256(), row.size(), row.createdAt());
    }

    public byte[] readFile(String account, String sha256) {
        List<FileRow> rows = jdbc.query("""
                SELECT sha256, size, storage_path, created_at
                FROM sync_files
                WHERE account_id = ? AND sha256 = ?
                """, fileMapper(), account, sha256);
        if (rows.isEmpty()) return null;
        FileRow row = rows.getFirst();
        try {
            Path path = resolve(row.storagePath());
            if (!Files.isRegularFile(path) || Files.size(path) != row.size()) {
                throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
            }
            return Files.readAllBytes(path);
        } catch (IOException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    public FileInfo putFile(String account, String sha256, byte[] bytes) {
        if (bytes.length == 0 || bytes.length > MAX_FILE_BYTES) {
            throw new ApiException(ApiErrorCode.PAYLOAD_TOO_LARGE);
        }
        AtomicReference<Path> writtenTarget = new AtomicReference<>();
        try {
            return transactions.execute(status -> {
                lockAccount(account);
                List<FileRow> rows = jdbc.query("""
                        SELECT sha256, size, storage_path, created_at
                        FROM sync_files
                        WHERE account_id = ? AND sha256 = ?
                        """, fileMapper(), account, sha256);
                if (!rows.isEmpty()) {
                    FileRow row = rows.getFirst();
                    Path existing = resolve(row.storagePath());
                    if (needsRepair(existing, bytes.length)) writeAtomic(existing, bytes);
                    return new FileInfo(row.sha256(), row.size(), row.createdAt());
                }
                String relative = account + "/files/" + sha256;
                Path target = resolve(relative);
                writeAtomic(target, bytes);
                writtenTarget.set(target);
                Instant createdAt = Instant.now();
                jdbc.update("""
                        INSERT INTO sync_files (account_id, sha256, size, storage_path, created_at)
                        VALUES (?, ?, ?, ?, ?)
                        """, account, sha256, bytes.length, relative, Timestamp.from(createdAt));
                return new FileInfo(sha256, bytes.length, createdAt);
            });
        } catch (RuntimeException exception) {
            Path target = writtenTarget.get();
            if (target != null) deleteQuietly(target);
            throw exception;
        }
    }

    // -------------------------------------------------------------------------
    // 模型配置域（零历史版本、关闭即擦除，统一归入本仓储）
    // -------------------------------------------------------------------------

    public ModelConfigState getModelConfig(String account) {
        return getModelConfigRaw(account);
    }

    private ModelConfigState getModelConfigRaw(String account) {
        List<ModelConfigState> rows = jdbc.query("""
                SELECT enabled, version, payload::text AS payload
                FROM sync_model_config
                WHERE account_id = ?
                """, (rs, index) -> new ModelConfigState(
                rs.getBoolean("enabled"),
                rs.getLong("version"),
                rs.getString("payload")), account);
        return rows.isEmpty() ? new ModelConfigState(false, 0, null) : rows.getFirst();
    }

    public ModelConfigState setModelConfigEnabled(String account, boolean enabled) {
        return transactions.execute(status -> {
            ModelConfigState current = lockModelConfigState(account);
            if (current.enabled() == enabled) return current;
            jdbc.update("""
                    UPDATE sync_model_config
                    SET enabled = ?, version = version + 1,
                        payload = CASE WHEN ? THEN payload ELSE NULL END
                    WHERE account_id = ?
                    """, enabled, enabled, account);
            return getModelConfigRaw(account);
        });
    }

    public ModelConfigState putModelConfig(String account, long baseVersion, String payload) {
        return transactions.execute(status -> {
            ModelConfigState current = lockModelConfigState(account);
            if (!current.enabled()) throw new ApiException(ApiErrorCode.FORBIDDEN);
            if (current.version() != baseVersion) throw new ApiException(ApiErrorCode.CONFLICT);
            jdbc.update("""
                    UPDATE sync_model_config
                    SET version = version + 1, payload = CAST(? AS jsonb)
                    WHERE account_id = ?
                    """, payload, account);
            return getModelConfigRaw(account);
        });
    }

    private ModelConfigState lockModelConfigState(String account) {
        jdbc.update("""
                INSERT INTO sync_model_config (account_id) VALUES (?) ON CONFLICT DO NOTHING
                """, account);
        return jdbc.queryForObject("""
                SELECT enabled, version, payload::text AS payload
                FROM sync_model_config
                WHERE account_id = ?
                FOR UPDATE
                """, (rs, index) -> new ModelConfigState(
                rs.getBoolean("enabled"),
                rs.getLong("version"),
                rs.getString("payload")), account);
    }

    // -------------------------------------------------------------------------
    // 工具与内部类型
    // -------------------------------------------------------------------------

    private static boolean needsRepair(Path existing, long expectedSize) {
        try {
            return !Files.isRegularFile(existing) || Files.size(existing) != expectedSize;
        } catch (IOException exception) {
            return true;
        }
    }

    private void lockAccount(String account) {
        jdbc.query("SELECT pg_advisory_xact_lock(hashtextextended(?, 0))", result -> {
        }, account);
    }

    private Path resolve(String relative) {
        Path resolved = root.resolve(relative).normalize();
        if (!resolved.startsWith(root)) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
        return resolved;
    }

    private static void writeAtomic(Path target, byte[] bytes) {
        Path temp = target.resolveSibling(target.getFileName() + "." + UUID.randomUUID() + ".tmp");
        try {
            Files.createDirectories(target.getParent());
            Files.write(temp, bytes);
            try {
                Files.move(temp, target, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            } catch (AtomicMoveNotSupportedException exception) {
                Files.move(temp, target, StandardCopyOption.REPLACE_EXISTING);
            }
        } catch (IOException exception) {
            deleteQuietly(temp);
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    private static void deleteQuietly(Path path) {
        try {
            Files.deleteIfExists(path);
        } catch (IOException ignored) {
            // 忽略文件清理异常，不影响已提交元数据。
        }
    }

    static byte[] gunzip(byte[] compressed) throws IOException {
        try (GZIPInputStream input = new GZIPInputStream(new ByteArrayInputStream(compressed));
             ByteArrayOutputStream output = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[8192];
            int total = 0;
            int read;
            while ((read = input.read(buffer)) != -1) {
                total += read;
                if (total > MAX_UNCOMPRESSED_BYTES) {
                    throw new IOException("snapshot decompressed too large");
                }
                output.write(buffer, 0, read);
            }
            return output.toByteArray();
        }
    }

    private RowMapper<DomainHead> domainHeadMapper() {
        return (result, index) -> new DomainHead(
                SyncDomain.parse(result.getString("domain")),
                result.getLong("version"),
                result.getString("sha256").trim(),
                result.getLong("size"),
                result.getInt("schema_version"),
                result.getString("schema_fingerprint"),
                result.getString("device_id"),
                result.getTimestamp("created_at").toInstant(),
                result.getLong("history_count"),
                result.getLong("history_bytes"));
    }

    private RowMapper<StoredRow> storedMapper() {
        return (result, index) -> new StoredRow(
                SyncDomain.parse(result.getString("domain")),
                result.getLong("version"),
                result.getString("sha256").trim(),
                result.getLong("size"),
                result.getInt("schema_version"),
                result.getString("schema_fingerprint"),
                result.getString("device_id"),
                result.getTimestamp("created_at").toInstant(),
                result.getString("storage_path"));
    }

    private RowMapper<FileRow> fileMapper() {
        return (result, index) -> new FileRow(
                result.getString("sha256").trim(),
                result.getLong("size"),
                result.getString("storage_path"),
                result.getTimestamp("created_at").toInstant());
    }

    public record DomainHead(
            SyncDomain domain,
            long version,
            String sha256,
            long size,
            int schemaVersion,
            String schemaFingerprint,
            String deviceId,
            Instant createdAt,
            long historyCount,
            long historyBytes) {
    }

    public record ModelConfigSummary(boolean enabled, long version) {
    }

    public record SyncHeadSummary(
            Map<SyncDomain, DomainHead> domains,
            long fileBytes,
            ModelConfigSummary modelConfig) {
    }

    public record DomainDownload(DomainHead head, byte[] bytes) {
    }

    public record DomainUploadInput(
            long baseVersion,
            String sha256,
            byte[] bytes,
            Map<String, Long> attachmentSizes) {
    }

    public record CommitResult(
            Map<SyncDomain, DomainHead> committed,
            SyncHeadSummary head,
            boolean created) {
    }

    public record FileInfo(String sha256, long size, Instant createdAt) {
    }

    public record ModelConfigState(boolean enabled, long version, String payload) {
    }

    private record PruneResult(List<Path> snapshotDeletions, List<FilePrune> filePrunes) {
    }

    private record FilePrune(String sha256, Path path) {
    }

    private record LockedCommit(CommitResult result, List<Path> snapshotDeletions, List<FilePrune> filePrunes) {
    }

    private record StoredRow(
            SyncDomain domain,
            long version,
            String sha256,
            long size,
            int schemaVersion,
            String schemaFingerprint,
            String deviceId,
            Instant createdAt,
            String storagePath) {
    }

    private record FileRow(String sha256, long size, String storagePath, Instant createdAt) {
    }
}
