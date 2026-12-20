package chat.liuxin.missionbook.user.repository;

import chat.liuxin.missionbook.user.model.RefreshTokenRecord;
import lombok.RequiredArgsConstructor;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.HashSet;
import java.util.Optional;
import java.util.Set;
import java.util.UUID;

/**
 * {@code refresh_tokens} 表数据访问层：支持令牌轮换加锁查询、单端登出、全端登出与按设备吊销。
 */
@Repository
@RequiredArgsConstructor
public class RefreshTokenRepository {

    private final JdbcClient jdbcClient;

    public RefreshTokenRecord insert(
            UUID userId,
            String deviceId,
            String tokenHash,
            Instant expiresAt,
            Instant createdAt) {
        return jdbcClient.sql("""
                        INSERT INTO refresh_tokens (user_id, device_id, token_hash, expires_at, created_at)
                        VALUES (:userId, :deviceId, :tokenHash, :expiresAt, :createdAt)
                        RETURNING id, user_id, device_id, token_hash, expires_at, revoked_at, created_at
                        """)
                .param("userId", userId)
                .param("deviceId", deviceId)
                .param("tokenHash", tokenHash)
                .param("expiresAt", toUtcOffsetDateTime(expiresAt))
                .param("createdAt", toUtcOffsetDateTime(createdAt))
                .query(RefreshTokenRepository::mapRefreshTokenRow)
                .single();
    }

    /**
     * 加行级排他锁查询刷新令牌，避免并发刷新绕过一次性轮换校验。
     */
    public Optional<RefreshTokenRecord> findByTokenHashForUpdate(String tokenHash) {
        return jdbcClient.sql("""
                        SELECT id, user_id, device_id, token_hash, expires_at, revoked_at, created_at
                        FROM refresh_tokens
                        WHERE token_hash = :tokenHash
                        FOR UPDATE
                        """)
                .param("tokenHash", tokenHash)
                .query(RefreshTokenRepository::mapRefreshTokenRow)
                .optional();
    }

    public int revokeById(UUID tokenId, Instant revokedAt) {
        return jdbcClient.sql("""
                        UPDATE refresh_tokens
                        SET revoked_at = :revokedAt
                        WHERE id = :id AND revoked_at IS NULL
                        """)
                .param("id", tokenId)
                .param("revokedAt", toUtcOffsetDateTime(revokedAt))
                .update();
    }

    public int revokeActiveByUserAndDevice(UUID userId, String deviceId, Instant revokedAt) {
        return jdbcClient.sql("""
                        UPDATE refresh_tokens
                        SET revoked_at = :revokedAt
                        WHERE user_id = :userId
                          AND device_id = :deviceId
                          AND revoked_at IS NULL
                        """)
                .param("userId", userId)
                .param("deviceId", deviceId)
                .param("revokedAt", toUtcOffsetDateTime(revokedAt))
                .update();
    }

    public int revokeActiveByUserExceptDevice(UUID userId, String keepDeviceId, Instant revokedAt) {
        return jdbcClient.sql("""
                        UPDATE refresh_tokens
                        SET revoked_at = :revokedAt
                        WHERE user_id = :userId
                          AND device_id <> :keepDeviceId
                          AND revoked_at IS NULL
                        """)
                .param("userId", userId)
                .param("keepDeviceId", keepDeviceId)
                .param("revokedAt", toUtcOffsetDateTime(revokedAt))
                .update();
    }

    public int revokeActiveByUser(UUID userId, Instant revokedAt) {
        return jdbcClient.sql("""
                        UPDATE refresh_tokens
                        SET revoked_at = :revokedAt
                        WHERE user_id = :userId
                          AND revoked_at IS NULL
                        """)
                .param("userId", userId)
                .param("revokedAt", toUtcOffsetDateTime(revokedAt))
                .update();
    }

    public Set<String> findActiveDeviceIdsByUser(UUID userId, Instant now) {
        return new HashSet<>(jdbcClient.sql("""
                        SELECT DISTINCT device_id
                        FROM refresh_tokens
                        WHERE user_id = :userId
                          AND revoked_at IS NULL
                          AND expires_at > :now
                        """)
                .param("userId", userId)
                .param("now", toUtcOffsetDateTime(now))
                .query(String.class)
                .list());
    }

    private static OffsetDateTime toUtcOffsetDateTime(Instant instant) {
        return instant.atOffset(ZoneOffset.UTC);
    }

    private static RefreshTokenRecord mapRefreshTokenRow(ResultSet rs, int rowNum) throws SQLException {
        OffsetDateTime revokedAt = rs.getObject("revoked_at", OffsetDateTime.class);
        return new RefreshTokenRecord(
                rs.getObject("id", UUID.class),
                rs.getObject("user_id", UUID.class),
                rs.getString("device_id"),
                rs.getString("token_hash"),
                rs.getObject("expires_at", OffsetDateTime.class).toInstant(),
                revokedAt == null ? null : revokedAt.toInstant(),
                rs.getObject("created_at", OffsetDateTime.class).toInstant());
    }
}
