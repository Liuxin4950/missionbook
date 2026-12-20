package chat.liuxin.missionbook.user.controller;

import chat.liuxin.missionbook.user.dto.AuthTokenResponse;
import chat.liuxin.missionbook.user.dto.LoginRequest;
import chat.liuxin.missionbook.user.dto.RefreshTokenRequest;
import chat.liuxin.missionbook.user.dto.RegisterRequest;
import chat.liuxin.missionbook.user.dto.UserProfileResponse;
import chat.liuxin.missionbook.user.security.AuthenticatedUser;
import chat.liuxin.missionbook.user.security.CurrentUser;
import chat.liuxin.missionbook.user.service.AuthService;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * 认证与会话接口控制器：{@code /api/v1/auth}。
 */
@RestController
@RequestMapping("/api/v1/auth")
@RequiredArgsConstructor
public class AuthController {

    private final AuthService authService;

    @PostMapping("/register")
    public ResponseEntity<UserProfileResponse> register(@Valid @RequestBody RegisterRequest request) {
        UserProfileResponse created = authService.register(request);
        return ResponseEntity.status(HttpStatus.CREATED)
                .cacheControl(CacheControl.noStore())
                .body(created);
    }

    @PostMapping("/login")
    public ResponseEntity<AuthTokenResponse> login(@Valid @RequestBody LoginRequest request) {
        AuthTokenResponse tokens = authService.login(request);
        return ResponseEntity.ok()
                .cacheControl(CacheControl.noStore())
                .body(tokens);
    }

    @PostMapping("/refresh")
    public ResponseEntity<AuthTokenResponse> refresh(@Valid @RequestBody RefreshTokenRequest request) {
        AuthTokenResponse tokens = authService.refresh(request);
        return ResponseEntity.ok()
                .cacheControl(CacheControl.noStore())
                .body(tokens);
    }

    @PostMapping("/logout")
    public ResponseEntity<Void> logout(@CurrentUser AuthenticatedUser currentUser) {
        authService.logoutCurrentDevice(currentUser);
        return ResponseEntity.noContent()
                .cacheControl(CacheControl.noStore())
                .build();
    }

    @PostMapping("/logout-all")
    public ResponseEntity<Void> logoutAll(@CurrentUser AuthenticatedUser currentUser) {
        authService.logoutAllDevices(currentUser);
        return ResponseEntity.noContent()
                .cacheControl(CacheControl.noStore())
                .build();
    }
}
