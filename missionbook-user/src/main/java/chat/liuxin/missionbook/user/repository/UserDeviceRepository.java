package chat.liuxin.missionbook.user.repository;

import chat.liuxin.missionbook.user.model.UserDevice;
import lombok.RequiredArgsConstructor;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Repository;

import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

/**
 * {@code user_devices} 表数据访问层。
 * 严格守住红线：新设备写入时 {@code sync_enabled} 默认 {@code FALSE}，重新登录更新设备元数据绝不改写 {@code sync_enabled}。
 */
@Repository
@RequiredArgsConstructor
public class UserDeviceRepository {

    private final JdbcClient jdbcClient;

    public UserDevice upsertOnLogin(
            UUID userId,
            String deviceId,
            String deviceName,
            String platform,
            Instant now) {
        OffsetDateTime utcNow = toUtcOffsetDateTime(now);
        return jdbcClient.sql("""
                        INSERT INTO user_devices (user_id, device_id, device_name, platform, last_active_at, created_at)
                        VALUES (:userId, :deviceId, :deviceName, :platform, :now, :now)
                        ON CONFLICT (user_id, device_id) DO UPDATE
                        SET device_name = EXCLUDED.device_name,
                            platform = EXCLUDED.platform,
                            last_active_at = EXCLUDED.last_active_at
                        RETURNING id, user_id, device_id, device_name, platform, sync_enabled, last_active_at, created_at
                        """)
                .param("userId", userId)
                .param("deviceId", deviceId)
                .param("deviceName", deviceName)
                .param("platform", platform)
                .param("now", utcNow)
                .query(UserDeviceRepository::mapDeviceRow)
                .single();
    }

    public List<UserDevice> findByUserId(UUID userId) {
        return jdbcClient.sql("""
                        SELECT id, user_id, device_id, device_name, platform, sync_enabled, last_active_at, created_at
                        FROM user_devices
                        WHERE user_id = :userId
                        ORDER BY last_active_at DESC, created_at DESC
                        """)
                .param("userId", userId)
                .query(UserDeviceRepository::mapDeviceRow)
                .list();
    }

    public Optional<UserDevice> findByUserIdAndDeviceId(UUID userId, String deviceId) {
        return jdbcClient.sql("""
                        SELECT id, user_id, device_id, device_name, platform, sync_enabled, last_active_at, created_at
                        FROM user_devices
                        WHERE user_id = :userId AND device_id = :deviceId
                        """)
                .param("userId", userId)
                .param("deviceId", deviceId)
                .query(UserDeviceRepository::mapDeviceRow)
                .optional();
    }

    public Optional<UserDevice> touchLastActiveAt(UUID userId, String deviceId, Instant now) {
        return jdbcClient.sql("""
                        UPDATE user_devices
                        SET last_active_at = :now
                        WHERE user_id = :userId AND device_id = :deviceId
                        RETURNING id, user_id, device_id, device_name, platform, sync_enabled, last_active_at, created_at
                        """)
                .param("userId", userId)
                .param("deviceId", deviceId)
                .param("now", toUtcOffsetDateTime(now))
                .query(UserDeviceRepository::mapDeviceRow)
                .optional();
    }

    public Optional<UserDevice> updateSyncEnabled(
            UUID userId,
            String deviceId,
            boolean syncEnabled,
            Instant now) {
        return jdbcClient.sql("""
                        UPDATE user_devices
                        SET sync_enabled = :syncEnabled,
                            last_active_at = :now
                        WHERE user_id = :userId AND device_id = :deviceId
                        RETURNING id, user_id, device_id, device_name, platform, sync_enabled, last_active_at, created_at
                        """)
                .param("userId", userId)
                .param("deviceId", deviceId)
                .param("syncEnabled", syncEnabled)
                .param("now", toUtcOffsetDateTime(now))
                .query(UserDeviceRepository::mapDeviceRow)
                .optional();
    }

    private static OffsetDateTime toUtcOffsetDateTime(Instant instant) {
        return instant.atOffset(ZoneOffset.UTC);
    }

    private static UserDevice mapDeviceRow(ResultSet rs, int rowNum) throws SQLException {
        return new UserDevice(
                rs.getObject("id", UUID.class),
                rs.getObject("user_id", UUID.class),
                rs.getString("device_id"),
                rs.getString("device_name"),
                rs.getString("platform"),
                rs.getBoolean("sync_enabled"),
                rs.getObject("last_active_at", OffsetDateTime.class).toInstant(),
                rs.getObject("created_at", OffsetDateTime.class).toInstant());
    }
}
