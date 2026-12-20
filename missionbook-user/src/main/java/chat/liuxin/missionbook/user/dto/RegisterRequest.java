package chat.liuxin.missionbook.user.dto;

import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;

/**
 * 注册接口的请求体 DTO（对应 JSON 入参）。
 *
 * <p>知识点：
 * <ul>
 *     <li>字段上的 {@code @NotBlank / @Email / @Size} 是 Bean Validation 校验规则；</li>
 *     <li>只要 Controller 参数前加了 {@code @Valid}，Spring 会在进入方法前自动校验，
 *     不通过时交给 {@code ApiExceptionHandler} 统一返回 400 {@code VALIDATION_FAILED} 与逐字段提示。</li>
 * </ul>
 */
public record RegisterRequest(
        @NotBlank(message = "邮箱不能为空")
        @Email(message = "邮箱格式不正确")
        @Size(max = 255, message = "邮箱长度不能超过 255 个字符")
        String email,

        @NotBlank(message = "密码不能为空")
        @Size(min = 8, max = 72, message = "密码长度需在 8 到 72 个字符之间")
        String password,

        @Size(max = 64, message = "昵称长度不能超过 64 个字符")
        String nickname
) {

    /**
     * Java record 紧凑构造器：Jackson 反序列化构造对象时会先执行，早于 {@code @Valid} 校验。
     * 只去除邮箱和昵称首尾空白（防止手机输入法误带空格导致 {@code @Email} 校验失败）；密码绝不做 trim。
     */
    public RegisterRequest {
        email = email == null ? null : email.trim();
        nickname = nickname == null ? null : nickname.trim();
    }
}
