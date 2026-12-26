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
import org.springframework.transaction.TransactionException;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PatchMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import tools.jackson.core.JacksonException;
import tools.jackson.databind.DeserializationFeature;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.ObjectMapper;
import tools.jackson.databind.ObjectReader;

import java.io.IOException;
import java.io.InputStream;

/** 单独同步模型目录及凭据，不写入任务快照版本链。 */
@RestController
@RequestMapping("/api/v1/sync/model-config")
public class ModelConfigSyncController {
    private static final int MAX_REQUEST_BYTES = 2 * 1024 * 1024;
    private final UserDeviceService devices;
    private final ModelConfigSyncStore store;
    private final ObjectMapper mapper;
    private final ObjectReader json;

    public ModelConfigSyncController(UserDeviceService devices, ModelConfigSyncStore store, ObjectMapper mapper) {
        this.devices = devices;
        this.store = store;
        this.mapper = mapper;
        this.json = mapper.readerFor(JsonNode.class).with(DeserializationFeature.FAIL_ON_TRAILING_TOKENS);
    }

    @GetMapping({"", "/settings"})
    public ResponseEntity<Response> get(@CurrentUser AuthenticatedUser user) {
        try {
            return response(store.get(devices.requireSyncAuthorizedAccountId(user)));
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    @PatchMapping(value = "/settings", consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Response> settings(@CurrentUser AuthenticatedUser user, InputStream input) {
        try {
            String account = devices.requireSyncAuthorizedAccountId(user);
            JsonNode request = read(input);
            if (!request.isObject() || request.size() != 1 || request.get("enabled") == null
                    || !request.get("enabled").isBoolean()) throw new ApiException(ApiErrorCode.BAD_REQUEST);
            return response(store.setEnabled(account, request.get("enabled").asBoolean()));
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    @PutMapping(consumes = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<Response> put(@CurrentUser AuthenticatedUser user, InputStream input) {
        try {
            String account = devices.requireSyncAuthorizedAccountId(user);
            JsonNode request = read(input);
            JsonNode version = request.get("baseVersion");
            JsonNode payload = request.get("payload");
            if (!request.isObject() || request.size() != 2 || version == null
                    || !version.isIntegralNumber() || !version.canConvertToLong() || version.asLong() < 0
                    || payload == null || !payload.isObject()) throw new ApiException(ApiErrorCode.BAD_REQUEST);
            return response(store.put(account, version.asLong(), mapper.writeValueAsString(payload)));
        } catch (DataAccessException | TransactionException exception) {
            throw new ApiException(ApiErrorCode.SERVICE_UNAVAILABLE);
        }
    }

    private JsonNode read(InputStream input) {
        try {
            byte[] bytes = input.readNBytes(MAX_REQUEST_BYTES + 1);
            if (bytes.length > MAX_REQUEST_BYTES) throw new ApiException(ApiErrorCode.PAYLOAD_TOO_LARGE);
            JsonNode value = json.readValue(bytes);
            if (value == null) throw new ApiException(ApiErrorCode.BAD_REQUEST);
            return value;
        } catch (IOException | JacksonException exception) {
            throw new ApiException(ApiErrorCode.BAD_REQUEST);
        }
    }

    private ResponseEntity<Response> response(ModelConfigSyncStore.State state) {
        JsonNode payload = state.payload() == null ? null : mapper.readTree(state.payload());
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(new Response(state.enabled(), state.version(), payload));
    }

    public record Response(boolean enabled, long version, JsonNode payload) {}
}
