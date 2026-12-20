package chat.liuxin.missionbook.user.model;

import java.time.Instant;
import java.util.UUID;

/**
 * 对应数据库 {@code user_devices} 表的设备与同步授权记录。
 */
public record UserDevice(
        UUID id,
        UUID userId,
        String deviceId,
        String deviceName,
        String platform,
        boolean syncEnabled,
        Instant lastActiveAt,
        Instant createdAt
) {
}
