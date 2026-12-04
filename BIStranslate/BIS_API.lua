-- BIS_API.lua
-- Handles DLL communication via BIS_DLL interface
-- Async translation requests, polling, and provider configuration for BIS.

BIS_API = {}

-- Internal state
local pendingRequests = {}
local dllAvailable = false
local requestCounter = 0
local pollFrame = nil
local activePendingCount = 0
local lastError = nil

-- Alias: WoW's native function, repurposed as DLL IPC bridge
BIS_DLL = UnitXP

-- Session cache hit tracking for diagnostics only
local sessionCacheHits = 0
local sessionCacheChars = 0

-- Constants
local POLL_INTERVAL = 0.1
local REQUEST_TIMEOUT = 30

-- ============================================================================
-- LUA 5.0 COMPATIBILITY
-- ============================================================================
local function strsplit(delimiter, text, limit)
    if not text then return nil end
    if not delimiter or delimiter == "" then return text end

    local result = {}
    local count = 0
    local start = 1
    local delimStart, delimEnd = string.find(text, delimiter, start, true)

    while delimStart do
        count = count + 1
        if limit and count >= limit then
            break
        end
        table.insert(result, string.sub(text, start, delimStart - 1))
        start = delimEnd + 1
        delimStart, delimEnd = string.find(text, delimiter, start, true)
    end

    table.insert(result, string.sub(text, start))
    return unpack(result)
end

local function trim(text)
    if not text then return "" end
    text = string.gsub(text, "^%s+", "")
    text = string.gsub(text, "%s+$", "")
    return text
end

-- Minimal JSON string/value reader for the fixed DLL response shapes.
local function JsonUnescape(value)
    if not value then return "" end

    local result = ""
    local i = 1
    while i <= string.len(value) do
        local ch = string.sub(value, i, i)
        if ch == "\\" and i < string.len(value) then
            local nextCh = string.sub(value, i + 1, i + 1)
            if nextCh == "\"" then result = result .. "\""
            elseif nextCh == "\\" then result = result .. "\\"
            elseif nextCh == "/" then result = result .. "/"
            elseif nextCh == "n" then result = result .. "\n"
            elseif nextCh == "r" then result = result .. "\r"
            elseif nextCh == "t" then result = result .. "\t"
            elseif nextCh == "b" then result = result .. "\b"
            elseif nextCh == "f" then result = result .. "\f"
            elseif nextCh == "u" and i + 5 <= string.len(value) then
                -- DLL emits UTF-8 directly for normal text; keep uncommon escapes readable.
                result = result .. "?"
                i = i + 4
            else
                result = result .. nextCh
            end
            i = i + 2
        else
            result = result .. ch
            i = i + 1
        end
    end

    return result
end

local function JsonGetRaw(jsonText, key)
    if not jsonText or not key then return nil end

    local search = "\"" .. key .. "\""
    local keyStart, keyEnd = string.find(jsonText, search, 1, true)
    if not keyStart then return nil end

    local colon = string.find(jsonText, ":", keyEnd + 1, true)
    if not colon then return nil end

    local start = colon + 1
    while start <= string.len(jsonText) do
        local ch = string.sub(jsonText, start, start)
        if ch ~= " " and ch ~= "\t" and ch ~= "\n" and ch ~= "\r" then
            break
        end
        start = start + 1
    end

    if string.sub(jsonText, start, start) == "\"" then
        local pos = start + 1
        while pos <= string.len(jsonText) do
            local ch = string.sub(jsonText, pos, pos)
            if ch == "\\" then
                pos = pos + 2
            elseif ch == "\"" then
                return string.sub(jsonText, start + 1, pos - 1), true
            else
                pos = pos + 1
            end
        end
        return nil
    end

    local finish = start
    while finish <= string.len(jsonText) do
        local ch = string.sub(jsonText, finish, finish)
        if ch == "," or ch == "}" then
            break
        end
        finish = finish + 1
    end

    return trim(string.sub(jsonText, start, finish - 1)), false
end

local function JsonGetString(jsonText, key)
    local raw, quoted = JsonGetRaw(jsonText, key)
    if raw == nil then return nil end
    if quoted then
        return JsonUnescape(raw)
    end
    if raw == "null" then return nil end
    return raw
end

local function JsonGetBool(jsonText, key)
    local raw = JsonGetRaw(jsonText, key)
    return raw == "true"
end

local function JsonGetNumber(jsonText, key)
    local raw = JsonGetRaw(jsonText, key)
    if raw then return tonumber(raw) end
    return nil
end

local function ParseBridgeResult(result)
    if result == "ok" then
        return true, nil
    end
    if result and string.find(result, "error|", 1, true) == 1 then
        return false, string.sub(result, 7)
    end
    return true, nil
end

-- ============================================================================
-- DLL STATUS FUNCTIONS
-- ============================================================================
function BIS_API.CheckDLL()
    if BIS_DLL then
        local success, result = pcall(function()
            return BIS_DLL("BIS", "ping")
        end)
        if success and result == "pong" then
            dllAvailable = true
            return true
        end
    end
    dllAvailable = false
    return false
end

function BIS_API.IsAvailable()
    return dllAvailable
end

function BIS_API.GetLastError()
    if dllAvailable and BIS_DLL then
        local success, result = pcall(function()
            return BIS_DLL("BIS", "last_error")
        end)
        if success and result and result ~= "" then
            lastError = result
        end
    end
    return lastError
end

function BIS_API.GetProviderStatus()
    local status = {
        provider = "openai",
        configured = false,
        ready = false,
        endpoint = "",
        lastHttpStatus = 0,
    }

    if not dllAvailable or not BIS_DLL then
        return status
    end

    local success, result = pcall(function()
        return BIS_DLL("BIS", "provider_status")
    end)

    if success and result and result ~= "" then
        status.provider = JsonGetString(result, "provider") or status.provider
        status.configured = JsonGetBool(result, "configured")
        status.ready = JsonGetBool(result, "ready")
        status.endpoint = JsonGetString(result, "endpoint") or ""
        status.lastHttpStatus = JsonGetNumber(result, "lastHttpStatus") or 0
    end

    return status
end

-- ============================================================================
-- PROVIDER SELECTION
-- Two providers only: "openai" (any OpenAI-compatible HTTP endpoint)
-- and "volc" (Volcengine machine translation, AK/SK signed).
-- ============================================================================
local PROVIDERS = { "openai", "volc" }

function BIS_API.GetProvider()
    local p = BISDB and BISDB.provider or "openai"
    if p ~= "volc" then p = "openai" end
    return p
end

function BIS_API.SetProvider(name)
    if name ~= "volc" then name = "openai" end
    if BISDB then BISDB.provider = name end
    return name
end

function BIS_API.GetProviderList()
    return PROVIDERS
end

function BIS_API.GetProviderLabel(name)
    name = name or BIS_API.GetProvider()
    if name == "volc" then
        return BISTL("Volcengine MT")
    end
    return BISTL("OpenAI-Compatible")
end

-- First run: pick Volcengine when AK/SK are present, otherwise OpenAI-compatible.
-- Runs once and remembers the choice in BISDB.providerAuto, so switching the
-- provider by hand later is never overridden.
function BIS_API.AutoSelectProvider()
    if not BISDB then return "openai" end

    if BISDB.providerAuto then
        return BIS_API.GetProvider()
    end

    local volcReady = BISDB.volcAccessKey and BISDB.volcAccessKey ~= ""
        and BISDB.volcSecretKey and BISDB.volcSecretKey ~= ""
    local openaiReady = BISDB.openaiApiKey and BISDB.openaiApiKey ~= ""
        and BISDB.openaiApiKey ~= "test"

    if volcReady and not openaiReady then
        BISDB.provider = "volc"
    else
        BISDB.provider = "openai"
    end
    BISDB.providerAuto = true
    return BISDB.provider
end

-- ============================================================================
-- PROVIDER CONFIGURATION
-- ============================================================================
function BIS_API.ConfigureVolcMt(ak, sk, region, codePage)
    if not dllAvailable then
        return false, "DLL not available"
    end

    local success, result = pcall(function()
        return BIS_DLL("BIS", "configure_volc",
            ak or "",
            sk or "",
            region or "cn-north-1",
            tostring(codePage or "utf-8"))
    end)

    if not success then
        lastError = tostring(result)
        return false, lastError
    end

    local ok, err = ParseBridgeResult(result)
    lastError = err
    return ok, err
end

function BIS_API.ConfigureOpenAICompatible(endpoint, apiKey, model, temperature)
    if not dllAvailable then
        return false, "DLL not available"
    end

    local success, result = pcall(function()
        return BIS_DLL("BIS", "configure_openai",
            endpoint or "http://localhost:11434/v1/chat/completions",
            apiKey or "",
            model or "translategemma",
            tostring(temperature or 0))
    end)

    if not success then
        lastError = tostring(result)
        return false, lastError
    end

    local ok, err = ParseBridgeResult(result)
    lastError = err
    return ok, err
end

function BIS_API.HasSavedProviderConfig(provider)
    if not BISDB then return false end
    provider = provider or BIS_API.GetProvider()

    if provider == "volc" then
        return BISDB.volcAccessKey and BISDB.volcAccessKey ~= ""
           and BISDB.volcSecretKey and BISDB.volcSecretKey ~= ""
    end

    return BISDB.openaiApiKey and BISDB.openaiApiKey ~= ""
end

function BIS_API.ConfigureFromSaved(force)
    if not dllAvailable then
        return false, "DLL not available"
    end
    if not BISDB then
        return false, "settings not loaded"
    end

    local provider = BIS_API.AutoSelectProvider()

    if not force and not BIS_API.HasSavedProviderConfig(provider) then
        return true, nil
    end

    if provider == "volc" then
        return BIS_API.ConfigureVolcMt(
            BISDB.volcAccessKey or "",
            BISDB.volcSecretKey or "",
            BISDB.volcRegion or "cn-north-1",
            BISDB.volcCodePage or "utf-8")
    end

    return BIS_API.ConfigureOpenAICompatible(
        BISDB.openaiEndpoint or "http://localhost:11434/v1/chat/completions",
        BISDB.openaiApiKey or "",
        BISDB.openaiModel or "translategemma",
        0)
end

-- ============================================================================
-- CACHE DIAGNOSTICS
-- ============================================================================
function BIS_API.TrackCacheHit(charCount)
    sessionCacheHits = sessionCacheHits + 1
    sessionCacheChars = sessionCacheChars + (charCount or 0)
end

function BIS_API.GetSessionCacheStats()
    return sessionCacheHits, sessionCacheChars
end

function BIS_API.GetSessionCacheStatsFormatted()
    if sessionCacheHits == 0 then
        return "No session cache hits"
    end
    return tostring(sessionCacheHits) .. " hits, " .. tostring(sessionCacheChars) .. " chars"
end

-- ============================================================================
-- DEMAND-BASED POLLING HELPERS
-- ============================================================================
local function OnRequestQueued()
    activePendingCount = activePendingCount + 1
    if not pollFrame then
        BIS_API.StartPolling()
    end
end

local function OnRequestCompleted()
    activePendingCount = activePendingCount - 1
    if activePendingCount <= 0 then
        activePendingCount = 0
        BIS_API.StopPolling()
    end
end

-- ============================================================================
-- TRANSLATION FUNCTIONS
-- ============================================================================
function BIS_API.Translate(text, callback)
    if not dllAvailable then
        if callback then callback(nil, "DLL not available") end
        return false
    end

    if not text or text == "" then
        if callback then callback(nil, "Empty text") end
        return false
    end

    requestCounter = requestCounter + 1
    local requestId = tostring(requestCounter)

    pendingRequests[requestId] = {
        callback = callback,
        text = text,
        timestamp = GetTime()
    }

    -- Source language is auto-detected; target comes from the saved settings.
    -- 4-argument form: requestId, text, sourceLang, targetLang (new DLL ABI).
    local targetLang = BISDB and BISDB.incomingToLang or "zh"
    local success, result = pcall(function()
        return BIS_DLL("BIS", "translate_async", requestId, text, "auto", targetLang)
    end)

    if not success then
        pendingRequests[requestId] = nil
        if callback then callback(nil, "DLL call failed: " .. tostring(result)) end
        return false
    end

    local ok, err = ParseBridgeResult(result)
    if not ok then
        pendingRequests[requestId] = nil
        lastError = err
        if callback then callback(nil, err) end
        return false
    end

    OnRequestQueued()
    return true, requestId
end

-- ============================================================================
-- POLLING SYSTEM
-- ============================================================================
local function PollTranslations()
    if not dllAvailable then return end

    local success, result = pcall(function()
        return BIS_DLL("BIS", "poll")
    end)

    if success and result and result ~= "" then
        local rawId = JsonGetRaw(result, "id")
        local requestId = JsonGetString(result, "id")
        local rawTrans = JsonGetRaw(result, "translation")
        local translation = JsonGetString(result, "translation") or ""
        local rawErr = JsonGetRaw(result, "error")
        local err = JsonGetString(result, "error") or ""

        if DEBUG_MODE then
            DebugLog("DLL poll response raw:", result)
            DebugLog("  extracted id:", requestId, "translation chars:", string.len(translation or ""), "error:", err)
            if rawTrans ~= translation then
                DebugLog("  NOTE: raw vs unescaped translation differ")
            end
        end

        if requestId and pendingRequests[requestId] then
            local req = pendingRequests[requestId]
            pendingRequests[requestId] = nil
            OnRequestCompleted()

            if req.callback then
                if err ~= "" then
                    lastError = err
                    req.callback(nil, err)
                else
                    lastError = nil
                    req.callback(translation, nil)
                end
            end
        end
    end

    local now = GetTime()
    for id, req in pairs(pendingRequests) do
        if now - req.timestamp > REQUEST_TIMEOUT then
            pendingRequests[id] = nil
            OnRequestCompleted()
            lastError = "Request timed out"
            if req.callback then
                req.callback(nil, "Request timed out")
            end
        end
    end
end

function BIS_API.StartPolling()
    if pollFrame then return end

    pollFrame = CreateFrame("Frame")
    local elapsed = 0

    pollFrame:SetScript("OnUpdate", function()
        elapsed = elapsed + arg1
        if elapsed >= POLL_INTERVAL then
            elapsed = 0
            PollTranslations()
        end
    end)
end

function BIS_API.StopPolling()
    if pollFrame then
        pollFrame:SetScript("OnUpdate", nil)
        pollFrame = nil
    end
end

-- ============================================================================
-- OUTGOING TRANSLATION
-- ============================================================================
function BIS_API.TranslateOutgoing(text, callback)
    if not dllAvailable then
        if callback then callback(nil, "DLL not available") end
        return false
    end

    if not text or text == "" then
        if callback then callback(nil, "Empty text") end
        return false
    end

    requestCounter = requestCounter + 1
    local requestId = "out_" .. tostring(requestCounter)

    pendingRequests[requestId] = {
        callback = callback,
        text = text,
        timestamp = GetTime()
    }

    -- Source language is auto-detected; target comes from the saved settings.
    local targetLang = BISDB and BISDB.outgoingToLang or "en"
    local success, result = pcall(function()
        return BIS_DLL("BIS", "translate_async", requestId, text, "auto", targetLang)
    end)

    if not success then
        pendingRequests[requestId] = nil
        if callback then callback(nil, "DLL call failed: " .. tostring(result)) end
        return false
    end

    local ok, err = ParseBridgeResult(result)
    if not ok then
        pendingRequests[requestId] = nil
        lastError = err
        if callback then callback(nil, err) end
        return false
    end

    OnRequestQueued()
    return true, requestId
end

-- ============================================================================
-- DEBUG FUNCTIONS
-- ============================================================================
function BIS_API.GetPendingCount()
    local count = 0
    for _ in pairs(pendingRequests) do
        count = count + 1
    end
    return count
end

function BIS_API.GetPendingRequests()
    local info = {}
    local now = GetTime()
    for id, req in pairs(pendingRequests) do
        table.insert(info, {
            id = id,
            text = req.text,
            age = now - req.timestamp
        })
    end
    return info
end

-- ============================================================================
-- SHARED UTILITY EXPORTS (used by BIS.lua, BIS_Config.lua)
-- ============================================================================
BIS_API.strsplit = strsplit
BIS_API.trim = trim
