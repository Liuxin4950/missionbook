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
            UUID sessionId,
            String tokenHash,
            Instant expiresAt,
            Instant createdAt) {
        return jdbcClient.sql("""
                        INSERT INTO refresh_tokens (user_id, device_id, session_id, token_hash, expires_at, created_at)
                        VALUES (:userId, :deviceId, :sessionId, :tokenHash, :expiresAt, :createdAt)
                        RETURNING id, user_id, device_id, session_id, token_hash, expires_at, revoked_at, created_at
                        """)
                .param("userId", userId)
                .param("deviceId", deviceId)
                .param("sessionId", sessionId)
                .param("tokenHash", tokenHash)
                .param("expiresAt", toUtcOffsetDateTime(expiresAt))
                .param("createdAt", toUtcOffsetDateTime(createdAt))
                .query(RefreshTokenRepository::mapRefreshTokenRow)
                .single();
    }

    public Optional<RefreshTokenRecord> findByTokenHash(String tokenHash) {
        return jdbcClient.sql("""
                        SELECT id, user_id, device_id, session_id, token_hash, expires_at, revoked_at, created_at
                        FROM refresh_tokens
                        WHERE token_hash = :tokenHash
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

    public int revokeActiveSession(UUID sessionId, Instant revokedAt) {
        return jdbcClient.sql("""
                        UPDATE refresh_tokens
                        SET revoked_at = :revokedAt
                        WHERE session_id = :sessionId AND revoked_at IS NULL
                        """)
                .param("sessionId", sessionId)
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

    /**
     * 判断指定设备当前是否仍持有未吊销且未过期的刷新令牌（用于远程踢出/登出后的即时权限收口）。
     */
    public boolean hasActiveSession(UUID userId, String deviceId, UUID sessionId, Instant now) {
        return Boolean.TRUE.equals(jdbcClient.sql("""
                        SELECT EXISTS (
                            SELECT 1
                            FROM refresh_tokens
                            WHERE user_id = :userId
                              AND device_id = :deviceId
                              AND revoked_at IS NULL
                              AND session_id = :sessionId
                              AND expires_at > :now
                        )
                        """)
                .param("userId", userId)
                .param("deviceId", deviceId)
                .param("sessionId", sessionId)
                .param("now", toUtcOffsetDateTime(now))
                .query(Boolean.class)
                .single());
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
                rs.getObject("session_id", UUID.class),
                rs.getString("token_hash"),
                rs.getObject("expires_at", OffsetDateTime.class).toInstant(),
                revokedAt == null ? null : revokedAt.toInstant(),
                rs.getObject("created_at", OffsetDateTime.class).toInstant());
    }
}
