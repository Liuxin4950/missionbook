package chat.liuxin.missionbook;

import chat.liuxin.missionbook.common.error.ApiErrorCode;
import chat.liuxin.missionbook.common.error.ApiException;
import chat.liuxin.missionbook.user.config.AuthSettings;
import chat.liuxin.missionbook.user.security.AccessTokenService;
import chat.liuxin.missionbook.user.security.AuthenticatedUser;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.json.JsonMapper;

import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.Base64;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

/**
 * HS256 Access Token 签发、验签、过期与防篡改单元测试。
 */
class AccessTokenServiceTests {

    private static final byte[] SECRET =
            "unit-test-hmac-sha256-secret-key-at-least-32-bytes".getBytes(StandardCharsets.UTF_8);
    private static final byte[] OTHER_SECRET =
            "other-hmac-sha256-secret-key-at-least-32-bytes-long".getBytes(StandardCharsets.UTF_8);

    @Test
    void issuesAndVerifiesValidToken() {
        Instant now = Instant.parse("2026-12-20T09:00:00Z");
        Clock clock = Clock.fixed(now, ZoneOffset.UTC);
        AuthSettings settings = new AuthSettings(SECRET, Duration.ofMinutes(15), Duration.ofDays(30), "missionbook");
        AccessTokenService service = new AccessTokenService(settings, clock, JsonMapper.builder().build());

        UUID userId = UUID.randomUUID();
        UUID sessionId = UUID.randomUUID();
        var issued = service.issue(userId, "dev-001", "USER", sessionId);
        assertEquals(900L, issued.expiresInSeconds());
        assertEquals(now.plusSeconds(900L), issued.expiresAt());

        AuthenticatedUser verified = service.verify(issued.token());
        assertEquals(userId, verified.userId());
        assertEquals("dev-001", verified.deviceId());
        assertEquals("USER", verified.role());
        assertEquals(sessionId, verified.sessionId());
    }

    @Test
    void rejectsExpiredToken() {
        Instant issuedAt = Instant.parse("2026-12-20T09:00:00Z");
        AuthSettings settings = new AuthSettings(SECRET, Duration.ofMinutes(15), Duration.ofDays(30), "missionbook");
        AccessTokenService issuer = new AccessTokenService(
                settings, Clock.fixed(issuedAt, ZoneOffset.UTC), JsonMapper.builder().build());
        String token = issuer.issue(UUID.randomUUID(), "dev-001", "USER", UUID.randomUUID()).token();

        AccessTokenService verifierAfterExpiry = new AccessTokenService(
                settings, Clock.fixed(issuedAt.plus(Duration.ofMinutes(15)), ZoneOffset.UTC), JsonMapper.builder().build());
        ApiException exception = assertThrows(ApiException.class, () -> verifierAfterExpiry.verify(token));
        assertEquals(ApiErrorCode.UNAUTHENTICATED, exception.errorCode());
    }

    @Test
    void rejectsTamperedPayloadOrWrongSignatureOrAlgNone() {
        Instant now = Instant.parse("2026-12-20T09:00:00Z");
        Clock clock = Clock.fixed(now, ZoneOffset.UTC);
        AuthSettings settings = new AuthSettings(SECRET, Duration.ofMinutes(15), Duration.ofDays(30), "missionbook");
        AccessTokenService service = new AccessTokenService(settings, clock, JsonMapper.builder().build());

        String token = service.issue(UUID.randomUUID(), "dev-001", "USER", UUID.randomUUID()).token();
        String[] parts = token.split("\\.");

        // 1. 篡改 payload
        String forgedPayload = Base64.getUrlEncoder().withoutPadding().encodeToString(
                ("{\"iss\":\"missionbook\",\"sub\":\"" + UUID.randomUUID() + "\",\"did\":\"dev-001\",\"role\":\"ADMIN\","
                        + "\"iat\":" + now.getEpochSecond() + ",\"exp\":" + now.plusSeconds(900).getEpochSecond() + "}")
                        .getBytes(StandardCharsets.UTF_8));
        assertUnauthenticated(() -> service.verify(parts[0] + "." + forgedPayload + "." + parts[2]));

        // 2. alg=none 攻击
        String algNoneHeader = Base64.getUrlEncoder().withoutPadding()
                .encodeToString("{\"alg\":\"none\",\"typ\":\"JWT\"}".getBytes(StandardCharsets.UTF_8));
        assertUnauthenticated(() -> service.verify(algNoneHeader + "." + parts[1] + "." + parts[2]));

        // 3. 不同密钥验签
        AuthSettings otherSettings = new AuthSettings(
                OTHER_SECRET, Duration.ofMinutes(15), Duration.ofDays(30), "missionbook");
        AccessTokenService otherVerifier = new AccessTokenService(otherSettings, clock, JsonMapper.builder().build());
        assertUnauthenticated(() -> otherVerifier.verify(token));

        // 4. 畸形与空令牌
        assertUnauthenticated(() -> service.verify(null));
        assertUnauthenticated(() -> service.verify(""));
        assertUnauthenticated(() -> service.verify("not-a-jwt"));
    }

    private static void assertUnauthenticated(Runnable action) {
        ApiException exception = assertThrows(ApiException.class, action::run);
        assertEquals(ApiErrorCode.UNAUTHENTICATED, exception.errorCode());
    }
}
