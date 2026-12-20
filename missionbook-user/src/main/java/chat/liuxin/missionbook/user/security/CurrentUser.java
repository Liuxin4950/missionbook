package chat.liuxin.missionbook.user.security;

import java.lang.annotation.Documented;
import java.lang.annotation.ElementType;
import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.lang.annotation.Target;

/**
 * 标记在 Controller 方法的 {@link AuthenticatedUser} 参数上，自动从请求头
 * {@code Authorization: Bearer <accessToken>} 解析并校验当前登录身份。
 */
@Target(ElementType.PARAMETER)
@Retention(RetentionPolicy.RUNTIME)
@Documented
public @interface CurrentUser {
}
