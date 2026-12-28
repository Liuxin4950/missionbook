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
 * 整库快照与附件仓储：元数据落 PostgreSQL，字节落配置目录；
 * 账号级事务锁保证版本连续与并发上传只有一个成功，uploadId 保证响应丢失后的幂等重试。
 */
@Repository
public class SnapshotSyncStore {

    /** 保留最近 20 个快照版本。 */
    static final int RETAINED_SNAPSHOTS = 20;
    /** 单快照 gzip 字节上限 64 MiB。 */
    static final int MAX_SNAPSHOT_BYTES = 64 * 1024 * 1024;
    /** 单个附件上限 20 MiB，与备份一致。 */
    static final int MAX_FILE_BYTES = 20 * 1024 * 1024;
    /** 解压后快照上限，避免压缩炸弹耗尽内存。 */
    private static final int MAX_UNCOMPRESSED_BYTES = 256 * 1024 * 1024;
    private static final Pattern SHA256 = Pattern.compile("[0-9a-f]{64}");

    private final JdbcTemplate jdbc;
    private final TransactionTemplate transactions;
    private final Path root;
    private final ObjectMapper mapper;

    public SnapshotSyncStore(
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

    public Head head(String account) {
        List<Head> rows = jdbc.query("""
                SELECT version, sha256, size, schema_version, schema_fingerprint, device_id, created_at
                FROM sync_snapshots
                WHERE account_id = ?
                ORDER BY version DESC
                LIMIT 1
                """, headMapper(), account);
        return rows.isEmpty() ? null : rows.getFirst();
    }

    /** 只汇总当前账号的已登记快照与去重附件，单条查询保证同一读视图。 */
    public StorageUsage storageUsage(String account) {
        return jdbc.queryForObject("""
                SELECT COALESCE(MAX(version), 0), COUNT(*), COALESCE(SUM(size), 0),
                       (SELECT COALESCE(SUM(size), 0) FROM sync_files WHERE account_id = ?)
                FROM sync_snapshots WHERE account_id = ?
                """, (rs, index) -> new StorageUsage(rs.getLong(1), rs.getLong(2),
                rs.getLong(3), rs.getLong(4)), account, account);
    }

    public record StorageUsage(long version, long snapshots, long snapshotBytes, long fileBytes) {}

    public Download download(String account, long version) {
        List<StoredRow> rows = jdbc.query("""
                SELECT version, sha256, size, schema_version, schema_fingerprint, device_id, created_at, storage_path
                FROM sync_snapshots
                WHERE account_id = ? AND version = ?
                """, storedMapper(), account, version);
        if (rows.isEmpty()) return null;
        StoredRow row = rows.getFirst();
        Path path = resolve(row.storagePath());
        try {
            if (!Files.isRegularFile(path) || Files.size(path) != row.size()) {
                throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
            }
            byte[] bytes = Files.readAllBytes(path);
            return new Download(new Head(row.version, row.sha256, row.size, row.schemaVersion,
                    row.schemaFingerprint, row.deviceId, row.createdAt), bytes);
        } catch (IOException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    /**
     * 写入快照：同一 uploadId 返回原结果；校验 head 版本、附件齐全后落文件与元数据并清理旧版本。
     */
    public Upload upload(
            String account,
            long baseVersion,
            String uploadId,
            String deviceId,
            int schemaVersion,
            String schemaFingerprint,
            String sha256,
            byte[] bytes,
            Map<String, Long> attachmentSizes) {
        return save(account, baseVersion, uploadId, deviceId, schemaVersion, schemaFingerprint,
                sha256, bytes, attachmentSizes, false);
    }

    Upload save(String account, long baseVersion, String uploadId, String deviceId,
                int schemaVersion, String schemaFingerprint, String sha256, byte[] bytes,
                Map<String, Long> attachmentSizes, boolean cleanup) {
        if (bytes.length == 0 || bytes.length > MAX_SNAPSHOT_BYTES) {
            throw new ApiException(ApiErrorCode.PAYLOAD_TOO_LARGE);
        }
        AtomicReference<Path> writtenTarget = new AtomicReference<>();
        LockedUpload locked;
        try {
            locked = transactions.execute(status -> uploadLocked(account, baseVersion, uploadId,
                    deviceId, schemaVersion, schemaFingerprint, sha256, bytes, attachmentSizes, writtenTarget, cleanup));
        } catch (RuntimeException exception) {
            // 事务回滚时回收本次新写入的快照文件，避免留下无数据库行的孤儿文件。
            Path target = writtenTarget.get();
            if (target != null) deleteQuietly(target);
            throw exception;
        }
        if (locked == null) throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        // 快照路径按版本唯一不复用，提交后可安全删除被淘汰版本；
        // 附件路径按 sha256 复用，必须在账号锁内二次确认无引用后再删除。
        for (Path path : locked.snapshotDeletions()) deleteQuietly(path);
        for (FilePrune prune : locked.filePrunes()) pruneOrphanFile(account, prune);
        return locked.upload();
    }

    private LockedUpload uploadLocked(
            String account,
            long baseVersion,
            String uploadId,
            String deviceId,
            int schemaVersion,
            String schemaFingerprint,
            String sha256,
            byte[] bytes,
            Map<String, Long> attachmentSizes,
            AtomicReference<Path> writtenTarget, boolean cleanup) {
        lockAccount(account);
        // 幂等：同一客户端上传编号已经提交过（哪怕响应丢失后重试），直接返回原版本。
        List<Head> previous = jdbc.query("""
                SELECT version, sha256, size, schema_version, schema_fingerprint, device_id, created_at
                FROM sync_snapshots
                WHERE account_id = ? AND upload_id = ?
                """, headMapper(), account, uploadId);
        if (!previous.isEmpty()) {
            return new LockedUpload(new Upload(previous.getFirst(), false), List.of(), List.of());
        }

        // 锁住账号当前 head 行；无 head 时账号级事务锁已经序列化首个并发上传。
        List<Long> headVersions = jdbc.query("""
                SELECT version
                FROM sync_snapshots
                WHERE account_id = ?
                ORDER BY version DESC
                LIMIT 1
                FOR UPDATE
                """, (result, index) -> result.getLong("version"), account);
        long currentVersion = headVersions.isEmpty() ? 0 : headVersions.getFirst();
        if (currentVersion != baseVersion) {
            throw new ApiException(ApiErrorCode.CONFLICT);
        }
        long nextVersion = currentVersion + 1;
        if (!attachmentSizes.isEmpty()) {
            List<FileRow> files = jdbc.query("""
                    SELECT sha256, size, storage_path, created_at
                    FROM sync_files
                    WHERE account_id = ?
                    """, fileMapper(), account);
            Map<String, FileRow> available = new HashMap<>();
            for (FileRow file : files) available.put(file.sha256(), file);
            for (Map.Entry<String, Long> entry : attachmentSizes.entrySet()) {
                FileRow file = available.get(entry.getKey());
                if (file == null || file.size() != entry.getValue()) {
                    throw new ApiException(ApiErrorCode.BAD_REQUEST);
                }
                if (needsRepair(resolve(file.storagePath()), file.size())) {
                    throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
                }
            }
        }

        String relative = account + "/snapshots/v" + nextVersion + "-" + sha256 + ".json.gz";
        Path target = resolve(relative);
        writeAtomic(target, bytes);
        writtenTarget.set(target);
        Instant createdAt = Instant.now();
        jdbc.update("""
                INSERT INTO sync_snapshots
                    (account_id, version, sha256, size, schema_version, schema_fingerprint,
                     device_id, upload_id, storage_path, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, account, nextVersion, sha256, bytes.length, schemaVersion, schemaFingerprint,
                deviceId, uploadId, relative, Timestamp.from(createdAt));
        PruneResult prune = pruneLocked(account, cleanup ? 1 : RETAINED_SNAPSHOTS);
        return new LockedUpload(
                new Upload(new Head(nextVersion, sha256, bytes.length, schemaVersion,
                        schemaFingerprint, deviceId, createdAt), true),
                prune.snapshotDeletions(),
                prune.filePrunes());
    }

    /**
     * 保留最近 RETAINED_SNAPSHOTS 个快照并删除不再被保留快照引用的附件。
     * 仍在事务内执行，调用方持有账号级事务锁，避免与并发上传交叉。
     */
    private PruneResult pruneLocked(String account, int retain) {
        List<StoredRow> rows = jdbc.query("""
                SELECT version, sha256, size, schema_version, schema_fingerprint, device_id, created_at, storage_path
                FROM sync_snapshots
                WHERE account_id = ?
                ORDER BY version DESC
                """, storedMapper(), account);
        if (rows.size() <= retain && retain != 1) {
            return new PruneResult(List.of(), List.of());
        }
        List<Path> snapshotDeletions = new ArrayList<>();
        List<StoredRow> retained = new ArrayList<>();
        for (StoredRow row : rows) {
            if (retained.size() < retain) {
                retained.add(row);
            } else {
                jdbc.update("DELETE FROM sync_snapshots WHERE account_id = ? AND version = ?",
                        account, row.version);
                snapshotDeletions.add(resolve(row.storagePath));
            }
        }
        Set<String> referenced = new HashSet<>();
        for (StoredRow row : retained) {
            Set<String> hashes = attachmentHashesFromFile(resolve(row.storagePath));
            if (hashes == null) {
                if (retain == 1) throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
                // 任一份保留快照读取/解析失败时中止附件清理，避免误删仍被引用的原件。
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
            if (!referenced.contains(file.sha256)) {
                jdbc.update("DELETE FROM sync_files WHERE account_id = ? AND sha256 = ?",
                        account, file.sha256);
                filePrunes.add(new FilePrune(file.sha256, resolve(file.storagePath)));
            }
        }
        return new PruneResult(snapshotDeletions, filePrunes);
    }

    /** 返回附件哈希集合；读取或解析失败返回 null，由调用方跳过附件删除。 */
    private Set<String> attachmentHashesFromFile(Path path) {
        try {
            if (!Files.isRegularFile(path)) return null;
            byte[] compressed = Files.readAllBytes(path);
            JsonNode root = mapper.readTree(gunzip(compressed));
            if (root == null || !root.isObject()) return null;
            JsonNode attachments = root.get("attachments");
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

    /**
     * 在账号锁内二次确认附件不再被任何 sync_files 行引用后再删除文件，
     * 避免与同 sha256 的重新上传竞态误删新文件。
     */
    private void pruneOrphanFile(String account, FilePrune prune) {
        try {
            transactions.execute(status -> {
                lockAccount(account);
                List<String> rows = jdbc.query("""
                        SELECT sha256
                        FROM sync_files
                        WHERE account_id = ? AND sha256 = ?
                        """, (result, index) -> result.getString("sha256").trim(), account, prune.sha256());
                if (rows.isEmpty()) deleteQuietly(prune.path());
                return null;
            });
        } catch (RuntimeException ignored) {
            // 清理失败只保留无引用文件，不影响已提交的同步数据。
        }
    }

    public FileInfo fileInfo(String account, String sha256) {
        List<FileRow> rows = jdbc.query("""
                SELECT sha256, size, storage_path, created_at
                FROM sync_files
                WHERE account_id = ? AND sha256 = ?
                """, fileMapper(), account, sha256);
        if (rows.isEmpty()) return null;
        FileRow row = rows.getFirst();
        Path path = resolve(row.storagePath);
        try {
            if (!Files.isRegularFile(path) || Files.size(path) != row.size()) return null;
        } catch (IOException exception) {
            return null;
        }
        return new FileInfo(row.sha256, row.size, row.createdAt);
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
            Path path = resolve(row.storagePath);
            if (!Files.isRegularFile(path) || Files.size(path) != row.size()) {
                throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
            }
            return Files.readAllBytes(path);
        } catch (IOException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    /**
     * 附件按内容寻址写入；同一账号同一 sha256 重复上传直接返回已有记录。
     */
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
                    Path existing = resolve(row.storagePath);
                    if (needsRepair(existing, bytes.length)) writeAtomic(existing, bytes);
                    return new FileInfo(row.sha256, row.size, row.createdAt);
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
            // 清理失败保留文件，不影响已提交的数据库元数据。
        }
    }

    /** 解压有上限的 gzip 字节。 */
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

    private RowMapper<Head> headMapper() {
        return (result, index) -> new Head(
                result.getLong("version"),
                result.getString("sha256").trim(),
                result.getLong("size"),
                result.getInt("schema_version"),
                result.getString("schema_fingerprint"),
                result.getString("device_id"),
                result.getTimestamp("created_at").toInstant());
    }

    private RowMapper<StoredRow> storedMapper() {
        return (result, index) -> new StoredRow(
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

    public record Head(
            long version,
            String sha256,
            long size,
            int schemaVersion,
            String schemaFingerprint,
            String deviceId,
            Instant createdAt) {
    }

    public record Download(Head head, byte[] bytes) {
    }

    public record Upload(Head head, boolean created) {
    }

    public record FileInfo(String sha256, long size, Instant createdAt) {
    }

    private record PruneResult(List<Path> snapshotDeletions, List<FilePrune> filePrunes) {
    }

    private record FilePrune(String sha256, Path path) {
    }

    private record LockedUpload(Upload upload, List<Path> snapshotDeletions, List<FilePrune> filePrunes) {
    }

    private record StoredRow(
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
