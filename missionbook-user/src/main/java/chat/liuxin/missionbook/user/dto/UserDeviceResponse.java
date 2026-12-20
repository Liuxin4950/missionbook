package chat.liuxin.missionbook.user.dto;

import chat.liuxin.missionbook.user.model.UserDevice;

import java.time.Instant;
import java.util.UUID;

/**
 * 对外返回的设备信息与同步授权状态 DTO。
 */
public record UserDeviceResponse(
        UUID id,
        String deviceId,
        String deviceName,
        String platform,
        boolean syncEnabled,
        boolean currentDevice,
        boolean hasActiveSession,
        Instant lastActiveAt,
        Instant createdAt
) {

    public static UserDeviceResponse from(UserDevice device, boolean currentDevice, boolean hasActiveSession) {
        return new UserDeviceResponse(
                device.id(),
                device.deviceId(),
                device.deviceName(),
                device.platform(),
                device.syncEnabled(),
                currentDevice,
                hasActiveSession,
                device.lastActiveAt(),
                device.createdAt());
    }
}
