#include "volc_openspeech.h"

#include "esp_random.h"
#include "esp_timer.h"
#include <inttypes.h>
#include <stdio.h>
#include <string.h>

bool volc_voice_config_valid(const mira_voice_config_t *config)
{
    return config &&
           config->app_id && config->app_id[0] &&
           config->access_token && config->access_token[0];
}

void volc_make_request_id(char *out, size_t out_size)
{
    if (!out || out_size == 0) {
        return;
    }

    uint32_t r0 = esp_random();
    uint32_t r1 = esp_random();
    int64_t now = esp_timer_get_time();
    snprintf(out, out_size, "mira-%08" PRIx32 "-%08" PRIx32 "-%08" PRIx32,
             (uint32_t)now, r0, r1);
}

esp_err_t volc_build_headers(const mira_voice_config_t *config,
                             const char *resource_id,
                             char *out,
                             size_t out_size)
{
    if (!volc_voice_config_valid(config) || !resource_id || !resource_id[0] || !out || out_size == 0) {
        return ESP_ERR_INVALID_ARG;
    }

    char request_id[64] = {0};
    volc_make_request_id(request_id, sizeof(request_id));

    int written = snprintf(out, out_size,
                           "X-Api-App-Key: %s\r\n"
                           "X-Api-Access-Key: %s\r\n"
                           "X-Api-Resource-Id: %s\r\n"
                           "X-Api-Request-Id: %s\r\n"
                           "X-Api-Sequence: -1\r\n",
                           config->app_id,
                           config->access_token,
                           resource_id,
                           request_id);
    if (written < 0 || (size_t)written >= out_size) {
        return ESP_ERR_NO_MEM;
    }
    return ESP_OK;
}
