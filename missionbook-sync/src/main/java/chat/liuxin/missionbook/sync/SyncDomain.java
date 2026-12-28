package chat.liuxin.missionbook.sync;

import chat.liuxin.missionbook.common.error.ApiErrorCode;
import chat.liuxin.missionbook.common.error.ApiException;

import java.util.Locale;

/**
 * 云端业务同步域：每个域维护独立版本链与快照文件，互不干扰。
 */
public enum SyncDomain {
    GOALS("goals"),
    TASKS("tasks"),
    RECORDS("records"),
    SESSIONS("sessions"),
    MEMORY("memory"),
    ANALYSIS("analysis");

    private final String wireName;

    SyncDomain(String wireName) {
        this.wireName = wireName;
    }

    public String wireName() {
        return wireName;
    }

    public static SyncDomain parse(String raw) {
        if (raw == null || raw.isBlank()) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
        String normalized = raw.trim().toLowerCase(Locale.ROOT);
        for (SyncDomain domain : values()) {
            if (domain.wireName.equals(normalized)) {
                return domain;
            }
        }
        throw new ApiException(ApiErrorCode.BAD_REQUEST);
    }
}
