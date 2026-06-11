# Mira ESP CLAW Handoff

This note captures the current user-specific ESP CLAW / Mira setup work. It is an agent handoff note, not product documentation. Do not commit secrets, tokens, passwords, or API keys here.

## Device

- Board: ESP CLAW on ESP32-S3.
- Serial port on the Mac: `/dev/cu.usbserial-110`.
- Current Wi-Fi network: `JH`.
- Board IP: `192.168.113.184`.
- Mac relay IP: `192.168.113.224`.
- Board AP also remains active: `esp-claw-165765` at `192.168.4.1`.
- Flash: 16 MB.
- PSRAM: 8 MB.

## Project Paths

- ESP CLAW repo: `/Users/quanguohua/Documents/Mira/esp-claw`.
- Edge app: `/Users/quanguohua/Documents/Mira/esp-claw/application/edge_agent`.
- Workbench scripts used during this session: `/Users/quanguohua/Documents/Codex/2026-06-03/new-chat`.
- ESP-IDF path: `/Users/quanguohua/esp/esp-idf-v5.5.4`.

## Runtime Configuration

The board startup rule `mira_screen_selftest_startup` starts:

```text
/fatfs/scripts/mira_screen_selftest.lua
```

with current important args:

```json
{
  "relay_url": "http://192.168.113.224:8787/mira/turn",
  "board_base_url": "http://192.168.113.184",
  "record_ms": 4000,
  "http_timeout_ms": 30000
}
```

The board HTTP allowlist must include the Mac relay host:

```text
192.168.31.68,192.168.113.224
```

Without `192.168.113.224`, the board records audio but fails to POST it to the relay with:

```text
host '192.168.113.224' is not in allowlist
```

## Local Voice Relay

Local relay file:

```text
/Users/quanguohua/Documents/Codex/2026-06-03/new-chat/mira_voice_relay.js
```

LaunchAgent:

```text
/Users/quanguohua/Library/LaunchAgents/com.mira.voice-relay.plist
```

Port:

```text
8787
```

Logs:

```text
/tmp/mira_voice_relay.log
/tmp/mira_voice_relay.err.log
```

The relay currently supports:

- `/health`
- `/mira/turn`
- `/mira/tts-test`
- `/audio/<file>`

Voice flow:

```text
Board wake word
-> board records WAV
-> relay fetches board WAV
-> Volcengine ASR
-> LLM
-> Volcengine V3 streaming TTS, MP3 output
-> board plays returned audio_url
```

The relay now ignores non-useful turns:

- ASR empty result: returns `silence: true`, no audio.
- Recognized text without clear question/command intent: returns `ignored: true`, no audio.

This prevents Mira from repeatedly saying "I did not hear clearly" when nobody is intentionally talking to it.

## Voice Status

Voice A-plan is working:

```text
"你好米拉"
-> screen enters MIRA AWAKE / MIRA TALKING
-> board records 4 seconds
-> relay receives request
-> ASR recognizes text
-> model replies
-> TTS creates MP3
-> board plays it
-> screen returns to standby
```

Known limitations:

- Wake word detection is heuristic, not a real wake-word ASR model.
- If the user speaks the wake word and question in one continuous sentence, the question may be partly missed. Preferred flow is:

```text
你好米拉
pause
question
```

- The current playback is not true low-latency streaming. It waits for an `audio_url` and then plays MP3. Future B/C stages can add stream-first playback.

## Wake Rule Tuning

`/fatfs/scripts/mira_wake_phrase.lua` was tuned for easier wake:

- Min duration: about 80 ms.
- Pulses: 1 to 5.
- Protection added so too-long active audio or too many pulses resets instead of getting stuck.

`mira_screen_selftest.lua` also lowers adaptive thresholds:

- RMS threshold based on roughly `base_rms * 2.2`.
- Peak threshold based on roughly `base_peak * 1.8`.
- Minimum RMS and peak still apply.

## Screen

Screen script:

```text
/fatfs/scripts/mira_screen_selftest.lua
```

Features currently included:

- Chinese display text.
- Status states: standby, heard voice, awake, talking.
- Mic level line.
- Wi-Fi connected/not connected line.
- BOOT button status switching.
- Touch status display, but current runtime logs say LCD touch support is disabled.

The screen script was paused during camera work and then restarted via:

```text
cap call lua_run_script_async {"path":"/fatfs/scripts/mira_screen_selftest.lua","name":"mira_screen_selftest","exclusive":"mira_screen_selftest","replace":true,"timeout_ms":0,"log_bytes":4096,"args":{"channel":"web","chat_id":"default","button_pin":0,"relay_url":"http://192.168.113.224:8787/mira/turn","board_base_url":"http://192.168.113.184","record_ms":4000,"http_timeout_ms":30000}}
```

## Audio

- USB microphone exists and works.
- USB speaker exists and works.
- GPIO 9 is occupied by I2S PDM TX and should not be used for other tasks.
- GPIO 10 was tested with a servo and moved slightly, so GPIO 10 PWM is usable.

## Camera

Camera is confirmed working through Lua.

Device:

```text
/dev/video40
```

Lua modules:

- `camera`
- `image`
- `board_manager`
- `storage`

Detected format:

```text
JPEG
```

Supported sizes:

```text
1280x720
800x480
640x480
480x320
480x854
```

Captured files on board:

```text
/fatfs/mira/camera.jpg
/fatfs/mira/camera_640x480.jpg
/fatfs/mira/camera_480x320.jpg
```

Downloaded copies in the Codex workbench:

```text
/Users/quanguohua/Documents/Codex/2026-06-03/new-chat/camera.jpg
/Users/quanguohua/Documents/Codex/2026-06-03/new-chat/camera_640x480.jpg
/Users/quanguohua/Documents/Codex/2026-06-03/new-chat/camera_480x320.jpg
```

Observed camera notes:

- `640x480` is a good default for model vision and small transfer size.
- `480x320` is useful for quick preview.
- Image direction is sideways/rotated relative to the physical scene.
- Strong light can overexpose the right side.

Camera helper script used in this session:

```text
/Users/quanguohua/Documents/Codex/2026-06-03/new-chat/mira_camera_capture.lua
```

It has also been uploaded to:

```text
/fatfs/scripts/mira_camera_capture.lua
```

Example run:

```text
lua --run --path /fatfs/scripts/mira_camera_capture.lua --timeout-ms 20000 --args-json {"width":640,"height":480,"filename":"camera_640x480.jpg"}
```

## Useful Board Commands

List Lua jobs:

```text
lua --jobs --status running
```

Stop Mira screen job:

```text
cap call lua_stop_async_job {"name":"mira_screen_selftest","wait_ms":3000}
```

Restart device:

```text
curl -X POST http://192.168.113.184/api/restart
```

Check status:

```text
curl http://192.168.113.184/api/status
```

List Mira files:

```text
curl 'http://192.168.113.184/api/files?path=%2Fmira'
```

Download latest camera capture:

```text
curl http://192.168.113.184/files/mira/camera_640x480.jpg -o camera_640x480.jpg
```

## Next Possible Steps

1. Add a screen button or voice command to take a picture.
2. Rotate or transform camera output for correct orientation.
3. Show a captured still on the LCD.
4. Send the captured image to a vision model.
5. Add a non-disruptive capture flow that does not interfere with the wake/voice loop.
6. Later voice performance work: upgrade from A-plan MP3 playback to B/C streaming playback.
