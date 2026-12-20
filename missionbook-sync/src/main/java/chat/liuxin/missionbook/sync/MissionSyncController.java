package chat.liuxin.missionbook.sync;

import chat.liuxin.missionbook.common.error.ApiErrorCode;
import chat.liuxin.missionbook.common.error.ApiException;
import chat.liuxin.missionbook.user.security.AuthenticatedUser;
import chat.liuxin.missionbook.user.security.CurrentUser;
import chat.liuxin.missionbook.user.service.UserDeviceService;
import org.springframework.dao.DataAccessException;
import org.springframework.http.CacheControl;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.DeserializationFeature;
import tools.jackson.databind.ObjectMapper;
import tools.jackson.databind.ObjectReader;

import java.io.IOException;
import java.io.InputStream;
import java.util.regex.Pattern;

/**
 * 多设备任务快照同步控制器：{@code /api/v1/sync/missions}。
 *
 * <p>统一接入 {@code missionbook-user} 的 {@link CurrentUser} 身份认证（会话失效返回 401 {@code UNAUTHENTICATED}），
 * 并强校验用户为 ACTIVE、当前设备已显式开启 {@code user_devices.sync_enabled = true}；
 * 账号停用返回 {@code ACCOUNT_DISABLED}，设备未登记或未开启同步返回 {@code SYNC_NOT_AUTHORIZED}。
 */
@RestController
@RequestMapping("/api/v1/sync/missions")
public class MissionSyncController {

    private static final Pattern ID = Pattern.compile("[A-Za-z0-9][A-Za-z0-9_:-]{0,127}");
    private static final int MAX_REQUEST_BYTES = 2 * 1024 * 1024;

    private final UserDeviceService userDeviceService;
    private final MissionSyncStore store;
    private final ObjectReader writes;

    public MissionSyncController(
            UserDeviceService userDeviceService,
            MissionSyncStore store,
            ObjectMapper mapper) {
        this.userDeviceService = userDeviceService;
        this.store = store;
        this.writes = mapper.readerFor(Write.class)
                .with(DeserializationFeature.FAIL_ON_UNKNOWN_PROPERTIES,
                        DeserializationFeature.FAIL_ON_MISSING_CREATOR_PROPERTIES,
                        DeserializationFeature.FAIL_ON_TRAILING_TOKENS)
                .without(DeserializationFeature.ACCEPT_FLOAT_AS_INT);
    }

    @GetMapping
    public ResponseEntity<MissionSyncStore.Page> list(
            @CurrentUser AuthenticatedUser currentUser,
            @RequestParam(defaultValue = "") String after) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            if (!after.isEmpty() && !validId(after)) {
                throw new ApiException(ApiErrorCode.BAD_REQUEST);
            }
            return ResponseEntity.ok()
                    .cacheControl(CacheControl.noStore())
                    .body(store.list(account, after));
        } catch (DataAccessException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    @PutMapping(value = "/{id}", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<MissionSyncStore.Snapshot> write(
            @CurrentUser AuthenticatedUser currentUser,
            @PathVariable String id,
            InputStream input) {
        try {
            String account = userDeviceService.requireSyncAuthorizedAccountId(currentUser);
            if (!validId(id)) {
                throw new ApiException(ApiErrorCode.BAD_REQUEST);
            }
            Write write = parseWrite(input);
            if (write == null
                    || write.baseRevision() == null
                    || write.baseRevision() < 0
                    || (write.task() == null ? write.baseRevision() == 0 : !write.task().valid())) {
                throw new ApiException(ApiErrorCode.BAD_REQUEST);
            }
            MissionSyncStore.Snapshot snapshot = store.write(account, id, write.baseRevision(), write.task());
            if (snapshot == null) {
                throw new ApiException(ApiErrorCode.CONFLICT);
            }
            return ResponseEntity.ok()
                    .cacheControl(CacheControl.noStore())
                    .body(snapshot);
        } catch (DataAccessException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    private Write parseWrite(InputStream input) {
        try {
            byte[] bytes = input.readNBytes(MAX_REQUEST_BYTES + 1);
            if (bytes.length > MAX_REQUEST_BYTES) {
                throw new ApiException(ApiErrorCode.PAYLOAD_TOO_LARGE);
            }
            return writes.readValue(bytes);
        } catch (IOException | JacksonException exception) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
    }

    private static boolean validId(String value) {
        return value != null && ID.matcher(value).matches();
    }

    private record Write(Long baseRevision, MissionSyncTask task) {
    }
}
