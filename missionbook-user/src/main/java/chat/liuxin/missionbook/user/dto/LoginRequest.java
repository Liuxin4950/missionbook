package chat.liuxin.missionbook.user.dto;

import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.util.Locale;

/**
 * 邮箱密码登录请求体（同时携带客户端设备标识，用于登记设备并绑定会话）。
 */
public record LoginRequest(
        @NotBlank(message = "邮箱不能为空")
        @Email(message = "邮箱格式不正确")
        @Size(max = 255, message = "邮箱长度不能超过 255 个字符")
        String email,

        @NotBlank(message = "密码不能为空")
        String password,

        @NotBlank(message = "设备标识不能为空")
        @Size(max = 64, message = "设备标识长度不能超过 64 个字符")
        String deviceId,

        @NotBlank(message = "设备名称不能为空")
        @Size(max = 100, message = "设备名称长度不能超过 100 个字符")
        String deviceName,

        @NotBlank(message = "客户端平台不能为空")
        @Pattern(regexp = "^(android|ios|windows|macos|linux|web)$", message = "不支持的客户端平台")
        String platform
) {

    public LoginRequest {
        email = email == null ? null : email.trim();
        deviceId = deviceId == null ? null : deviceId.trim();
        deviceName = deviceName == null ? null : deviceName.trim();
        platform = platform == null ? null : platform.trim().toLowerCase(Locale.ROOT);
    }
}
