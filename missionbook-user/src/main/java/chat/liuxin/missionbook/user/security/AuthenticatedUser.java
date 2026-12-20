package chat.liuxin.missionbook.user.security;

import java.util.UUID;

/**
 * 通过 Access Token 校验后的当前请求身份主体。
 */
public record AuthenticatedUser(
        UUID userId,
        String deviceId,
        String role,
        UUID sessionId
) {
}
