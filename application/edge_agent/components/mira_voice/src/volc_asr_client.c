#include "volc_asr_client.h"

#include "cJSON.h"
#include "esp_check.h"
#include "esp_log.h"
#include "esp_websocket_client.h"
#if CONFIG_MBEDTLS_CERTIFICATE_BUNDLE
#include "esp_crt_bundle.h"
#endif
#include "volc_openspeech.h"
#include <stdlib.h>
#include <string.h>

static const char *TAG = "mira_asr";

struct volc_asr_client {
    esp_websocket_client_handle_t ws;
    volc_asr_text_cb_t on_text;
    void *user_ctx;
    char *headers;
};

static void asr_emit_text(volc_asr_client_t *client, const char *text, bool is_final)
{
    if (client && client->on_text && text && text[0]) {
        client->on_text(text, is_final, client->user_ctx);
    }
}

static void asr_handle_json(volc_asr_client_t *client, const char *data, int len)
{
    cJSON *root = cJSON_ParseWithLength(data, len);
    if (!root) {
        return;
    }

    cJSON *result = cJSON_GetObjectItemCaseSensitive(root, "result");
    cJSON *text = result ? cJSON_GetObjectItemCaseSensitive(result, "text") : NULL;
    if (!cJSON_IsString(text)) {
        text = cJSON_GetObjectItemCaseSensitive(root, "text");
    }
    cJSON *is_final = cJSON_GetObjectItemCaseSensitive(root, "is_final");
    if (cJSON_IsString(text)) {
        asr_emit_text(client, text->valuestring, cJSON_IsBool(is_final) ? cJSON_IsTrue(is_final) : true);
    }
    cJSON_Delete(root);
}

static void asr_ws_event(void *handler_args, esp_event_base_t base, int32_t event_id, void *event_data)
{
    (void)base;
    volc_asr_client_t *client = (volc_asr_client_t *)handler_args;
    esp_websocket_event_data_t *data = (esp_websocket_event_data_t *)event_data;
    if (!client || !data) {
        return;
    }

    switch (event_id) {
    case WEBSOCKET_EVENT_CONNECTED:
        ESP_LOGI(TAG, "ASR websocket connected");
        break;
    case WEBSOCKET_EVENT_DATA:
        if (data->op_code == 0x1 && data->data_ptr && data->data_len > 0) {
            asr_handle_json(client, data->data_ptr, data->data_len);
        }
        break;
    case WEBSOCKET_EVENT_DISCONNECTED:
        ESP_LOGI(TAG, "ASR websocket disconnected");
        break;
    case WEBSOCKET_EVENT_ERROR:
        ESP_LOGE(TAG, "ASR websocket error");
        break;
    default:
        break;
    }
}

esp_err_t volc_asr_client_start(const volc_asr_client_config_t *config, volc_asr_client_t **out_client)
{
    ESP_RETURN_ON_FALSE(config && config->voice && out_client, ESP_ERR_INVALID_ARG, TAG, "invalid ASR args");
    ESP_RETURN_ON_FALSE(volc_voice_config_valid(config->voice), ESP_ERR_INVALID_STATE, TAG, "Volcengine credentials missing");
    ESP_RETURN_ON_FALSE(config->voice->asr_url && config->voice->asr_url[0], ESP_ERR_INVALID_STATE, TAG, "ASR URL missing");
    ESP_RETURN_ON_FALSE(config->voice->asr_resource_id && config->voice->asr_resource_id[0], ESP_ERR_INVALID_STATE, TAG, "ASR resource missing");

    volc_asr_client_t *client = calloc(1, sizeof(*client));
    ESP_RETURN_ON_FALSE(client, ESP_ERR_NO_MEM, TAG, "allocate client failed");
    client->on_text = config->on_text;
    client->user_ctx = config->user_ctx;
    client->headers = calloc(1, 512);
    if (!client->headers) {
        free(client);
        return ESP_ERR_NO_MEM;
    }
    esp_err_t err = volc_build_headers(config->voice, config->voice->asr_resource_id,
                                       client->headers, 512);
    if (err != ESP_OK) {
        volc_asr_client_destroy(client);
        return err;
    }

    esp_websocket_client_config_t ws_cfg = {
        .uri = config->voice->asr_url,
        .headers = client->headers,
        .disable_auto_reconnect = true,
        .network_timeout_ms = 30000,
        .task_name = "mira_asr_ws",
        .task_stack = 6144,
        .buffer_size = 4096,
#if CONFIG_MBEDTLS_CERTIFICATE_BUNDLE
        .crt_bundle_attach = esp_crt_bundle_attach,
#endif
    };
    client->ws = esp_websocket_client_init(&ws_cfg);
    if (!client->ws) {
        volc_asr_client_destroy(client);
        return ESP_ERR_NO_MEM;
    }
    ESP_RETURN_ON_ERROR(esp_websocket_register_events(client->ws, WEBSOCKET_EVENT_ANY,
                                                      asr_ws_event, client),
                        TAG, "register ASR websocket events failed");
    ESP_RETURN_ON_ERROR(esp_websocket_client_start(client->ws), TAG, "start ASR websocket failed");
    *out_client = client;
    return ESP_OK;
}

esp_err_t volc_asr_client_send_pcm(volc_asr_client_t *client, const int16_t *pcm, size_t sample_count)
{
    ESP_RETURN_ON_FALSE(client && client->ws && pcm && sample_count > 0, ESP_ERR_INVALID_ARG, TAG, "invalid PCM args");
    int bytes = (int)(sample_count * sizeof(int16_t));
    int sent = esp_websocket_client_send_bin(client->ws, (const char *)pcm, bytes, pdMS_TO_TICKS(5000));
    return sent == bytes ? ESP_OK : ESP_FAIL;
}

esp_err_t volc_asr_client_finish(volc_asr_client_t *client)
{
    ESP_RETURN_ON_FALSE(client && client->ws, ESP_ERR_INVALID_ARG, TAG, "invalid ASR client");
    const char end_msg[] = "{\"end\":true}";
    int sent = esp_websocket_client_send_text(client->ws, end_msg, sizeof(end_msg) - 1, pdMS_TO_TICKS(5000));
    return sent == (int)sizeof(end_msg) - 1 ? ESP_OK : ESP_FAIL;
}

void volc_asr_client_destroy(volc_asr_client_t *client)
{
    if (!client) {
        return;
    }
    if (client->ws) {
        esp_websocket_client_stop(client->ws);
        esp_websocket_client_destroy(client->ws);
    }
    free(client->headers);
    free(client);
}
