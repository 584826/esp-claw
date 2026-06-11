idf_component_register(
    SRCS
        "src/mira_voice.c"
        "src/volc_openspeech.c"
        "src/volc_tts_client.c"
        "src/volc_asr_client.c"
    INCLUDE_DIRS
        "include"
    REQUIRES
        app_claw
        esp_http_client
        esp_timer
        esp_websocket_client
        json
)

target_compile_options(${COMPONENT_LIB} PRIVATE -Wno-missing-field-initializers)
