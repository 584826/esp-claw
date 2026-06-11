#pragma once

#include "esp_err.h"
#include "mira_voice.h"
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef esp_err_t (*volc_tts_audio_cb_t)(const uint8_t *data, size_t len, void *user_ctx);

typedef struct {
    const mira_voice_config_t *voice;
    volc_tts_audio_cb_t on_audio;
    void *user_ctx;
} volc_tts_client_config_t;

esp_err_t volc_tts_synthesize(const volc_tts_client_config_t *config, const char *text);

#ifdef __cplusplus
}
#endif
