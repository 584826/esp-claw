#pragma once

#include "esp_err.h"
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    const char *app_id;
    const char *access_token;
    const char *asr_url;
    const char *asr_resource_id;
    const char *tts_url;
    const char *tts_resource_id;
    const char *tts_speaker;
} mira_voice_config_t;

esp_err_t mira_voice_start(const mira_voice_config_t *config);
bool mira_voice_is_configured(void);

#ifdef __cplusplus
}
#endif
