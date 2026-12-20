package chat.liuxin.missionbook.user.dto;

import jakarta.validation.constraints.Size;

/**
 * 更新当前用户资料（昵称）的请求体；传入 null 或空白字符串表示清空昵称。
 */
public record UpdateProfileRequest(
        @Size(max = 64, message = "昵称长度不能超过 64 个字符")
        String nickname
) {

    public UpdateProfileRequest {
        nickname = nickname == null ? null : nickname.trim();
    }
}
