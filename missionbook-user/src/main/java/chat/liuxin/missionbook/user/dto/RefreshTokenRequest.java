package chat.liuxin.missionbook.user.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

/**
 * 使用 Refresh Token 轮换换取新双 Token 的请求体。
 */
public record RefreshTokenRequest(
        @NotBlank(message = "刷新令牌不能为空")
        @Size(max = 256, message = "刷新令牌格式无效")
        String refreshToken,

        @NotBlank(message = "设备标识不能为空")
        @Size(max = 64, message = "设备标识长度不能超过 64 个字符")
        String deviceId
) {

    public RefreshTokenRequest {
        refreshToken = refreshToken == null ? null : refreshToken.trim();
        deviceId = deviceId == null ? null : deviceId.trim();
    }
}
