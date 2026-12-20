package chat.liuxin.missionbook.user.repository;

import chat.liuxin.missionbook.user.model.UserAccount;
import lombok.RequiredArgsConstructor;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Types;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.Optional;
import java.util.UUID;

/**
 * {@code users} 表数据访问层（PostgreSQL + JdbcClient）。
 */
@Repository
@RequiredArgsConstructor
public class UserRepository {

    private final JdbcClient jdbcClient;

    public boolean existsByEmail(String normalizedEmail) {
        Boolean exists = jdbcClient.sql("""
                        SELECT EXISTS (
                            SELECT 1
                            FROM users
                            WHERE email = :email
                        )
                        """)
                .param("email", normalizedEmail)
                .query(Boolean.class)
                .single();
        return Boolean.TRUE.equals(exists);
    }

    public Optional<UserAccount> findByEmail(String normalizedEmail) {
        return jdbcClient.sql("""
                        SELECT id, email, password_hash, nickname, role, status, created_at, updated_at
                        FROM users
                        WHERE email = :email
                        """)
                .param("email", normalizedEmail)
                .query(UserRepository::mapUserRow)
                .optional();
    }

    public Optional<UserAccount> findById(UUID userId) {
        return findById(userId, false);
    }

    public Optional<UserAccount> lockById(UUID userId) {
        return findById(userId, true);
    }

    private Optional<UserAccount> findById(UUID userId, boolean lock) {
        return jdbcClient.sql("""
                        SELECT id, email, password_hash, nickname, role, status, created_at, updated_at
                        FROM users
                        WHERE id = :id
                        """ + (lock ? "FOR UPDATE" : ""))
                .param("id", userId)
                .query(UserRepository::mapUserRow)
                .optional();
    }

    public UserAccount insert(String normalizedEmail, String passwordHash, String nickname) {
        return jdbcClient.sql("""
                        INSERT INTO users (email, password_hash, nickname)
                        VALUES (:email, :passwordHash, :nickname)
                        RETURNING id, email, password_hash, nickname, role, status, created_at, updated_at
                        """)
                .param("email", normalizedEmail)
                .param("passwordHash", passwordHash)
                .param("nickname", nickname, Types.VARCHAR)
                .query(UserRepository::mapUserRow)
                .single();
    }

    public Optional<UserAccount> updateNickname(UUID userId, String nickname, Instant updatedAt) {
        return jdbcClient.sql("""
                        UPDATE users
                        SET nickname = :nickname,
                            updated_at = :updatedAt
                        WHERE id = :id
                        RETURNING id, email, password_hash, nickname, role, status, created_at, updated_at
                        """)
                .param("id", userId)
                .param("nickname", nickname, Types.VARCHAR)
                .param("updatedAt", toUtcOffsetDateTime(updatedAt))
                .query(UserRepository::mapUserRow)
                .optional();
    }

    public int updatePasswordHash(UUID userId, String passwordHash, Instant updatedAt) {
        return jdbcClient.sql("""
                        UPDATE users
                        SET password_hash = :passwordHash,
                            updated_at = :updatedAt
                        WHERE id = :id
                        """)
                .param("id", userId)
                .param("passwordHash", passwordHash)
                .param("updatedAt", toUtcOffsetDateTime(updatedAt))
                .update();
    }

    private static OffsetDateTime toUtcOffsetDateTime(Instant instant) {
        return instant.atOffset(ZoneOffset.UTC);
    }

    private static UserAccount mapUserRow(ResultSet rs, int rowNum) throws SQLException {
        return new UserAccount(
                rs.getObject("id", UUID.class),
                rs.getString("email"),
                rs.getString("password_hash"),
                rs.getString("nickname"),
                rs.getString("role"),
                rs.getString("status"),
                rs.getObject("created_at", OffsetDateTime.class).toInstant(),
                rs.getObject("updated_at", OffsetDateTime.class).toInstant());
    }
}
