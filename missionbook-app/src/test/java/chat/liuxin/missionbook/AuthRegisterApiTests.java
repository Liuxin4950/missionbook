package chat.liuxin.missionbook;

import chat.liuxin.missionbook.exception.ApiExceptionHandler;
import chat.liuxin.missionbook.user.config.AuthSettings;
import chat.liuxin.missionbook.user.config.UserSecurityConfig;
import chat.liuxin.missionbook.user.controller.AuthController;
import chat.liuxin.missionbook.user.model.UserAccount;
import chat.liuxin.missionbook.user.repository.RefreshTokenRepository;
import chat.liuxin.missionbook.user.repository.UserDeviceRepository;
import chat.liuxin.missionbook.user.repository.UserRepository;
import chat.liuxin.missionbook.user.security.AccessTokenService;
import chat.liuxin.missionbook.user.security.CurrentUserArgumentResolver;
import chat.liuxin.missionbook.user.security.RefreshTokenGenerator;
import chat.liuxin.missionbook.user.service.AuthService;
import chat.liuxin.missionbook.web.RequestTraceIdFilter;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.http.MediaType;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;
import tools.jackson.databind.json.JsonMapper;

import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.UUID;

import static org.hamcrest.Matchers.matchesPattern;
import static org.junit.jupiter.api.Assertions.assertNotEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.header;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * 认证接口切片测试（无需数据库，快速验证参数校验、并发冲突、BCrypt 加密与错误契约）。
 */
class AuthRegisterApiTests {

    private static final byte[] TEST_SECRET =
            "slice-test-hmac-sha256-secret-key-at-least-32-bytes".getBytes(StandardCharsets.UTF_8);

    private UserRepository userRepository;
    private PasswordEncoder passwordEncoder;
    private MockMvc mockMvc;

    @BeforeEach
    void setUp() {
        userRepository = mock(UserRepository.class);
        UserDeviceRepository userDeviceRepository = mock(UserDeviceRepository.class);
        RefreshTokenRepository refreshTokenRepository = mock(RefreshTokenRepository.class);
        passwordEncoder = new UserSecurityConfig().passwordEncoder();
        Clock clock = Clock.fixed(Instant.parse("2026-12-20T08:00:00Z"), ZoneOffset.UTC);
        AuthSettings settings = new AuthSettings(TEST_SECRET, Duration.ofMinutes(15), Duration.ofDays(30), "missionbook");
        AccessTokenService accessTokenService = new AccessTokenService(settings, clock, JsonMapper.builder().build());
        RefreshTokenGenerator refreshTokenGenerator = new RefreshTokenGenerator();

        AuthService authService = new AuthService(
                userRepository,
                userDeviceRepository,
                refreshTokenRepository,
                passwordEncoder,
                accessTokenService,
                refreshTokenGenerator,
                settings,
                clock);
        AuthController authController = new AuthController(authService);

        mockMvc = MockMvcBuilders.standaloneSetup(authController)
                .addFilters(new RequestTraceIdFilter())
                .setCustomArgumentResolvers(new CurrentUserArgumentResolver(accessTokenService, refreshTokenRepository, clock))
                .setControllerAdvice(new ApiExceptionHandler())
                .build();
    }

    @Test
    void registersUserWithNormalizedEmailAndHashedPassword() throws Exception {
        UUID userId = UUID.randomUUID();
        Instant now = Instant.parse("2026-12-20T08:00:00Z");

        when(userRepository.existsByEmail("alice@example.com")).thenReturn(false);
        when(userRepository.insert(eq("alice@example.com"), anyString(), eq("Alice")))
                .thenReturn(new UserAccount(userId, "alice@example.com", "$2a$10$hash",
                        "Alice", "USER", "ACTIVE", now, now));

        mockMvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "email": "  Alice@Example.COM ",
                                  "password": "Password123",
                                  "nickname": "  Alice  "
                                }
                                """))
                .andExpect(status().isCreated())
                .andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(header().string("X-Trace-Id", matchesPattern("[0-9a-f-]{36}")))
                .andExpect(jsonPath("$.id").value(userId.toString()))
                .andExpect(jsonPath("$.email").value("alice@example.com"))
                .andExpect(jsonPath("$.nickname").value("Alice"))
                .andExpect(jsonPath("$.role").value("USER"))
                .andExpect(jsonPath("$.status").value("ACTIVE"))
                .andExpect(jsonPath("$.passwordHash").doesNotExist());

        ArgumentCaptor<String> hashCaptor = ArgumentCaptor.forClass(String.class);
        verify(userRepository).insert(eq("alice@example.com"), hashCaptor.capture(), eq("Alice"));
        String storedHash = hashCaptor.getValue();
        assertNotEquals("Password123", storedHash);
        assertTrue(passwordEncoder.matches("Password123", storedHash));
    }

    @Test
    void storesNullNicknameWhenBlank() throws Exception {
        UUID userId = UUID.randomUUID();
        Instant now = Instant.parse("2026-12-20T08:00:00Z");

        when(userRepository.existsByEmail("bob@example.com")).thenReturn(false);
        when(userRepository.insert(eq("bob@example.com"), anyString(), any()))
                .thenReturn(new UserAccount(userId, "bob@example.com", "$2a$10$hash",
                        null, "USER", "ACTIVE", now, now));

        mockMvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "email": "bob@example.com",
                                  "password": "Password123",
                                  "nickname": "   "
                                }
                                """))
                .andExpect(status().isCreated());

        ArgumentCaptor<String> nicknameCaptor = ArgumentCaptor.forClass(String.class);
        verify(userRepository).insert(eq("bob@example.com"), anyString(), nicknameCaptor.capture());
        assertNull(nicknameCaptor.getValue());
    }

    @Test
    void returnsValidationFailedForInvalidInput() throws Exception {
        mockMvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "email": "not-an-email",
                                  "password": "123"
                                }
                                """))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.code").value("VALIDATION_FAILED"))
                .andExpect(jsonPath("$.fieldErrors.email").value("邮箱格式不正确"))
                .andExpect(jsonPath("$.fieldErrors.password").value("密码长度需在 8 到 72 个字符之间"));

        verify(userRepository, never()).existsByEmail(anyString());
    }

    @Test
    void returnsConflictWhenEmailAlreadyExists() throws Exception {
        when(userRepository.existsByEmail("alice@example.com")).thenReturn(true);

        mockMvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "email": "alice@example.com",
                                  "password": "Password123"
                                }
                                """))
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value("CONFLICT"))
                .andExpect(jsonPath("$.traceId").isNotEmpty());

        verify(userRepository, never()).insert(anyString(), anyString(), any());
    }

    @Test
    void returnsConflictWhenConcurrentInsertHitsUniqueConstraint() throws Exception {
        when(userRepository.existsByEmail("alice@example.com")).thenReturn(false);
        when(userRepository.insert(eq("alice@example.com"), anyString(), any()))
                .thenThrow(new DuplicateKeyException("uk_users_email"));

        mockMvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "email": "alice@example.com",
                                  "password": "Password123"
                                }
                                """))
                .andExpect(status().isConflict())
                .andExpect(jsonPath("$.code").value("CONFLICT"));
    }

    @Test
    void rejectsPasswordExceedingBcryptByteLimit() throws Exception {
        String longUtf8Password = "密".repeat(25);

        mockMvc.perform(post("/api/v1/auth/register")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "email": "alice@example.com",
                                  "password": "%s"
                                }
                                """.formatted(longUtf8Password)))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.code").value("BAD_REQUEST"));

        verify(userRepository, never()).insert(anyString(), anyString(), any());
    }

    @Test
    void validatesLoginPlatformAndDeviceFields() throws Exception {
        mockMvc.perform(post("/api/v1/auth/login")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("""
                                {
                                  "email": "alice@example.com",
                                  "password": "Password123",
                                  "deviceId": " ",
                                  "deviceName": "My Phone",
                                  "platform": "symbian"
                                }
                                """))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.code").value("VALIDATION_FAILED"))
                .andExpect(jsonPath("$.fieldErrors.deviceId").value("设备标识不能为空"))
                .andExpect(jsonPath("$.fieldErrors.platform").value("不支持的客户端平台"));
    }

    @Test
    void rejectsLogoutWithoutBearerHeader() throws Exception {
        mockMvc.perform(post("/api/v1/auth/logout"))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.code").value("UNAUTHENTICATED"));
    }
}
