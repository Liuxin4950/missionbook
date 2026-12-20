package chat.liuxin.missionbook.user.dto;

/**
 * 登录与刷新令牌接口的统一成功响应体。
 */
public record AuthTokenResponse(
        String tokenType,
        String accessToken,
        long accessTokenExpiresInSeconds,
        String refreshToken,
        long refreshTokenExpiresInSeconds,
        UserProfileResponse user,
        UserDeviceResponse device
) {

    public static final String TOKEN_TYPE_BEARER = "Bearer";
}
