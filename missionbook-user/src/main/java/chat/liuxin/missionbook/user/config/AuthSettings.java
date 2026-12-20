package chat.liuxin.missionbook.user.config;

import java.time.Duration;
import java.util.Arrays;

/**
 * 认证模块的集中配置对象（由 {@link UserSecurityConfig} 校验并装配为不可变 Bean）。
 */
public final class AuthSettings {

    public static final int MIN_SECRET_BYTES = 32;
    public static final String DEFAULT_ISSUER = "missionbook";

    private final byte[] signingKey;
    private final Duration accessTokenTtl;
    private final Duration refreshTokenTtl;
    private final String issuer;

    public AuthSettings(byte[] signingKey, Duration accessTokenTtl, Duration refreshTokenTtl, String issuer) {
        if (signingKey == null || signingKey.length < MIN_SECRET_BYTES) {
            throw new IllegalArgumentException("认证签名密钥长度不能少于 " + MIN_SECRET_BYTES + " 字节");
        }
        if (accessTokenTtl == null || accessTokenTtl.isNegative() || accessTokenTtl.isZero()) {
            throw new IllegalArgumentException("accessTokenTtl 必须大于 0");
        }
        if (refreshTokenTtl == null || refreshTokenTtl.isNegative() || refreshTokenTtl.isZero()) {
            throw new IllegalArgumentException("refreshTokenTtl 必须大于 0");
        }
        if (issuer == null || issuer.isBlank()) {
            throw new IllegalArgumentException("issuer 不能为空");
        }
        this.signingKey = Arrays.copyOf(signingKey, signingKey.length);
        this.accessTokenTtl = accessTokenTtl;
        this.refreshTokenTtl = refreshTokenTtl;
        this.issuer = issuer;
    }

    public byte[] signingKey() {
        return Arrays.copyOf(signingKey, signingKey.length);
    }

    public Duration accessTokenTtl() {
        return accessTokenTtl;
    }

    public Duration refreshTokenTtl() {
        return refreshTokenTtl;
    }

    public String issuer() {
        return issuer;
    }
}
