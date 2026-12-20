package chat.liuxin.missionbook.user.model;

import java.time.Instant;
import java.util.UUID;

/**
 * 对应数据库 {@code users} 表的内部用户记录。
 * 注意：包含敏感字段 {@code passwordHash}，禁止直接作为 Controller 返回值。
 */
public record UserAccount(
        UUID id,
        String email,
        String passwordHash,
        String nickname,
        String role,
        String status,
        Instant createdAt,
        Instant updatedAt
) {
    public static final String ROLE_USER = "USER";
    public static final String ROLE_ADMIN = "ADMIN";

    public static final String STATUS_ACTIVE = "ACTIVE";
    public static final String STATUS_DISABLED = "DISABLED";
    public static final String STATUS_DELETED = "DELETED";

    public boolean isActive() {
        return STATUS_ACTIVE.equals(status);
    }
}
