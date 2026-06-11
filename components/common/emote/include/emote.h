/*
 * SPDX-FileCopyrightText: 2026 Espressif Systems (Shanghai) CO LTD
 *
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#include <stdbool.h>

#include "esp_err.h"

#ifdef __cplusplus
extern "C" {
#endif

esp_err_t emote_start(void);
esp_err_t emote_set_network_status(bool sta_connected, const char *ap_ssid);

typedef enum {
    EMOTE_MIRA_STATE_IDLE = 0,
    EMOTE_MIRA_STATE_LISTENING,
    EMOTE_MIRA_STATE_RECOGNIZING,
    EMOTE_MIRA_STATE_THINKING,
    EMOTE_MIRA_STATE_SPEAKING,
    EMOTE_MIRA_STATE_ERROR,
} emote_mira_state_t;

esp_err_t emote_set_mira_state(emote_mira_state_t state);

#ifdef __cplusplus
}
#endif
