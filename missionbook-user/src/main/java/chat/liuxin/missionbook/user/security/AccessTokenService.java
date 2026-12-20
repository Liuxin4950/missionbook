package chat.liuxin.missionbook.user.security;

import chat.liuxin.missionbook.common.error.ApiErrorCode;
import chat.liuxin.missionbook.common.error.ApiException;
import chat.liuxin.missionbook.user.config.AuthSettings;
import org.springframework.stereotype.Component;
import tools.jackson.databind.ObjectMapper;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.time.Clock;
import java.time.Instant;
import java.util.Base64;
import java.util.UUID;

/**
 * 基于标准 HS256 JWT 的短效 Access Token 签发与验签服务（使用 JDK 内置 HMAC-SHA256，无额外三方 JWT 依赖）。
 */
@Component
public class AccessTokenService {

    private static final String HMAC_ALGORITHM = "HmacSHA256";
    private static final String EXPECTED_ALG = "HS256";
    private static final String EXPECTED_TYP = "JWT";
    private static final long CLOCK_SKEW_SECONDS = 60L;

    private static final Base64.Encoder BASE64_URL_ENCODER = Base64.getUrlEncoder().withoutPadding();
    private static final Base64.Decoder BASE64_URL_DECODER = Base64.getUrlDecoder();
    private static final String ENCODED_HEADER = BASE64_URL_ENCODER.encodeToString(
            "{\"alg\":\"HS256\",\"typ\":\"JWT\"}".getBytes(StandardCharsets.UTF_8));

    private final AuthSettings settings;
    private final Clock clock;
    private final ObjectMapper objectMapper;

    public AccessTokenService(AuthSettings settings, Clock clock, ObjectMapper objectMapper) {
        this.settings = settings;
        this.clock = clock;
        this.objectMapper = objectMapper;
    }

    /**
     * 为指定用户与设备签发短效 Access Token。
     */
    public IssuedAccessToken issue(UUID userId, String deviceId, String role, UUID sessionId) {
        Instant now = clock.instant();
        Instant expiresAt = now.plus(settings.accessTokenTtl());

        JwtPayload payload = new JwtPayload(
                settings.issuer(),
                userId.toString(),
                deviceId,
                role,
                sessionId.toString(),
                now.getEpochSecond(),
                expiresAt.getEpochSecond());

        byte[] payloadBytes = objectMapper.writeValueAsBytes(payload);
        String encodedPayload = BASE64_URL_ENCODER.encodeToString(payloadBytes);
        String signingInput = ENCODED_HEADER + "." + encodedPayload;
        String encodedSignature = BASE64_URL_ENCODER.encodeToString(sign(signingInput));

        return new IssuedAccessToken(
                signingInput + "." + encodedSignature,
                expiresAt,
                settings.accessTokenTtl().toSeconds());
    }

    /**
     * 校验 Access Token 签名、头部算法、签发方与有效期，通过后返回当前身份主体。
     * 任何格式错误、签名不匹配或已过期均统一抛出 401 {@link ApiErrorCode#UNAUTHENTICATED}。
     */
    public AuthenticatedUser verify(String token) {
        if (token == null || token.isBlank()) {
            throw new ApiException(ApiErrorCode.UNAUTHENTICATED);
        }

        String[] parts = token.split("\\.", -1);
        if (parts.length != 3 || parts[0].isBlank() || parts[1].isBlank() || parts[2].isBlank()) {
            throw new ApiException(ApiErrorCode.UNAUTHENTICATED);
        }

        try {
            byte[] headerBytes = BASE64_URL_DECODER.decode(parts[0]);
            JwtHeader header = objectMapper.readValue(headerBytes, JwtHeader.class);
            if (header == null || !EXPECTED_ALG.equals(header.alg()) || !EXPECTED_TYP.equals(header.typ())) {
                throw new ApiException(ApiErrorCode.UNAUTHENTICATED);
            }

            byte[] actualSignature = BASE64_URL_DECODER.decode(parts[2]);
            byte[] expectedSignature = sign(parts[0] + "." + parts[1]);
            if (!MessageDigest.isEqual(expectedSignature, actualSignature)) {
                throw new ApiException(ApiErrorCode.UNAUTHENTICATED);
            }

            byte[] payloadBytes = BASE64_URL_DECODER.decode(parts[1]);
            JwtPayload payload = objectMapper.readValue(payloadBytes, JwtPayload.class);
            if (payload == null
                    || !settings.issuer().equals(payload.iss())
                    || payload.sub() == null || payload.sub().isBlank()
                    || payload.did() == null || payload.did().isBlank()
                    || payload.role() == null || payload.role().isBlank()
                    || payload.sid() == null) {
                throw new ApiException(ApiErrorCode.UNAUTHENTICATED);
            }

            long nowEpoch = clock.instant().getEpochSecond();
            if (payload.exp() <= nowEpoch || payload.iat() > nowEpoch + CLOCK_SKEW_SECONDS) {
                throw new ApiException(ApiErrorCode.UNAUTHENTICATED);
            }

            UUID userId = UUID.fromString(payload.sub());
            return new AuthenticatedUser(userId, payload.did(), payload.role(), UUID.fromString(payload.sid()));
        } catch (ApiException exception) {
            throw exception;
        } catch (RuntimeException exception) {
            throw new ApiException(ApiErrorCode.UNAUTHENTICATED);
        }
    }

    private byte[] sign(String signingInput) {
        try {
            Mac mac = Mac.getInstance(HMAC_ALGORITHM);
            mac.init(new SecretKeySpec(settings.signingKey(), HMAC_ALGORITHM));
            return mac.doFinal(signingInput.getBytes(StandardCharsets.UTF_8));
        } catch (GeneralSecurityException exception) {
            throw new IllegalStateException("无法计算 Access Token HMAC-SHA256 签名", exception);
        }
    }

    public record IssuedAccessToken(String token, Instant expiresAt, long expiresInSeconds) {
    }

    private record JwtHeader(String alg, String typ) {
    }

    private record JwtPayload(String iss, String sub, String did, String role, String sid, long iat, long exp) {
    }
}
