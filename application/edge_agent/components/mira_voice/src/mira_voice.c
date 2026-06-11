#include "mira_voice.h"

#include "app_claw.h"
#include "esp_check.h"
#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "volc_asr_client.h"
#include "volc_tts_client.h"
#include "volc_openspeech.h"
#include <string.h>

static const char *TAG = "mira_voice";

static mira_voice_config_t s_config;
static bool s_started;

bool mira_voice_is_configured(void)
{
    return volc_voice_config_valid(&s_config);
}

static esp_err_t log_tts_chunk(const uint8_t *data, size_t len, void *user_ctx)
{
    (void)data;
    (void)user_ctx;
    ESP_LOGD(TAG, "TTS audio chunk: %u bytes", (unsigned)len);
    return ESP_OK;
}

static void mira_voice_task(void *arg)
{
    (void)arg;
    ESP_LOGI(TAG, "Mira voice task started");
    (void)app_claw_set_mira_state(APP_CLAW_MIRA_STATE_IDLE);

    if (!mira_voice_is_configured()) {
        (void)app_claw_set_mira_state(APP_CLAW_MIRA_STATE_ERROR);
        ESP_LOGW(TAG, "Mira voice is enabled but Volcengine token is not configured");
        vTaskDelete(NULL);
        return;
    }

    ESP_LOGI(TAG, "Mira voice ready: ASR=%s TTS=%s speaker=%s",
             s_config.asr_resource_id,
             s_config.tts_resource_id,
             s_config.tts_speaker);

    /*
     * This keeps the Volcengine client initialized without opening a voice
     * session automatically. Wake-word/button handlers should call the ASR/TTS
     * APIs when the child starts talking.
     */
    for (;;) {
        vTaskDelay(pdMS_TO_TICKS(60000));
    }
}

esp_err_t mira_voice_start(const mira_voice_config_t *config)
{
    ESP_RETURN_ON_FALSE(config, ESP_ERR_INVALID_ARG, TAG, "config is NULL");
    if (s_started) {
        return ESP_OK;
    }

    s_config = *config;
    BaseType_t ok = xTaskCreate(mira_voice_task, "mira_voice", 6144, NULL, 4, NULL);
    ESP_RETURN_ON_FALSE(ok == pdPASS, ESP_ERR_NO_MEM, TAG, "create task failed");
    s_started = true;

    (void)log_tts_chunk;
    return ESP_OK;
}
