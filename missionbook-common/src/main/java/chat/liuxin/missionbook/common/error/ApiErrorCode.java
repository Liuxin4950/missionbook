package chat.liuxin.missionbook.common.error;
/**
 * 定义我们系统的错误类型，方便提供给我们的全局异常处理使用管理
 * author 刘鑫
 * time 2026-12-02
 * */
public enum ApiErrorCode {
    BAD_REQUEST(400, "请求无效"),
    VALIDATION_FAILED(400, "请求参数校验失败"),
    UNAUTHENTICATED(401, "请先登录"),
    FORBIDDEN(403, "无权执行此操作"),
    ACCOUNT_DISABLED(403, "当前账号已被停用"),
    SYNC_NOT_AUTHORIZED(403, "当前设备尚未开启云端同步授权"),
    INVALID_CURRENT_PASSWORD(403, "当前密码不正确"),
    NOT_FOUND(404, "请求的资源不存在"),
    METHOD_NOT_ALLOWED(405, "不支持该请求方法"),
    CONFLICT(409, "请求与当前资源状态冲突"),
    PAYLOAD_TOO_LARGE(413, "请求体过大"),
    UNSUPPORTED_MEDIA_TYPE(415, "不支持的媒体类型"),
    INTERNAL_ERROR(500, "服务器内部错误"),
    SERVICE_UNAVAILABLE(503, "服务暂不可用，请稍后重试");
    //通过状态码和消息构成
    private final int httpStatus;
    private final String message;

    ApiErrorCode(int httpStatus, String message) {
        this.httpStatus = httpStatus;
        this.message = message;
    }

    public int httpStatus() {
        return httpStatus;
    }

    public String message() {
        return message;
    }
}
