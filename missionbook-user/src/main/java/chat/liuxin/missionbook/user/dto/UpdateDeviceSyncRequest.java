package chat.liuxin.missionbook.user.dto;

import jakarta.validation.constraints.NotNull;

/**
 * 显式开关指定设备云端同步授权的请求体。
 */
public record UpdateDeviceSyncRequest(
        @NotNull(message = "syncEnabled 不能为空")
        Boolean syncEnabled
) {
}
