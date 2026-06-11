#include "volc_tts_client.h"

#include "cJSON.h"
#include "esp_check.h"
#include "esp_http_client.h"
#if CONFIG_MBEDTLS_CERTIFICATE_BUNDLE
#include "esp_crt_bundle.h"
#endif
#include "volc_openspeech.h"
#include <string.h>

static const char *TAG = "mira_tts";

typedef struct {
    volc_tts_audio_cb_t on_audio;
    void *user_ctx;
} tts_http_ctx_t;

static esp_err_t tts_http_event_handler(esp_http_client_event_t *evt)
{
    tts_http_ctx_t *ctx = (tts_http_ctx_t *)evt->user_data;
    if (evt->event_id == HTTP_EVENT_ON_DATA && ctx && ctx->on_audio && evt->data && evt->data_len > 0) {
        return ctx->on_audio((const uint8_t *)evt->data, (size_t)evt->data_len, ctx->user_ctx);
    }
    return ESP_OK;
}

static char *tts_build_payload(const mira_voice_config_t *voice, const char *text)
{
    cJSON *root = cJSON_CreateObject();
    cJSON *user = cJSON_CreateObject();
    cJSON *audio = cJSON_CreateObject();
    cJSON *request = cJSON_CreateObject();
    char request_id[64] = {0};

    if (!root || !user || !audio || !request) {
        cJSON_Delete(root);
        cJSON_Delete(user);
        cJSON_Delete(audio);
        cJSON_Delete(request);
        return NULL;
    }

    volc_make_request_id(request_id, sizeof(request_id));
    cJSON_AddStringToObject(user, "uid", "mira-espclaw");
    cJSON_AddStringToObject(audio, "voice_type", voice->tts_speaker);
    cJSON_AddStringToObject(audio, "encoding", "mp3");
    cJSON_AddNumberToObject(audio, "speed_ratio", 1.0);
    cJSON_AddNumberToObject(audio, "volume_ratio", 1.0);
    cJSON_AddNumberToObject(audio, "pitch_ratio", 1.0);
    cJSON_AddStringToObject(request, "reqid", request_id);
    cJSON_AddStringToObject(request, "text", text);
    cJSON_AddStringToObject(request, "operation", "query");

    cJSON_AddItemToObject(root, "user", user);
    cJSON_AddItemToObject(root, "audio", audio);
    cJSON_AddItemToObject(root, "request", request);
    return cJSON_PrintUnformatted(root);
}

esp_err_t volc_tts_synthesize(const volc_tts_client_config_t *config, const char *text)
{
    ESP_RETURN_ON_FALSE(config && config->voice && text && text[0], ESP_ERR_INVALID_ARG, TAG, "invalid TTS args");
    ESP_RETURN_ON_FALSE(volc_voice_config_valid(config->voice), ESP_ERR_INVALID_STATE, TAG, "Volcengine credentials missing");
    ESP_RETURN_ON_FALSE(config->voice->tts_url && config->voice->tts_url[0], ESP_ERR_INVALID_STATE, TAG, "TTS URL missing");
    ESP_RETURN_ON_FALSE(config->voice->tts_resource_id && config->voice->tts_resource_id[0], ESP_ERR_INVALID_STATE, TAG, "TTS resource missing");
    ESP_RETURN_ON_FALSE(config->voice->tts_speaker && config->voice->tts_speaker[0], ESP_ERR_INVALID_STATE, TAG, "TTS speaker missing");

    char headers[512] = {0};
    ESP_RETURN_ON_ERROR(volc_build_headers(config->voice, config->voice->tts_resource_id,
                                           headers, sizeof(headers)), TAG, "build headers failed");

    char *payload = tts_build_payload(config->voice, text);
    ESP_RETURN_ON_FALSE(payload, ESP_ERR_NO_MEM, TAG, "build payload failed");

    tts_http_ctx_t ctx = {
        .on_audio = config->on_audio,
        .user_ctx = config->user_ctx,
    };
    esp_http_client_config_t http_cfg = {
        .url = config->voice->tts_url,
        .method = HTTP_METHOD_POST,
        .event_handler = tts_http_event_handler,
        .user_data = &ctx,
        .timeout_ms = 30000,
#if CONFIG_MBEDTLS_CERTIFICATE_BUNDLE
        .crt_bundle_attach = esp_crt_bundle_attach,
#endif
    };
    esp_http_client_handle_t client = esp_http_client_init(&http_cfg);
    if (!client) {
        free(payload);
        return ESP_ERR_NO_MEM;
    }

    esp_http_client_set_header(client, "Content-Type", "application/json");
    esp_http_client_set_header(client, "Accept", "application/octet-stream");
    esp_http_client_set_header(client, "X-Api-App-Key", config->voice->app_id);
    esp_http_client_set_header(client, "X-Api-Access-Key", config->voice->access_token);
    esp_http_client_set_header(client, "X-Api-Resource-Id", config->voice->tts_resource_id);
    esp_http_client_set_header(client, "X-Api-Sequence", "-1");
    char request_id[64] = {0};
    volc_make_request_id(request_id, sizeof(request_id));
    esp_http_client_set_header(client, "X-Api-Request-Id", request_id);
    esp_http_client_set_post_field(client, payload, (int)strlen(payload));

    esp_err_t err = esp_http_client_perform(client);
    int status = esp_http_client_get_status_code(client);
    if (err == ESP_OK && status >= 400) {
        ESP_LOGE(TAG, "TTS HTTP status=%d", status);
        err = ESP_FAIL;
    }

    esp_http_client_cleanup(client);
    free(payload);
    return err;
}
