package chat.liuxin.missionbook.user.service;

import chat.liuxin.missionbook.common.error.ApiErrorCode;
import chat.liuxin.missionbook.common.error.ApiException;
import chat.liuxin.missionbook.user.config.AuthSettings;
import chat.liuxin.missionbook.user.dto.AuthTokenResponse;
import chat.liuxin.missionbook.user.dto.LoginRequest;
import chat.liuxin.missionbook.user.dto.RefreshTokenRequest;
import chat.liuxin.missionbook.user.dto.RegisterRequest;
import chat.liuxin.missionbook.user.dto.UserDeviceResponse;
import chat.liuxin.missionbook.user.dto.UserProfileResponse;
import chat.liuxin.missionbook.user.model.RefreshTokenRecord;
import chat.liuxin.missionbook.user.model.UserAccount;
import chat.liuxin.missionbook.user.model.UserDevice;
import chat.liuxin.missionbook.user.repository.RefreshTokenRepository;
import chat.liuxin.missionbook.user.repository.UserDeviceRepository;
import chat.liuxin.missionbook.user.repository.UserRepository;
import chat.liuxin.missionbook.user.security.AccessTokenService;
import chat.liuxin.missionbook.user.security.AuthenticatedUser;
import chat.liuxin.missionbook.user.security.RefreshTokenGenerator;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Clock;
import java.time.Instant;
import java.util.Optional;
import java.util.UUID;

/**
 * 认证与会话生命周期业务层：注册、登录、令牌轮换刷新（含重放检测）、单端登出、全端登出。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class AuthService {

    /** 账号不存在时用于做等耗时 BCrypt 校验的占位哈希，减轻邮箱枚举计时侧信道。 */
    private static final String TIMING_SAFE_DUMMY_HASH =
            "$2a$10$7EqJtq98hPqEX7fNZaFWoOHi6M1zP2xH9h7f8L4y2b0xZ5W6k8C9u";

    private final UserRepository userRepository;
    private final UserDeviceRepository userDeviceRepository;
    private final RefreshTokenRepository refreshTokenRepository;
    private final PasswordEncoder passwordEncoder;
    private final AccessTokenService accessTokenService;
    private final RefreshTokenGenerator refreshTokenGenerator;
    private final AuthSettings authSettings;
    private final Clock clock;

    /**
     * 邮箱注册新账号。
     */
    @Transactional
    public UserProfileResponse register(RegisterRequest request) {
        String normalizedEmail = UserDomainSupport.normalizeEmail(request.email());
        String normalizedNickname = UserDomainSupport.normalizeNickname(request.nickname());

        if (!UserDomainSupport.isWithinBcryptByteLimit(request.password())) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }

        if (userRepository.existsByEmail(normalizedEmail)) {
            throw new ApiException(ApiErrorCode.CONFLICT);
        }

        String passwordHash = passwordEncoder.encode(request.password());

        UserAccount created;
        try {
            created = userRepository.insert(normalizedEmail, passwordHash, normalizedNickname);
        } catch (DuplicateKeyException exception) {
            throw new ApiException(ApiErrorCode.CONFLICT);
        }

        log.info("用户注册成功; userId={}", created.id());
        return UserProfileResponse.from(created);
    }

    /**
     * 邮箱密码登录：校验凭证、登记或更新设备（不改写 sync_enabled）、替换该设备旧刷新令牌并签发新双 Token。
     */
    @Transactional
    public AuthTokenResponse login(LoginRequest request) {
        String normalizedEmail = UserDomainSupport.normalizeEmail(request.email());
        if (!UserDomainSupport.isWithinBcryptByteLimit(request.password())) {
            throw new ApiException(ApiErrorCode.UNAUTHENTICATED);
        }

        Optional<UserAccount> maybeUser = userRepository.findByEmail(normalizedEmail);
        if (maybeUser.isEmpty()) {
            passwordEncoder.matches(request.password(), TIMING_SAFE_DUMMY_HASH);
            throw new ApiException(ApiErrorCode.UNAUTHENTICATED);
        }

        UserAccount user = maybeUser.get();
        if (!passwordEncoder.matches(request.password(), user.passwordHash())) {
            throw new ApiException(ApiErrorCode.UNAUTHENTICATED);
        }
        UserAccount lockedUser = UserDomainSupport.lockUser(userRepository, user.id());
        if (!user.passwordHash().equals(lockedUser.passwordHash())) {
            throw new ApiException(ApiErrorCode.UNAUTHENTICATED);
        }
        if (!lockedUser.isActive()) {
            throw new ApiException(ApiErrorCode.FORBIDDEN);
        }

        Instant now = clock.instant();
        UserDevice device = userDeviceRepository.upsertOnLogin(
                user.id(),
                request.deviceId(),
                request.deviceName(),
                request.platform(),
                now);

        // 同一设备重新登录时作废该设备之前的活跃刷新令牌，避免同设备堆积多个有效会话。
        refreshTokenRepository.revokeActiveByUserAndDevice(user.id(), device.deviceId(), now);

        AuthTokenResponse response = issueTokenPair(lockedUser, device, now, UUID.randomUUID());
        log.info("用户登录成功; userId={}, deviceId={}, platform={}", user.id(), device.deviceId(), device.platform());
        return response;
    }

    /**
     * 刷新令牌轮换：每次刷新作废旧 Refresh Token 并签发全新双 Token。
     *
     * <p>注意：{@code noRollbackFor = ApiException.class} 确保重放检测/过期/禁用触发的防御性吊销会被真实提交，
     * 而不会随着抛出 {@link ApiException} 被事务回滚。
     */
    @Transactional(noRollbackFor = ApiException.class)
    public AuthTokenResponse refresh(RefreshTokenRequest request) {
        String tokenHash = refreshTokenGenerator.sha256Hex(request.refreshToken());
        RefreshTokenRecord candidate = refreshTokenRepository.findByTokenHash(tokenHash)
                .filter(token -> token.deviceId().equals(request.deviceId()))
                .orElseThrow(() -> new ApiException(ApiErrorCode.UNAUTHENTICATED));
        // 先锁账号，再读取最新令牌状态，避免刷新与登出、改密或设备吊销交错。
        UserAccount user = UserDomainSupport.lockUser(userRepository, candidate.userId());
        Instant now = clock.instant();
        RefreshTokenRecord tokenRecord = refreshTokenRepository.findByTokenHash(tokenHash)
                .orElseThrow(() -> new ApiException(ApiErrorCode.UNAUTHENTICATED));

        // 重放只能吊销原会话，不能踢出此后重新登录建立的独立会话。
        if (tokenRecord.isRevoked()) {
            refreshTokenRepository.revokeActiveSession(tokenRecord.sessionId(), now);
            log.warn("检测到已吊销刷新令牌被重放，已吊销原会话; userId={}, deviceId={}",
                    tokenRecord.userId(), tokenRecord.deviceId());
            throw new ApiException(ApiErrorCode.UNAUTHENTICATED);
        }

        if (tokenRecord.isExpiredAt(now)) {
            refreshTokenRepository.revokeById(tokenRecord.id(), now);
            throw new ApiException(ApiErrorCode.UNAUTHENTICATED);
        }

        if (!user.isActive()) {
            refreshTokenRepository.revokeActiveByUser(user.id(), now);
            throw new ApiException(ApiErrorCode.FORBIDDEN);
        }

        UserDevice device = userDeviceRepository.touchLastActiveAt(user.id(), tokenRecord.deviceId(), now)
                .orElseThrow(() -> new ApiException(ApiErrorCode.UNAUTHENTICATED));

        refreshTokenRepository.revokeById(tokenRecord.id(), now);
        return issueTokenPair(user, device, now, tokenRecord.sessionId());
    }

    /**
     * 单端登出：只吊销当前登录会话。
     */
    @Transactional
    public void logoutCurrentDevice(AuthenticatedUser currentUser) {
        UserDomainSupport.lockUser(userRepository, currentUser.userId());
        int revoked = refreshTokenRepository.revokeActiveSession(currentUser.sessionId(), clock.instant());
        log.info("单端登出完成; userId={}, deviceId={}, revokedTokens={}",
                currentUser.userId(), currentUser.deviceId(), revoked);
    }

    /**
     * 全端登出：吊销当前用户在所有设备上的活跃刷新令牌。
     */
    @Transactional
    public void logoutAllDevices(AuthenticatedUser currentUser) {
        UserDomainSupport.lockUser(userRepository, currentUser.userId());
        Instant now = clock.instant();
        UserDomainSupport.requireActiveSession(refreshTokenRepository, currentUser, now);
        int revoked = refreshTokenRepository.revokeActiveByUser(currentUser.userId(), now);
        log.info("全端登出完成; userId={}, revokedTokens={}", currentUser.userId(), revoked);
    }

    private AuthTokenResponse issueTokenPair(UserAccount user, UserDevice device, Instant now, UUID sessionId) {
        String rawRefreshToken = refreshTokenGenerator.generateRawToken();
        String refreshTokenHash = refreshTokenGenerator.sha256Hex(rawRefreshToken);
        Instant refreshExpiresAt = now.plus(authSettings.refreshTokenTtl());

        refreshTokenRepository.insert(user.id(), device.deviceId(), sessionId, refreshTokenHash, refreshExpiresAt, now);

        AccessTokenService.IssuedAccessToken accessToken = accessTokenService.issue(
                user.id(), device.deviceId(), user.role(), sessionId);

        return new AuthTokenResponse(
                AuthTokenResponse.TOKEN_TYPE_BEARER,
                accessToken.token(),
                accessToken.expiresInSeconds(),
                rawRefreshToken,
                authSettings.refreshTokenTtl().toSeconds(),
                UserProfileResponse.from(user),
                UserDeviceResponse.from(device, true, true));
    }
}
