package chat.liuxin.missionbook.user.model;

import java.time.Instant;
import java.util.UUID;

/**
 * 对应数据库 {@code refresh_tokens} 表的会话刷新令牌记录（仅保存 SHA-256 哈希）。
 */
public record RefreshTokenRecord(
        UUID id,
        UUID userId,
        String deviceId,
        UUID sessionId,
        String tokenHash,
        Instant expiresAt,
        Instant revokedAt,
        Instant createdAt
) {

    public boolean isRevoked() {
        return revokedAt != null;
    }

    public boolean isExpiredAt(Instant now) {
        return !expiresAt.isAfter(now);
    }
}
