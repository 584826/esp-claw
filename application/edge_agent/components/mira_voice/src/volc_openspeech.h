#pragma once

#include "esp_err.h"
#include "mira_voice.h"
#include <stdbool.h>
#include <stddef.h>

bool volc_voice_config_valid(const mira_voice_config_t *config);
void volc_make_request_id(char *out, size_t out_size);
esp_err_t volc_build_headers(const mira_voice_config_t *config,
                             const char *resource_id,
                             char *out,
                             size_t out_size);
