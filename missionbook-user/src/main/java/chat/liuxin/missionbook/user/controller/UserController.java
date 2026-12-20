package chat.liuxin.missionbook.user.controller;

import chat.liuxin.missionbook.user.dto.ChangePasswordRequest;
import chat.liuxin.missionbook.user.dto.UpdateProfileRequest;
import chat.liuxin.missionbook.user.dto.UserProfileResponse;
import chat.liuxin.missionbook.user.security.AuthenticatedUser;
import chat.liuxin.missionbook.user.security.CurrentUser;
import chat.liuxin.missionbook.user.service.UserProfileService;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.http.CacheControl;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * 当前用户资料与密码管理控制器：{@code /api/v1/users}。
 */
@RestController
@RequestMapping("/api/v1/users")
@RequiredArgsConstructor
public class UserController {

    private final UserProfileService userProfileService;

    @GetMapping("/me")
    public ResponseEntity<UserProfileResponse> getProfile(@CurrentUser AuthenticatedUser currentUser) {
        return ResponseEntity.ok()
                .cacheControl(CacheControl.noStore())
                .body(userProfileService.getProfile(currentUser));
    }

    @PatchMapping("/me")
    public ResponseEntity<UserProfileResponse> updateProfile(
            @CurrentUser AuthenticatedUser currentUser,
            @Valid @RequestBody UpdateProfileRequest request) {
        return ResponseEntity.ok()
                .cacheControl(CacheControl.noStore())
                .body(userProfileService.updateProfile(currentUser, request));
    }

    @PutMapping("/me/password")
    public ResponseEntity<Void> changePassword(
            @CurrentUser AuthenticatedUser currentUser,
            @Valid @RequestBody ChangePasswordRequest request) {
        userProfileService.changePassword(currentUser, request);
        return ResponseEntity.noContent()
                .cacheControl(CacheControl.noStore())
                .build();
    }
}
