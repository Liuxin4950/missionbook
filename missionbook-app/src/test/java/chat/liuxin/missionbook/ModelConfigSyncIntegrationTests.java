package chat.liuxin.missionbook;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.HttpHeaders;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.MvcResult;
import org.springframework.transaction.annotation.Transactional;
import tools.jackson.databind.ObjectMapper;

import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@SpringBootTest
@AutoConfigureMockMvc
@Transactional
class ModelConfigSyncIntegrationTests {
    private static final String URL = "/api/v1/sync/model-config";
    @Autowired MockMvc mvc;
    @Autowired ObjectMapper mapper;
    @Autowired JdbcClient jdbc;

    @Test
    void authorizesIsolatesAndRejectsStaleWritesAfterDisableAndEnable() throws Exception {
        String email = "model-" + UUID.randomUUID() + "@example.com";
        String device = "model-" + UUID.randomUUID();
        String token = registerAndLogin(email, device);
        String otherDevice = "other-" + UUID.randomUUID();
        String otherToken = registerAndLogin("model-other-" + UUID.randomUUID() + "@example.com", otherDevice);
        mvc.perform(get(URL)).andExpect(status().isUnauthorized())
                .andExpect(header().string("Cache-Control", "no-store"));
        mvc.perform(get(URL).header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                .andExpect(status().isForbidden()).andExpect(jsonPath("$.code").value("SYNC_NOT_AUTHORIZED"));
        authorize(token, device);
        mvc.perform(get(URL).header(HttpHeaders.AUTHORIZATION, "Bearer " + token))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.enabled").value(false)).andExpect(jsonPath("$.version").value(0));
        mvc.perform(put(URL).header(HttpHeaders.AUTHORIZATION, "Bearer " + token)
                .contentType(MediaType.APPLICATION_JSON).content("{\"baseVersion\":0,\"payload\":{}}"))
                .andExpect(status().isForbidden());
        settings(token, true).andExpect(jsonPath("$.version").value(1));
        mvc.perform(put(URL).header(HttpHeaders.AUTHORIZATION, "Bearer " + token)
                .contentType(MediaType.APPLICATION_JSON)
                .content("{\"baseVersion\":1,\"payload\":{\"catalog\":{},\"credentials\":{\"r\":\"secret\"}}}"))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"))
                .andExpect(jsonPath("$.version").value(2)).andExpect(jsonPath("$.payload.credentials.r").value("secret"));
        mvc.perform(put(URL).header(HttpHeaders.AUTHORIZATION, "Bearer " + token)
                .contentType(MediaType.APPLICATION_JSON).content("{\"baseVersion\":1,\"payload\":{}}"))
                .andExpect(status().isConflict());
        // Another authorized account cannot read the first account's configuration.
        authorize(otherToken, otherDevice);
        mvc.perform(get(URL).header(HttpHeaders.AUTHORIZATION, "Bearer " + otherToken))
                .andExpect(status().isOk()).andExpect(jsonPath("$.enabled").value(false))
                .andExpect(jsonPath("$.version").value(0)).andExpect(jsonPath("$.payload").doesNotExist());
        settings(token, false).andExpect(jsonPath("$.version").value(3));
        Boolean removed = jdbc.sql("SELECT payload IS NULL FROM sync_model_config WHERE account_id = (SELECT id::text FROM users WHERE email = :email)")
                .param("email", email).query(Boolean.class).single();
        assertThat(removed).isTrue();
        settings(token, true).andExpect(jsonPath("$.version").value(4));
        mvc.perform(put(URL).header(HttpHeaders.AUTHORIZATION, "Bearer " + token)
                .contentType(MediaType.APPLICATION_JSON).content("{\"baseVersion\":2,\"payload\":{}}"))
                .andExpect(status().isConflict());
        mvc.perform(put(URL).header(HttpHeaders.AUTHORIZATION, "Bearer " + token)
                .contentType(MediaType.APPLICATION_JSON)
                .content("{\"baseVersion\":4,\"payload\":{\"value\":\"" + "x".repeat(2 * 1024 * 1024) + "\"}}"))
                .andExpect(status().isPayloadTooLarge());
    }

    private org.springframework.test.web.servlet.ResultActions settings(String token, boolean enabled) throws Exception {
        return mvc.perform(patch(URL + "/settings").header(HttpHeaders.AUTHORIZATION, "Bearer " + token)
                .contentType(MediaType.APPLICATION_JSON).content("{\"enabled\":" + enabled + "}"))
                .andExpect(status().isOk()).andExpect(header().string("Cache-Control", "no-store"));
    }

    private void authorize(String token, String device) throws Exception {
        mvc.perform(patch("/api/v1/users/me/devices/{device}/sync", device)
                .header(HttpHeaders.AUTHORIZATION, "Bearer " + token).contentType(MediaType.APPLICATION_JSON)
                .content("{\"syncEnabled\":true}")).andExpect(status().isOk());
    }

    private String registerAndLogin(String email, String device) throws Exception {
        mvc.perform(post("/api/v1/auth/register").contentType(MediaType.APPLICATION_JSON)
                .content("{\"email\":\"" + email + "\",\"password\":\"Password123\"}"))
                .andExpect(status().isCreated());
        MvcResult result = mvc.perform(post("/api/v1/auth/login").contentType(MediaType.APPLICATION_JSON)
                .content("{\"email\":\"" + email + "\",\"password\":\"Password123\",\"deviceId\":\"" + device
                        + "\",\"deviceName\":\"Test\",\"platform\":\"android\"}"))
                .andExpect(status().isOk()).andReturn();
        return mapper.readTree(result.getResponse().getContentAsString()).get("accessToken").asString();
    }
}
