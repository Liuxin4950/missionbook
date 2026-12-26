package chat.liuxin.missionbook.sync;

import chat.liuxin.missionbook.common.error.ApiErrorCode;
import chat.liuxin.missionbook.common.error.ApiException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.datasource.DataSourceTransactionManager;
import org.springframework.stereotype.Repository;
import org.springframework.transaction.support.TransactionTemplate;

import javax.sql.DataSource;
import java.util.List;

/** 按账号持有一份当前配置；账号行锁串行化开关和上传。 */
@Repository
public class ModelConfigSyncStore {
    private final JdbcTemplate jdbc;
    private final TransactionTemplate transactions;

    public ModelConfigSyncStore(DataSource dataSource) {
        jdbc = new JdbcTemplate(dataSource);
        jdbc.setQueryTimeout(30);
        transactions = new TransactionTemplate(new DataSourceTransactionManager(dataSource));
    }

    public State get(String account) {
        List<State> rows = jdbc.query("""
                SELECT enabled, version, payload::text AS payload
                FROM sync_model_config WHERE account_id = ?
                """, (rs, n) -> new State(rs.getBoolean("enabled"), rs.getLong("version"),
                rs.getString("payload")), account);
        return rows.isEmpty() ? new State(false, 0, null) : rows.getFirst();
    }

    public State setEnabled(String account, boolean enabled) {
        return transactions.execute(status -> {
            State current = lockState(account);
            if (current.enabled() == enabled) return current;
            jdbc.update("""
                    UPDATE sync_model_config SET enabled = ?, version = version + 1,
                           payload = CASE WHEN ? THEN payload ELSE NULL END
                    WHERE account_id = ?
                    """, enabled, enabled, account);
            return get(account);
        });
    }

    public State put(String account, long baseVersion, String payload) {
        return transactions.execute(status -> {
            State current = lockState(account);
            if (!current.enabled()) throw new ApiException(ApiErrorCode.FORBIDDEN);
            if (current.version() != baseVersion) throw new ApiException(ApiErrorCode.CONFLICT);
            jdbc.update("""
                    UPDATE sync_model_config SET version = version + 1, payload = CAST(? AS jsonb)
                    WHERE account_id = ?
                    """, payload, account);
            return get(account);
        });
    }

    private State lockState(String account) {
        jdbc.update("""
                INSERT INTO sync_model_config (account_id) VALUES (?) ON CONFLICT DO NOTHING
                """, account);
        return jdbc.queryForObject("""
                SELECT enabled, version, payload::text AS payload
                FROM sync_model_config WHERE account_id = ? FOR UPDATE
                """, (rs, n) -> new State(rs.getBoolean("enabled"), rs.getLong("version"),
                rs.getString("payload")), account);
    }

    public record State(boolean enabled, long version, String payload) {}
}
