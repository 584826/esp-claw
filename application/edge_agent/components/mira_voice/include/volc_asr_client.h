#pragma once

#include "esp_err.h"
#include "mira_voice.h"
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*volc_asr_text_cb_t)(const char *text, bool is_final, void *user_ctx);

typedef struct {
    const mira_voice_config_t *voice;
    volc_asr_text_cb_t on_text;
    void *user_ctx;
} volc_asr_client_config_t;

typedef struct volc_asr_client volc_asr_client_t;

esp_err_t volc_asr_client_start(const volc_asr_client_config_t *config, volc_asr_client_t **out_client);
esp_err_t volc_asr_client_send_pcm(volc_asr_client_t *client, const int16_t *pcm, size_t sample_count);
esp_err_t volc_asr_client_finish(volc_asr_client_t *client);
void volc_asr_client_destroy(volc_asr_client_t *client);

#ifdef __cplusplus
}
#endif
