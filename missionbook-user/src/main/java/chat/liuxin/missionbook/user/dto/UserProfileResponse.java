package chat.liuxin.missionbook.user.dto;

import chat.liuxin.missionbook.user.model.UserAccount;

import java.time.Instant;
import java.util.UUID;

/**
 * 对外返回的用户资料 DTO（注册成功、后续 {@code GET /api/v1/users/me} 均可复用）。
 *
 * <p>知识点：专门建响应 DTO 的核心目的，是显式控制对外暴露的字段，从源头杜绝把 {@code passwordHash} 泄露到 JSON 里。
 */
public record UserProfileResponse(
        UUID id,
        String email,
        String nickname,
        String role,
        String status,
        Instant createdAt
) {

    public static UserProfileResponse from(UserAccount user) {
        return new UserProfileResponse(
                user.id(),
                user.email(),
                user.nickname(),
                user.role(),
                user.status(),
                user.createdAt()
        );
    }
}
