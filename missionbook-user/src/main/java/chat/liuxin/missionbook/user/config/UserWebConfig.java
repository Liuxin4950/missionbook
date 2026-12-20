package chat.liuxin.missionbook.user.config;

import chat.liuxin.missionbook.user.security.CurrentUserArgumentResolver;
import lombok.RequiredArgsConstructor;
import org.springframework.context.annotation.Configuration;
import org.springframework.web.method.support.HandlerMethodArgumentResolver;
import org.springframework.web.servlet.config.annotation.WebMvcConfigurer;

import java.util.List;

/**
 * 注册用户模块的 Spring MVC 扩展（让所有 Controller 都支持 {@code @CurrentUser AuthenticatedUser}）。
 */
@Configuration
@RequiredArgsConstructor
public class UserWebConfig implements WebMvcConfigurer {

    private final CurrentUserArgumentResolver currentUserArgumentResolver;

    @Override
    public void addArgumentResolvers(List<HandlerMethodArgumentResolver> resolvers) {
        resolvers.add(currentUserArgumentResolver);
    }
}
