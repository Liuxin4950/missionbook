package chat.liuxin.missionbook.user.service;

import chat.liuxin.missionbook.common.error.ApiErrorCode;
import chat.liuxin.missionbook.common.error.ApiException;
import chat.liuxin.missionbook.user.model.UserAccount;
import chat.liuxin.missionbook.user.repository.UserRepository;

import java.nio.charset.StandardCharsets;
import java.util.Locale;
import java.util.UUID;

/**
 * 用户领域共享校验与归一化辅助（单一来源，避免在多个 Service 中重复）。
 */
final class UserDomainSupport {

    /** BCrypt 算法最多接受 72 字节 UTF-8 密码，超长直接拦截防止底层抛 IllegalArgumentException。 */
    static final int MAX_BCRYPT_PASSWORD_BYTES = 72;

    private UserDomainSupport() {
    }

    static String normalizeEmail(String rawEmail) {
        return rawEmail.trim().toLowerCase(Locale.ROOT);
    }

    static String normalizeNickname(String rawNickname) {
        if (rawNickname == null) {
            return null;
        }
        String trimmed = rawNickname.trim();
        return trimmed.isEmpty() ? null : trimmed;
    }

    static String normalizeDeviceId(String rawDeviceId) {
        if (rawDeviceId == null) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
        String trimmed = rawDeviceId.trim();
        if (trimmed.isEmpty() || trimmed.length() > 64) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
        return trimmed;
    }

    static boolean isWithinBcryptByteLimit(String rawPassword) {
        return rawPassword != null
                && rawPassword.getBytes(StandardCharsets.UTF_8).length <= MAX_BCRYPT_PASSWORD_BYTES;
    }

    /**
     * 加载当前用户并确保账号存在且处于 ACTIVE 状态：不存在返 401，已禁用/已注销返 403。
     */
    static UserAccount requireActiveUser(UserRepository userRepository, UUID userId) {
        UserAccount user = userRepository.findById(userId)
                .orElseThrow(() -> new ApiException(ApiErrorCode.UNAUTHENTICATED));
        if (!user.isActive()) {
            throw new ApiException(ApiErrorCode.FORBIDDEN);
        }
        return user;
    }
}
