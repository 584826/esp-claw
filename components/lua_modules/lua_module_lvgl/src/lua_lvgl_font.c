/*
 * SPDX-FileCopyrightText: 2026 Espressif Systems (Shanghai) CO LTD
 *
 * SPDX-License-Identifier: Apache-2.0
 */
#include "lua_lvgl_private.h"

#if LV_USE_TINY_TTF
extern const uint8_t _binary_mira_cn_ttf_start[] asm("_binary_mira_cn_ttf_start");
extern const uint8_t _binary_mira_cn_ttf_end[] asm("_binary_mira_cn_ttf_end");
#endif

static const char *TAG = "lua_lvgl_font";

esp_err_t lua_lvgl_fonts_init_locked(void)
{
#if LV_USE_TINY_TTF
    const void *font_data = _binary_mira_cn_ttf_start;
    size_t font_size = (size_t)(_binary_mira_cn_ttf_end - _binary_mira_cn_ttf_start);

    if (!s_lvgl.font_cn_22) {
        s_lvgl.font_cn_22 = lv_tiny_ttf_create_data_ex(font_data,
                                                       font_size,
                                                       22,
                                                       LV_FONT_KERNING_NORMAL,
                                                       128);
        if (!s_lvgl.font_cn_22) {
            ESP_LOGE(TAG, "failed to create mira_cn 22px font");
            return ESP_ERR_NO_MEM;
        }
    }

    if (!s_lvgl.font_cn_28) {
        s_lvgl.font_cn_28 = lv_tiny_ttf_create_data_ex(font_data,
                                                       font_size,
                                                       28,
                                                       LV_FONT_KERNING_NORMAL,
                                                       128);
        if (!s_lvgl.font_cn_28) {
            ESP_LOGE(TAG, "failed to create mira_cn 28px font");
            return ESP_ERR_NO_MEM;
        }
    }

    ESP_LOGI(TAG, "Mira Chinese fonts ready: 22px=%p 28px=%p size=%u",
             s_lvgl.font_cn_22,
             s_lvgl.font_cn_28,
             (unsigned)font_size);
    return ESP_OK;
#else
    ESP_LOGW(TAG, "LV_USE_TINY_TTF is disabled; Chinese TTF font unavailable");
    return ESP_ERR_NOT_SUPPORTED;
#endif
}

void lua_lvgl_fonts_deinit_locked(void)
{
#if LV_USE_TINY_TTF
    if (s_lvgl.font_cn_22) {
        lv_tiny_ttf_destroy(s_lvgl.font_cn_22);
        s_lvgl.font_cn_22 = NULL;
    }
    if (s_lvgl.font_cn_28) {
        lv_tiny_ttf_destroy(s_lvgl.font_cn_28);
        s_lvgl.font_cn_28 = NULL;
    }
#endif
}

const lv_font_t *lua_lvgl_resolve_font_locked(const char *name)
{
    if (!name || !name[0] ||
            strcmp(name, "mira_cn") == 0 ||
            strcmp(name, "mira_cn_22") == 0 ||
            strcmp(name, "cn") == 0 ||
            strcmp(name, "default") == 0) {
        return s_lvgl.font_cn_22 ? s_lvgl.font_cn_22 : lv_font_get_default();
    }

    if (strcmp(name, "mira_cn_28") == 0 ||
            strcmp(name, "cn_28") == 0 ||
            strcmp(name, "title") == 0) {
        return s_lvgl.font_cn_28 ? s_lvgl.font_cn_28 : lv_font_get_default();
    }

    return NULL;
}

void lua_lvgl_apply_default_font_locked(lv_obj_t *obj)
{
    if (obj && s_lvgl.font_cn_22) {
        lv_obj_set_style_text_font(obj, s_lvgl.font_cn_22, 0);
    }
}

void lua_lvgl_apply_font_option_locked(lua_State *L, int index, lv_obj_t *obj)
{
    const lv_font_t *font = NULL;
    const char *name = NULL;

    if (!lua_lvgl_opt_table(L, index)) {
        return;
    }

    lua_getfield(L, index, "font");
    if (!lua_isnil(L, -1)) {
        name = luaL_checkstring(L, -1);
    }
    lua_pop(L, 1);

    if (!name) {
        lua_getfield(L, index, "text_font");
        if (!lua_isnil(L, -1)) {
            name = luaL_checkstring(L, -1);
        }
        lua_pop(L, 1);
    }

    if (!name) {
        return;
    }

    font = lua_lvgl_resolve_font_locked(name);
    if (!font) {
        luaL_error(L, "lvgl font must be mira_cn, mira_cn_22, mira_cn_28, cn, cn_28, title, or default");
    }
    lv_obj_set_style_text_font(obj, font, 0);
}
