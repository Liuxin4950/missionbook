package chat.liuxin.missionbook.user.config;

import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.security.crypto.password.PasswordEncoder;

import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;

/**
 * 用户与认证模块的基础 Bean 配置：密码哈希器、统一 UTC 时钟、令牌签名与过期配置。
 */
@Slf4j
@Configuration
public class UserSecurityConfig {

    @Bean
    public PasswordEncoder passwordEncoder() {
        return new BCryptPasswordEncoder();
    }

    @Bean
    public Clock authClock() {
        return Clock.systemUTC();
    }

    @Bean
    public AuthSettings authSettings(
            @Value("${missionbook.auth.token-secret:}") String tokenSecret,
            @Value("${missionbook.auth.access-token-ttl:15m}") Duration accessTokenTtl,
            @Value("${missionbook.auth.refresh-token-ttl:30d}") Duration refreshTokenTtl) {
        byte[] keyBytes;
        if (tokenSecret == null || tokenSecret.isBlank()) {
            keyBytes = new byte[AuthSettings.MIN_SECRET_BYTES];
            new SecureRandom().nextBytes(keyBytes);
            log.warn("未配置 missionbook.auth.token-secret，已生成临时随机签名密钥；重启后 Access Token 将失效，生产环境请务必设置 MISSIONBOOK_AUTH_SECRET");
        } else {
            keyBytes = tokenSecret.getBytes(StandardCharsets.UTF_8);
            if (keyBytes.length < AuthSettings.MIN_SECRET_BYTES) {
                throw new IllegalStateException(
                        "missionbook.auth.token-secret 至少需要 " + AuthSettings.MIN_SECRET_BYTES + " 字节（UTF-8）");
            }
        }
        return new AuthSettings(keyBytes, accessTokenTtl, refreshTokenTtl, AuthSettings.DEFAULT_ISSUER);
    }
}
