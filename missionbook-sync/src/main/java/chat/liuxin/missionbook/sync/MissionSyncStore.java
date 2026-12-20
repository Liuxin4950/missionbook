package chat.liuxin.missionbook.sync;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.stereotype.Repository;
import tools.jackson.databind.ObjectMapper;

import javax.sql.DataSource;
import java.util.List;

/**
 * {@code mission_sync_v1} 仓储：复用应用统一数据源，任务快照和删除墓碑共用同一行，每次写入均按账号 + 任务 + 版本乐观锁约束。
 */
@Repository
public class MissionSyncStore {

    private static final int PAGE_SIZE = 12;

    private final JdbcTemplate jdbc;
    private final ObjectMapper mapper;

    public MissionSyncStore(DataSource dataSource, ObjectMapper mapper) {
        this.mapper = mapper;
        this.jdbc = new JdbcTemplate(dataSource);
        this.jdbc.setQueryTimeout(10);
    }

    public Page list(String account, String after) {
        List<Snapshot> rows = jdbc.query("""
                SELECT mission_id, revision, payload
                FROM mission_sync_v1
                WHERE account_id = ? AND mission_id > ?
                ORDER BY mission_id
                LIMIT ?
                """, rowMapper(), account, after, PAGE_SIZE + 1);
        if (rows.size() <= PAGE_SIZE) {
            return new Page(account, rows, null);
        }
        return new Page(account, rows.subList(0, PAGE_SIZE), rows.get(PAGE_SIZE - 1).id());
    }

    public Snapshot write(String account, String id, long baseRevision, MissionSyncTask task) {
        String payload = task == null ? null : mapper.writeValueAsString(task);
        List<Snapshot> written;
        if (baseRevision == 0) {
            written = jdbc.query("""
                    INSERT INTO mission_sync_v1 (account_id, mission_id, revision, payload)
                    VALUES (?, ?, 1, CAST(? AS jsonb))
                    ON CONFLICT DO NOTHING
                    RETURNING mission_id, revision, payload
                    """, rowMapper(), account, id, payload);
        } else {
            // NULL 表示永久删除墓碑；同一内容重试不会推进版本，也不会复活已删除墓碑。
            written = jdbc.query("""
                    UPDATE mission_sync_v1
                    SET revision = revision + 1,
                        payload = CAST(? AS jsonb)
                    WHERE account_id = ?
                      AND mission_id = ?
                      AND revision = ?
                      AND payload IS NOT NULL
                      AND payload IS DISTINCT FROM CAST(? AS jsonb)
                      AND (? OR (payload ->> 'cancelledAt' IS NULL
                                 AND payload ->> 'createdAt' = ?
                                 AND payload ->> 'timeZone' = ?))
                    RETURNING mission_id, revision, payload
                    """,
                    rowMapper(),
                    payload,
                    account,
                    id,
                    baseRevision,
                    payload,
                    task == null,
                    task == null ? null : task.createdAt().toString(),
                    task == null ? null : task.timeZone());
        }
        if (!written.isEmpty()) {
            return written.getFirst();
        }
        // 请求已提交但响应丢失时，读回同一快照并返回原版本，保证幂等重试。
        List<Snapshot> current = jdbc.query("""
                SELECT mission_id, revision, payload
                FROM mission_sync_v1
                WHERE account_id = ?
                  AND mission_id = ?
                  AND revision >= ?
                  AND payload IS NOT DISTINCT FROM CAST(? AS jsonb)
                """, rowMapper(), account, id, baseRevision, payload);
        return current.isEmpty() ? null : current.getFirst();
    }

    private RowMapper<Snapshot> rowMapper() {
        return (result, index) -> {
            String json = result.getString("payload");
            return new Snapshot(
                    result.getString("mission_id"),
                    result.getLong("revision"),
                    json == null ? null : mapper.readValue(json, MissionSyncTask.class));
        };
    }

    public record Snapshot(String id, long revision, MissionSyncTask task) {
    }

    public record Page(String account, List<Snapshot> missions, String nextAfter) {
    }
}
