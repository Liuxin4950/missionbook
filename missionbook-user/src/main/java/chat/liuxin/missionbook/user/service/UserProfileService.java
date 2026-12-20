package chat.liuxin.missionbook.user.service;

import chat.liuxin.missionbook.common.error.ApiErrorCode;
import chat.liuxin.missionbook.common.error.ApiException;
import chat.liuxin.missionbook.user.dto.ChangePasswordRequest;
import chat.liuxin.missionbook.user.dto.UpdateProfileRequest;
import chat.liuxin.missionbook.user.dto.UserProfileResponse;
import chat.liuxin.missionbook.user.model.UserAccount;
import chat.liuxin.missionbook.user.repository.RefreshTokenRepository;
import chat.liuxin.missionbook.user.repository.UserRepository;
import chat.liuxin.missionbook.user.security.AuthenticatedUser;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Clock;
import java.time.Instant;

/**
 * 当前用户个人资料与密码管理业务层。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class UserProfileService {

    private final UserRepository userRepository;
    private final RefreshTokenRepository refreshTokenRepository;
    private final PasswordEncoder passwordEncoder;
    private final Clock clock;

    public UserProfileResponse getProfile(AuthenticatedUser currentUser) {
        UserAccount user = UserDomainSupport.requireActiveUser(userRepository, currentUser.userId());
        return UserProfileResponse.from(user);
    }

    @Transactional
    public UserProfileResponse updateProfile(AuthenticatedUser currentUser, UpdateProfileRequest request) {
        UserAccount user = UserDomainSupport.requireActiveUser(userRepository, currentUser.userId());
        String normalizedNickname = UserDomainSupport.normalizeNickname(request.nickname());

        UserAccount updated = userRepository.updateNickname(user.id(), normalizedNickname, clock.instant())
                .orElseThrow(() -> new ApiException(ApiErrorCode.UNAUTHENTICATED));
        return UserProfileResponse.from(updated);
    }

    /**
     * 修改密码：校验当前密码后更新哈希，并自动吊销除当前设备外其他所有设备的活跃会话。
     */
    @Transactional
    public void changePassword(AuthenticatedUser currentUser, ChangePasswordRequest request) {
        UserDomainSupport.lockUser(userRepository, currentUser.userId());
        UserDomainSupport.requireActiveSession(refreshTokenRepository, currentUser, clock.instant());
        UserAccount user = UserDomainSupport.requireActiveUser(
                userRepository, currentUser.userId(), ApiErrorCode.ACCOUNT_DISABLED);

        if (!UserDomainSupport.isWithinBcryptByteLimit(request.currentPassword())
                || !passwordEncoder.matches(request.currentPassword(), user.passwordHash())) {
            throw new ApiException(ApiErrorCode.INVALID_CURRENT_PASSWORD);
        }
        if (!UserDomainSupport.isWithinBcryptByteLimit(request.newPassword())) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }

        Instant now = clock.instant();
        String newHash = passwordEncoder.encode(request.newPassword());
        userRepository.updatePasswordHash(user.id(), newHash, now);

        int revokedOthers = refreshTokenRepository.revokeActiveByUserExceptDevice(
                user.id(), currentUser.deviceId(), now);
        log.info("用户修改密码成功; userId={}, revokedOtherDeviceTokens={}", user.id(), revokedOthers);
    }
}
