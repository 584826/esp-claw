local audio = require("audio")
local bm = require("board_manager")
local camera = require("camera")
local cap = require("capability")
local delay = require("delay")
local ep = require("event_publisher")
local image = require("image")
local json = require("json")
local lvgl = require("lvgl")
local storage = require("storage")
local system = require("system")
local wake = dofile("/fatfs/scripts/mira_wake_phrase.lua")

local ok_button, button = pcall(require, "button")
local ok_display, display = pcall(require, "display")

local a = type(args) == "table" and args or {}
local channel = a.channel or "web"
local chat_id = a.chat_id or "default"
local sample_ms = tonumber(a.sample_ms) or 80
local cooldown_ms = tonumber(a.cooldown_ms) or 6000
local min_rms = tonumber(a.min_rms) or 500
local min_peak = tonumber(a.min_peak) or 1200
local calibration_samples = tonumber(a.calibration_samples) or 25
local button_pin = tonumber(a.button_pin) or 0
local relay_url = a.relay_url or "http://192.168.113.224:8787/mira/turn"
local record_ms = tonumber(a.record_ms) or 3000
local http_timeout_ms = tonumber(a.http_timeout_ms) or 30000
local max_rms_threshold = tonumber(a.max_rms_threshold) or 4500
local max_peak_threshold = tonumber(a.max_peak_threshold) or 14000
local board_base_url = a.board_base_url or "http://192.168.113.184"
local upload_token = a.upload_token or ""
local camera_upload_url = a.camera_upload_url or (
    "http://118.145.150.23/api/device-camera/upload-direct-binary?childId=1&deviceId=1&subject=math&token=" ..
    upload_token
)
local camera_width = math.floor(tonumber(a.camera_width) or 640)
local camera_height = math.floor(tonumber(a.camera_height) or 480)
local photo_preview_hold_ms = tonumber(a.photo_preview_hold_ms) or 30000

local base64_alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local function base64_encode(data)
    local result = {}
    local len = #data
    local i = 1
    while i <= len do
        local b1 = data:byte(i) or 0
        local b2 = data:byte(i + 1) or 0
        local b3 = data:byte(i + 2) or 0
        local n = b1 * 65536 + b2 * 256 + b3
        local c1 = math.floor(n / 262144) % 64
        local c2 = math.floor(n / 4096) % 64
        local c3 = math.floor(n / 64) % 64
        local c4 = n % 64
        result[#result + 1] = base64_alphabet:sub(c1 + 1, c1 + 1)
        result[#result + 1] = base64_alphabet:sub(c2 + 1, c2 + 1)
        if i + 1 <= len then
            result[#result + 1] = base64_alphabet:sub(c3 + 1, c3 + 1)
        else
            result[#result + 1] = "="
        end
        if i + 2 <= len then
            result[#result + 1] = base64_alphabet:sub(c4 + 1, c4 + 1)
        else
            result[#result + 1] = "="
        end
        i = i + 3
    end
    return table.concat(result)
end

local function read_file_base64(path)
    local raw = storage.read_file(path)
    if raw and #raw > 0 then
        return base64_encode(raw)
    end
    return nil
end

local input
local analyzer
local lvgl_ready = false
local touch_registered = false
local boot_button

local title_label
local status_label
local detail_label
local level_label
local wifi_label
local touch_label
local button_label
local mode_button
local init_screen
local busy = false
local camera_busy = false

local status_index = 1
local status_names = {
    {
        cn = "米拉待机",
        en = "MIRA STANDBY",
        color = "#2563eb",
        detail = "等待唤醒词：你好米拉",
    },
    {
        cn = "已听到声音",
        en = "VOICE HEARD",
        color = "#059669",
        detail = "正在确认是不是：你好米拉",
    },
    {
        cn = "你好米拉",
        en = "MIRA AWAKE",
        color = "#d97706",
        detail = "已唤醒，准备进入对话",
    },
    {
        cn = "对话中",
        en = "MIRA TALKING",
        color = "#7c3aed",
        detail = "正在识别和回复",
    },
}

local function send_web_message(message)
    print("[mira_screen] web message suppressed: " .. tostring(message))
end

local function set_label(label, text)
    if label then
        pcall(function()
            label:set_text(text)
        end)
    end
end

local function set_label_color(label, color)
    if label then
        pcall(function()
            label:set_style({ text_color = color })
        end)
    end
end

local function refresh_wifi_label()
    local ok_ip, ip = pcall(system.ip)
    if ok_ip and ip and ip ~= "" then
        set_label(wifi_label, "WiFi: 已连接")
        set_label_color(wifi_label, "#86efac")
    else
        set_label(wifi_label, "WiFi: 未连接")
        set_label_color(wifi_label, "#fca5a5")
    end
end

local function apply_status(index, reason)
    status_index = index
    local s = status_names[status_index]
    set_label(status_label, s.cn .. "\n" .. s.en)
    set_label(detail_label, s.detail .. (reason and ("\n" .. reason) or ""))
    if mode_button then
        pcall(function()
            mode_button:set_style({ bg_color = s.color })
            mode_button:set_text("状态")
        end)
    end
    print("[mira_screen] status=" .. s.en .. " reason=" .. tostring(reason))
end

local function next_status(reason)
    local next_index = status_index + 1
    if next_index > #status_names then
        next_index = 1
    end
    apply_status(next_index, reason)
end

local function publish_wake_event(level, rms_threshold, peak_threshold, wake_event)
    local s = status_names[status_index]
    local text = string.format(
        "%s。我听到了唤醒词「你好米拉」，可以继续对话了。rms=%d peak=%d pulses=%d",
        s.cn,
        level.rms,
        level.peak,
        wake_event and wake_event.pulses or 0
    )
    send_web_message(text)
    ep.publish({
        source_cap = "mira_screen_selftest",
        event_type = "message",
        event_key = "text",
        source_channel = channel,
        target_channel = channel,
        chat_id = chat_id,
        content_type = "text",
        text = "你好米拉",
        session_policy = "chat",
        payload = {
            wake_word = "你好米拉",
            wake_event = "wake_word",
            display_text = text,
            rms = level.rms,
            peak = level.peak,
            rms_threshold = rms_threshold,
            peak_threshold = peak_threshold,
            pulses = wake_event and wake_event.pulses or nil,
            duration_ms = wake_event and wake_event.duration_ms or nil,
        },
    })
end

local function http_body(out)
    local s = tostring(out or "")
    local body = s:match("\n(.*)$")
    return body or ""
end

local function http_status(out)
    return tonumber(tostring(out or ""):match("^HTTP%s+(%d+)")) or 0
end

local function ensure_mira_dir()
    local dir = storage.join_path(storage.get_root_dir(), "mira")
    pcall(storage.mkdir, dir)
    return dir
end

local function is_photo_intent(text)
    local s = tostring(text or "")
    return s:find("拍照", 1, true) ~= nil
        or s:find("拍张照片", 1, true) ~= nil
        or s:find("拍一张照片", 1, true) ~= nil
        or s:find("拍个照片", 1, true) ~= nil
        or s:find("拍一下", 1, true) ~= nil
end

local function leave_lvgl_for_preview()
    if touch_registered then
        pcall(lvgl.indev_unregister, "touch")
        touch_registered = false
    end
    if lvgl_ready then
        pcall(lvgl.deinit)
        lvgl_ready = false
    end
end

local function draw_photo_preview(frame, caption, hold_ms)
    if not ok_display or not display then
        return
    end

    local panel_handle, io_handle, width, height, panel_if =
        bm.get_display_lcd_params("display_lcd")
    if not panel_handle then
        print("[mira_camera] display_lcd not available: " .. tostring(io_handle))
        return
    end

    local display_ready = false
    local ok, err = pcall(function()
        leave_lvgl_for_preview()
        display.init(panel_handle, io_handle, width, height, panel_if)
        display_ready = true
        display.begin_frame({ clear = true, color = "black" })
        display.draw_image(0, 0, frame, {
            mode = "fit",
            width = display.width,
            height = display.height,
        })
        display.fill_rect(0, 0, display.width, 38, { r = 8, g = 16, b = 32, a = 220 })
        display.draw_text_aligned(0, 0, display.width, 38, caption or "PHOTO", {
            color = "white",
            font_size = 16,
            align = "center",
            valign = "middle",
        })
        display.present()
        display.end_frame()
        if hold_ms and hold_ms > 0 then
            delay.delay_ms(hold_ms)
        end
    end)

    if not ok then
        print("[mira_camera] draw preview failed: " .. tostring(err))
    end
    if display_ready then
        pcall(display.end_frame)
        pcall(display.deinit)
    end
    local ok_reinit, reinit_err = pcall(init_screen)
    if not ok_reinit then
        print("[mira_camera] lvgl reinit failed: " .. tostring(reinit_err))
    end
end

local function upload_camera_file(path)
    local ok_http, out, http_err = cap.call("http_request", {
        url = camera_upload_url,
        method = "POST",
        headers = {
            ["Content-Type"] = "image/jpeg",
        },
        body_path = path,
        timeout_ms = 60000,
        max_body_bytes = 8192,
    }, {
        source_cap = "mira_camera_upload",
        max_output_bytes = 8192,
    })

    if not ok_http then
        error("upload failed: " .. tostring(http_err) .. " " .. tostring(out))
    end
    local status = http_status(out)
    if status < 200 or status >= 300 then
        error("upload http status " .. tostring(status) .. ": " .. http_body(out))
    end
    local data = json.decode(http_body(out) or "{}")
    if not data.ok then
        error(data.message or data.error or "upload response not ok")
    end
    return data
end

local function trigger_camera_capture(source)
    if camera_busy then
        apply_status(1, "正在拍照上传，请稍等")
        return
    end
    camera_busy = true

    local ok, err = xpcall(function()
        apply_status(4, (source or "BOOT") .. " 触发拍摄中")
        lvgl.process_events(30)

        local paths, path_err = bm.get_camera_paths()
        if not paths then
            error("get_camera_paths failed: " .. tostring(path_err))
        end

        local opened = false
        local open_ok, open_err = pcall(camera.open, paths.dev_path, {
            width = camera_width,
            height = camera_height,
            format = { "JPEG", "MJPG", "YUYV", "UYVY" },
            nearest = true,
        })
        if not open_ok then
            open_ok, open_err = pcall(camera.open, paths.dev_path)
        end
        if not open_ok then
            error("camera.open failed: " .. tostring(open_err))
        end
        opened = true

        pcall(camera.flush)
        for _ = 1, 2 do
            local skip <close> = camera.get_frame(3000)
        end

        local path = storage.join_path(ensure_mira_dir(), "homework_last.jpg")
        do
            local frame <close> = camera.get_frame(5000)
            image.save_file(path, frame)
            local saved = assert(storage.stat(path))
            print("[mira_camera] saved " .. tostring(path) .. " bytes=" .. tostring(saved.size))
        end

        if opened then
            pcall(camera.close)
            opened = false
        end

        local preview_frame <close> = image.load_file(path)
        draw_photo_preview(preview_frame, "PHOTO CAPTURED / UPLOADING", 300)
        apply_status(4, "照片已拍摄，正在上传服务器")
        lvgl.process_events(30)

        local data = upload_camera_file(path)
        if data.deleteLocalPhoto then
            pcall(storage.remove, path)
            print("[mira_camera] local photo removed after upload")
        end

        draw_photo_preview(preview_frame, "UPLOAD DONE", photo_preview_hold_ms)
        apply_status(1, "上传完成，网页会自动显示照片")
        print("[mira_camera] upload done photoUrl=" .. tostring(data.photoUrl))
    end, debug.traceback)

    if not ok then
        print("[mira_camera] capture failed: " .. tostring(err))
        apply_status(1, "拍照上传失败：" .. tostring(err):sub(1, 90))
        pcall(camera.close)
    end
    camera_busy = false
end

local function do_voice_turn()
    if busy then
        return
    end
    busy = true

    local ok, err = xpcall(function()
        print("[mira_screen] voice_turn start")
        apply_status(4, "请开始说话，我会录几秒")
        lvgl.process_events(20)

        if analyzer then
            print("[mira_screen] analyzer close before record")
            analyzer:close()
            analyzer = nil
        end

        local dir = storage.join_path(storage.get_root_dir(), "mira")
        pcall(storage.mkdir, dir)
        local rec_path = storage.join_path(dir, "last_turn.wav")
        print("[mira_screen] record start path=" .. tostring(rec_path) .. " duration_ms=" .. tostring(record_ms))
        local recorder = assert(audio.recorder({ input = input }))
        local rec_info = assert(recorder:record(rec_path, {
            duration_ms = record_ms,
            sample_rate = 16000,
            channels = 1,
            bits = 16,
        }))
        recorder:close()
        print("[mira_screen] record done duration_ms=" .. tostring(rec_info.duration_ms) .. " bytes=" .. tostring(rec_info.bytes))

        apply_status(4, "正在发送给米拉服务")
        lvgl.process_events(20)

        local payload = json.encode({
            audio_base64 = read_file_base64(rec_path),
            audio_url = board_base_url .. "/files/mira/last_turn.wav",
            format = "wav",
            duration_ms = rec_info.duration_ms or record_ms,
            chat_id = chat_id,
        })

        print("[mira_screen] relay request start url=" .. tostring(relay_url))
        local ok_http, out, http_err = cap.call("http_request", {
            url = relay_url,
            method = "POST",
            headers = {
                ["Content-Type"] = "application/json",
            },
            body = payload,
            timeout_ms = http_timeout_ms,
            max_body_bytes = 65535,
        }, {
            source_cap = "mira_screen_selftest",
            max_output_bytes = 65535,
        })
        print("[mira_screen] relay request done ok=" .. tostring(ok_http) .. " err=" .. tostring(http_err))
        if not ok_http then
            error("voice relay failed: " .. tostring(http_err) .. " " .. tostring(out))
        end

        local body = http_body(out)
        print("[mira_screen] relay body bytes=" .. tostring(#body))
        local data = assert(json.decode(body))
        if not data.ok then
            error(data.error or "voice relay returned error")
        end
        if data.silence then
            print("[mira_screen] silence ignored")
            apply_status(1, "没有检测到说话，继续等待：你好米拉")
            return
        end
        if data.ignored then
            print("[mira_screen] transcript ignored reason=" .. tostring(data.reason) .. " text=" .. tostring(data.transcript))
            apply_status(1, "继续等待：你好米拉")
            return
        end

        local shown = data.transcript and data.transcript ~= "" and ("你说：" .. data.transcript) or "没有听清"
        if is_photo_intent(data.transcript) then
            apply_status(4, "听到拍照指令，准备拍摄")
            trigger_camera_capture("语音")
            return
        end
        apply_status(4, shown)
        send_web_message("你说：" .. tostring(data.transcript or "") .. "\n米拉：" .. tostring(data.reply_text or ""))

        if data.audio_url and data.audio_url ~= "" then
            print("[mira_screen] playback start url=" .. tostring(data.audio_url))
            local out_codec, out_rate, out_channels, out_bits = bm.get_audio_codec_output_params("audio_dac")
            if not out_codec then
                error("audio output audio_dac not available: " .. tostring(out_rate))
            end
            local output = assert(audio.new_output({ out_codec, out_rate, out_channels, out_bits, volume = 82 }))
            local player = assert(audio.player({ output = output }))
            player:play(data.audio_url, { wait = true })
            player:close()
            output:close()
            print("[mira_screen] playback done")
        end

        apply_status(1, "回复完成，继续等待：你好米拉")
        print("[mira_screen] voice_turn done")
    end, debug.traceback)

    if not analyzer and input then
        local reopen_ok, reopen_err = pcall(function()
            analyzer = assert(audio.analyzer({ input = input }))
        end)
        if not reopen_ok then
            print("[mira_screen] analyzer reopen failed: " .. tostring(reopen_err))
        end
    end

    if not ok then
        print("[mira_screen] voice turn failed: " .. tostring(err))
        apply_status(1, "对话失败，请再说「你好米拉」")
    end
    busy = false
end

function init_screen()
    local panel_handle, io_handle, width, height, panel_if =
        bm.get_display_lcd_params("display_lcd")
    if not panel_handle then
        error("display_lcd not available: " .. tostring(io_handle))
    end

    lvgl.init(panel_handle, io_handle, width, height, panel_if, {
        buffer_lines = 20,
        tick_ms = 5,
        task_period_ms = 10,
    })
    lvgl_ready = true

    local touch_handle, touch_err = bm.get_lcd_touch_handle("lcd_touch")
    if touch_handle then
        local registered = lvgl.indev_register("touch", touch_handle)
        touch_registered = registered == true
        print("[mira_screen] touch registered=" .. tostring(touch_registered))
    else
        print("[mira_screen] no touch handle: " .. tostring(touch_err))
    end

    local scr = lvgl.create_screen()
    scr:set_style({ bg_color = "#0b1020", pad = 12 })

    title_label = lvgl.label(scr, {
        text = "米拉",
        align = "top_mid",
        y = 10,
        text_color = "#f8fafc",
    })

    status_label = lvgl.label(scr, {
        text = "",
        align = "center",
        y = -34,
        text_color = "#ffffff",
    })

    detail_label = lvgl.label(scr, {
        text = "",
        align = "center",
        y = 42,
        text_color = "#cbd5e1",
    })

    level_label = lvgl.label(scr, {
        text = "mic rms=- peak=-",
        align = "bottom_left",
        x = 4,
        y = -8,
        text_color = "#94a3b8",
    })

    wifi_label = lvgl.label(scr, {
        text = "WiFi: 检测中",
        align = "bottom_left",
        x = 4,
        y = -26,
        text_color = "#facc15",
    })

    touch_label = lvgl.label(scr, {
        text = touch_registered and "touch: ready" or "touch: not found",
        align = "bottom_right",
        x = -4,
        y = -26,
        text_color = touch_registered and "#86efac" or "#fca5a5",
    })

    button_label = lvgl.label(scr, {
        text = "BOOT: 状态切换",
        align = "bottom_right",
        x = -4,
        y = -8,
        text_color = "#94a3b8",
    })

    mode_button = lvgl.button(scr, {
        text = "状态",
        align = "top_right",
        x = -4,
        y = 8,
        w = 82,
        h = 38,
        radius = 6,
        bg_color = "#2563eb",
        text_color = "#ffffff",
    })
    mode_button:on("clicked", function()
        next_status("changed by touch button")
    end)

    scr:on("pressed", function()
        set_label(touch_label, "touch: pressed")
    end)

    scr:load()
    refresh_wifi_label()
    apply_status(1, "screen is alive")
end

local function init_boot_button()
    if not ok_button or not button then
        print("[mira_screen] button module unavailable")
        return
    end

    local h, err = button.new(button_pin, 0)
    if not h then
        print("[mira_screen] BOOT button unavailable: " .. tostring(err))
        return
    end

    boot_button = h
    button.on(boot_button, "single_click", function()
        print("[mira_screen] BOOT single_click voice_turn")
        do_voice_turn()
    end)
    button.on(boot_button, "double_click", function()
        print("[mira_camera] BOOT double_click")
        trigger_camera_capture("BOOT")
    end)
    button.on(boot_button, "long_press_start", function()
        apply_status(1, "reset by long BOOT press")
    end)
    print("[mira_screen] BOOT button ready on GPIO" .. tostring(button_pin))
end

local function cleanup()
    if boot_button and ok_button and button then
        pcall(button.off, boot_button)
        pcall(button.close, boot_button)
        boot_button = nil
    end
    if touch_registered then
        pcall(lvgl.indev_unregister, "touch")
        touch_registered = false
    end
    if lvgl_ready then
        pcall(lvgl.deinit)
        lvgl_ready = false
    end
    if analyzer then
        pcall(function() analyzer:close() end)
        analyzer = nil
    end
    if input then
        pcall(function() input:close() end)
        input = nil
    end
end

local ok, err = xpcall(function()
    init_screen()
    init_boot_button()

    local codec, rate, channels, bits = bm.get_audio_codec_input_params("audio_adc")
    if not codec then
        error("audio input audio_adc not available: " .. tostring(rate))
    end
    input = assert(audio.new_input({ codec, rate, channels, bits, volume = 80 }))
    analyzer = assert(audio.analyzer({ input = input }))

    print(string.format("[mira_screen] mic=%dHz/%dch/%dbit calibrating", rate, channels, bits))
    set_label(detail_label, "正在校准板子麦克风...")

    local rms_samples = {}
    local peak_samples = {}
    for _ = 1, calibration_samples do
        lvgl.process_events(10)
        if boot_button and ok_button and button then
            pcall(button.dispatch)
        end
        local level = assert(analyzer:read_level({ duration_ms = sample_ms }))
        rms_samples[#rms_samples + 1] = level.rms
        peak_samples[#peak_samples + 1] = level.peak
        set_label(level_label, string.format("mic rms=%d peak=%d", level.rms, level.peak))
    end

    table.sort(rms_samples)
    table.sort(peak_samples)
    local stable_index = math.max(1, math.floor(#rms_samples * 0.70))
    local base_rms = rms_samples[stable_index] or 0
    local base_peak = peak_samples[stable_index] or 0
    local rms_threshold = math.min(max_rms_threshold, math.max(min_rms, math.floor(base_rms * 2.2)))
    local peak_threshold = math.min(max_peak_threshold, math.max(min_peak, math.floor(base_peak * 1.8)))
    print(string.format(
        "[mira_screen] listening rms>=%d peak>=%d baseline_rms=%d baseline_peak=%d",
        rms_threshold,
        peak_threshold,
        base_rms,
        base_peak
    ))
    apply_status(1, string.format("mic ready rms>=%d peak>=%d", rms_threshold, peak_threshold))
    send_web_message("米拉唤醒词监听已启动。现在只等待「你好米拉」，不会再因为普通声音直接进入对话。")

    local last_trigger = 0
    local awake_until_ms = 0
    local awake_hold_ms = tonumber(a.awake_hold_ms) or 8000
    local elapsed_ms = 0
    local last_wifi_refresh_ms = -2000
    local detector = wake.new_detector({
        min_rms = rms_threshold,
        min_peak = peak_threshold,
        silence_ms = tonumber(a.silence_ms) or 360,
        min_duration_ms = tonumber(a.min_duration_ms) or 80,
        max_duration_ms = tonumber(a.max_duration_ms) or 2200,
        min_pulses = tonumber(a.min_pulses) or 1,
        max_pulses = tonumber(a.max_pulses) or 5,
        min_pulse_gap_ms = tonumber(a.min_pulse_gap_ms) or 110,
    })

    while true do
        lvgl.process_events(20)
        if boot_button and ok_button and button then
            pcall(button.dispatch)
        end

        local level = assert(analyzer:read_level({ duration_ms = sample_ms }))
        elapsed_ms = elapsed_ms + sample_ms
        set_label(level_label, string.format("mic rms=%d peak=%d", level.rms, level.peak))
        if elapsed_ms - last_wifi_refresh_ms >= 2000 then
            refresh_wifi_label()
            last_wifi_refresh_ms = elapsed_ms
        end

        local wake_event = detector:push(level, elapsed_ms)
        if wake_event and elapsed_ms < awake_until_ms then
            -- Keep the awake state visible while the user starts speaking.
        elseif wake_event and wake_event.type == "heard" then
            apply_status(2, string.format("voice rms=%d peak=%d", level.rms, level.peak))
        elseif wake_event and wake_event.type == "reject" then
            apply_status(1, string.format("未匹配：pulses=%d duration=%dms", wake_event.pulses, wake_event.duration_ms))
        elseif wake_event and wake_event.type == "wake" and (elapsed_ms - last_trigger) >= cooldown_ms then
            last_trigger = elapsed_ms
            awake_until_ms = elapsed_ms + awake_hold_ms
            apply_status(3, string.format("pulses=%d duration=%dms\n语音链路准备中", wake_event.pulses, wake_event.duration_ms))
            lvgl.process_events(20)
            print("[mira_screen] wake matched, starting voice_turn")
            do_voice_turn()
        end
    end
end, debug.traceback)

cleanup()
if not ok then
    error(err)
end
