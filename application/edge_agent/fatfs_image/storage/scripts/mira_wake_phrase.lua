local M = {}

local DEFAULT_WAKE_WORD = "你好米拉"

local function compact_text(text)
    local s = tostring(text or ""):lower()
    s = s:gsub("mira", "米拉")
    s = s:gsub("mi%s*ra", "米拉")
    s = s:gsub("[%s%p%c]", "")
    s = s:gsub("，", ""):gsub("。", ""):gsub("！", ""):gsub("？", "")
    s = s:gsub("、", ""):gsub("：", ""):gsub("；", ""):gsub("“", ""):gsub("”", "")
    return s
end

function M.normalize_text(text)
    return compact_text(text)
end

function M.matches_text(text, wake_word)
    local normalized = compact_text(text)
    local expected = compact_text(wake_word or DEFAULT_WAKE_WORD)
    return normalized:find(expected, 1, true) ~= nil
end

local Detector = {}
Detector.__index = Detector

local function event(kind, detector, now_ms)
    local duration = 0
    if detector.utterance_start_ms and detector.last_voice_ms then
        duration = detector.last_voice_ms - detector.utterance_start_ms
    end
    return {
        type = kind,
        at_ms = now_ms,
        pulses = detector.pulses,
        duration_ms = duration,
        rms_threshold = detector.min_rms,
        peak_threshold = detector.min_peak,
    }
end

local function reset_utterance(detector)
    detector.in_utterance = false
    detector.active_prev = false
    detector.utterance_start_ms = nil
    detector.last_voice_ms = nil
    detector.last_pulse_ms = nil
    detector.pulses = 0
end

function Detector:push(level, now_ms)
    now_ms = tonumber(now_ms) or 0
    level = level or {}

    local rms = tonumber(level.rms) or 0
    local peak = tonumber(level.peak) or 0
    local active = rms >= self.min_rms and peak >= self.min_peak

    if active then
        if not self.in_utterance then
            self.in_utterance = true
            self.utterance_start_ms = now_ms
            self.last_voice_ms = now_ms
            self.last_pulse_ms = now_ms
            self.pulses = 1
            self.active_prev = true
            return event("heard", self, now_ms)
        end

        self.last_voice_ms = now_ms
        local active_duration = (self.last_voice_ms or now_ms) - (self.utterance_start_ms or now_ms)
        if active_duration > self.max_duration_ms or self.pulses > self.max_pulses then
            local out = event("reject", self, now_ms)
            out.duration_ms = active_duration
            reset_utterance(self)
            return out
        end

        if not self.active_prev then
            local gap = now_ms - (self.last_pulse_ms or 0)
            if gap >= self.min_pulse_gap_ms then
                self.pulses = self.pulses + 1
                self.last_pulse_ms = now_ms
            end
        end
        self.active_prev = true
        return nil
    end

    if not self.in_utterance then
        self.active_prev = false
        return nil
    end

    self.active_prev = false
    local silence = now_ms - (self.last_voice_ms or now_ms)
    if silence < self.silence_ms then
        return nil
    end

    local result = "reject"
    local duration = (self.last_voice_ms or now_ms) - (self.utterance_start_ms or now_ms)
    if duration >= self.min_duration_ms
        and duration <= self.max_duration_ms
        and self.pulses >= self.min_pulses
        and self.pulses <= self.max_pulses then
        result = "wake"
    end

    local out = event(result, self, now_ms)
    out.duration_ms = duration
    reset_utterance(self)
    return out
end

function M.new_detector(opts)
    opts = opts or {}
    local detector = {
        min_rms = tonumber(opts.min_rms) or 900,
        min_peak = tonumber(opts.min_peak) or 2200,
        silence_ms = tonumber(opts.silence_ms) or 360,
        min_duration_ms = tonumber(opts.min_duration_ms) or 80,
        max_duration_ms = tonumber(opts.max_duration_ms) or 2200,
        min_pulses = tonumber(opts.min_pulses) or 1,
        max_pulses = tonumber(opts.max_pulses) or 5,
        min_pulse_gap_ms = tonumber(opts.min_pulse_gap_ms) or 110,
    }
    reset_utterance(detector)
    return setmetatable(detector, Detector)
end

return M
