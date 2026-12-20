package chat.liuxin.missionbook.user.controller;

import chat.liuxin.missionbook.user.dto.UpdateDeviceSyncRequest;
import chat.liuxin.missionbook.user.dto.UserDeviceResponse;
import chat.liuxin.missionbook.user.security.AuthenticatedUser;
import chat.liuxin.missionbook.user.security.CurrentUser;
import chat.liuxin.missionbook.user.service.UserDeviceService;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.http.CacheControl;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

/**
 * 当前用户设备与云端同步授权管理控制器：{@code /api/v1/users/me/devices}。
 */
@RestController
@RequestMapping("/api/v1/users/me/devices")
@RequiredArgsConstructor
public class UserDeviceController {

    private final UserDeviceService userDeviceService;

    @GetMapping
    public ResponseEntity<List<UserDeviceResponse>> listDevices(@CurrentUser AuthenticatedUser currentUser) {
        return ResponseEntity.ok()
                .cacheControl(CacheControl.noStore())
                .body(userDeviceService.listMyDevices(currentUser));
    }

    @PatchMapping("/{deviceId}/sync")
    public ResponseEntity<UserDeviceResponse> updateSyncAuthorization(
            @CurrentUser AuthenticatedUser currentUser,
            @PathVariable String deviceId,
            @Valid @RequestBody UpdateDeviceSyncRequest request) {
        return ResponseEntity.ok()
                .cacheControl(CacheControl.noStore())
                .body(userDeviceService.updateSyncAuthorization(currentUser, deviceId, request));
    }

    @PostMapping("/{deviceId}/revoke")
    public ResponseEntity<Void> revokeDevice(
            @CurrentUser AuthenticatedUser currentUser,
            @PathVariable String deviceId) {
        userDeviceService.revokeDeviceSessions(currentUser, deviceId);
        return ResponseEntity.noContent()
                .cacheControl(CacheControl.noStore())
                .build();
    }
}
