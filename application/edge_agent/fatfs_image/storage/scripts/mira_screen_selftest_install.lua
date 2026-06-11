local cap = require("capability")
local json = require("json")

local function call(name, payload)
    local ok, out, err = cap.call(name, payload, {
        source_cap = "mira_screen_selftest_install",
        max_output_bytes = 8192,
    })
    print(string.format("[mira_screen_install] %s ok=%s err=%s out=%s", name, tostring(ok), tostring(err), tostring(out)))
    return ok, out, err
end

call("lua_stop_async_job", {
    name = "mira_voice_gate.lua",
    wait_ms = 3000,
})

call("lua_stop_async_job", {
    name = "mira_screen_selftest",
    wait_ms = 3000,
})

call("delete_router_rule", { id = "mira_voice_gate_startup" })

local rule = {
    id = "mira_screen_selftest_startup",
    description = "Start Mira screen/touch/mic selftest after boot.",
    enabled = true,
    consume_on_match = false,
    match = {
        source_cap = "app_claw",
        event_type = "startup",
        event_key = "boot_completed",
        content_type = "trigger",
    },
    actions = {
        {
            type = "run_script",
            input = {
                path = "/fatfs/scripts/mira_screen_selftest.lua",
                async = true,
                args = {
                    channel = "web",
                    chat_id = "default",
                    button_pin = 0,
                    relay_url = "http://118.145.150.23/mira/turn",
                    record_ms = 3000,
                    upload_token = "",
                },
            },
        },
    },
}

local rule_json = json.encode(rule)
local ok = call("add_router_rule", { rule_json = rule_json })
if not ok then
    call("update_router_rule", { rule_json = rule_json })
end

call("lua_run_script_async", {
    path = "/fatfs/scripts/mira_screen_selftest.lua",
    name = "mira_screen_selftest",
    exclusive = "mira_screen_selftest",
    replace = true,
    timeout_ms = 0,
    log_bytes = 4096,
    args = {
        channel = "web",
        chat_id = "default",
        button_pin = 0,
        relay_url = "http://118.145.150.23/mira/turn",
        record_ms = 3000,
        upload_token = "",
    },
})

call("lua_list_async_jobs", { status = "running" })
