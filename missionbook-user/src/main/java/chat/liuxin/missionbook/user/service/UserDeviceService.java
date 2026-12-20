package chat.liuxin.missionbook.user.service;

import chat.liuxin.missionbook.common.error.ApiErrorCode;
import chat.liuxin.missionbook.common.error.ApiException;
import chat.liuxin.missionbook.user.dto.UpdateDeviceSyncRequest;
import chat.liuxin.missionbook.user.dto.UserDeviceResponse;
import chat.liuxin.missionbook.user.model.UserAccount;
import chat.liuxin.missionbook.user.model.UserDevice;
import chat.liuxin.missionbook.user.repository.RefreshTokenRepository;
import chat.liuxin.missionbook.user.repository.UserDeviceRepository;
import chat.liuxin.missionbook.user.repository.UserRepository;
import chat.liuxin.missionbook.user.security.AuthenticatedUser;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Clock;
import java.time.Instant;
import java.util.List;
import java.util.Set;

/**
 * 用户设备列表、云端同步显式授权与按设备吊销会话业务层。
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class UserDeviceService {

    private final UserRepository userRepository;
    private final UserDeviceRepository userDeviceRepository;
    private final RefreshTokenRepository refreshTokenRepository;
    private final Clock clock;

    public List<UserDeviceResponse> listMyDevices(AuthenticatedUser currentUser) {
        UserAccount user = UserDomainSupport.requireActiveUser(userRepository, currentUser.userId());
        Instant now = clock.instant();

        List<UserDevice> devices = userDeviceRepository.findByUserId(user.id());
        Set<String> activeDeviceIds = refreshTokenRepository.findActiveDeviceIdsByUser(user.id(), now);

        return devices.stream()
                .map(device -> UserDeviceResponse.from(
                        device,
                        device.deviceId().equals(currentUser.deviceId()),
                        activeDeviceIds.contains(device.deviceId())))
                .toList();
    }

    /**
     * 显式开启或关闭指定设备的云端同步授权（严格校验设备归属当前用户）。
     */
    @Transactional
    public UserDeviceResponse updateSyncAuthorization(
            AuthenticatedUser currentUser,
            String rawDeviceId,
            UpdateDeviceSyncRequest request) {
        UserDomainSupport.lockUser(userRepository, currentUser.userId());
        UserDomainSupport.requireActiveSession(refreshTokenRepository, currentUser, clock.instant());
        UserAccount user = UserDomainSupport.requireActiveUser(userRepository, currentUser.userId());
        String deviceId = UserDomainSupport.normalizeDeviceId(rawDeviceId);
        Instant now = clock.instant();

        UserDevice updated = userDeviceRepository.updateSyncEnabled(
                        user.id(), deviceId, Boolean.TRUE.equals(request.syncEnabled()), now)
                .orElseThrow(() -> new ApiException(ApiErrorCode.NOT_FOUND));

        Set<String> activeDeviceIds = refreshTokenRepository.findActiveDeviceIdsByUser(user.id(), now);
        log.info("更新设备云端同步授权; userId={}, deviceId={}, syncEnabled={}",
                user.id(), deviceId, updated.syncEnabled());

        return UserDeviceResponse.from(
                updated,
                updated.deviceId().equals(currentUser.deviceId()),
                activeDeviceIds.contains(updated.deviceId()));
    }

    /**
     * 供同步模块调用的强校验守卫：确认用户仍处于 ACTIVE 状态、当前设备已登记并显式开启
     * {@code sync_enabled=true}。请求会话仍然活跃由 {@code @CurrentUser} 统一校验。
     * 通过后返回规范的账号标识（用户 UUID 字符串）。
     */
    public String requireSyncAuthorizedAccountId(AuthenticatedUser currentUser) {
        UserAccount user = UserDomainSupport.requireActiveUser(
                userRepository, currentUser.userId(), ApiErrorCode.ACCOUNT_DISABLED);
        UserDevice device = userDeviceRepository
                .findByUserIdAndDeviceId(user.id(), currentUser.deviceId())
                .orElseThrow(() -> new ApiException(ApiErrorCode.SYNC_NOT_AUTHORIZED));
        if (!device.syncEnabled()) {
            throw new ApiException(ApiErrorCode.SYNC_NOT_AUTHORIZED);
        }
        return user.id().toString();
    }

    /**
     * 吊销指定设备上的所有活跃刷新令牌（支持远程踢出丢失或不再使用的设备）。
     */
    @Transactional
    public void revokeDeviceSessions(AuthenticatedUser currentUser, String rawDeviceId) {
        UserDomainSupport.lockUser(userRepository, currentUser.userId());
        UserDomainSupport.requireActiveSession(refreshTokenRepository, currentUser, clock.instant());
        UserAccount user = UserDomainSupport.requireActiveUser(userRepository, currentUser.userId());
        String deviceId = UserDomainSupport.normalizeDeviceId(rawDeviceId);

        userDeviceRepository.findByUserIdAndDeviceId(user.id(), deviceId)
                .orElseThrow(() -> new ApiException(ApiErrorCode.NOT_FOUND));

        int revoked = refreshTokenRepository.revokeActiveByUserAndDevice(user.id(), deviceId, clock.instant());
        log.info("按设备吊销会话完成; userId={}, targetDeviceId={}, revokedTokens={}",
                user.id(), deviceId, revoked);
    }
}
