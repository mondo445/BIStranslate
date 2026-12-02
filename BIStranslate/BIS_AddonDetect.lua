-- BIS_AddonDetect.lua
-- Broadcast/listener system for detecting other BIStranslate users in the zone.
-- Uses SendAddonMessage with prefix "BIS" — invisible to non-addon users.

-- ============================================================================
-- CONSTANTS
-- ============================================================================
local ADDON_PREFIX = "BIS"
local BROADCAST_INTERVAL = 30       -- seconds between broadcasts
local EXPIRY_SECONDS = 300          -- drop after 5 minutes of no broadcast
local MAX_DETECTED = 50             -- max entries in detection list

-- ============================================================================
-- LOCAL STATE
-- ============================================================================
local detectedAddons = {}           -- key: "PlayerName-Realm" -> {name, realm, version, langCode, lastSeen, count}
local addonLoaded = false           -- set true by BIS.lua OnAddonLoaded
local playerReady = false           -- set true by BIS.lua OnPlayerLogin

-- Version string — kept in sync with TOC version
ADDON_VERSION = "1.12.1-Build1"

-- ============================================================================
-- LANGUAGE NAME RESOLUTION
-- ============================================================================
-- Resolve a language code (zh, en, ko...) to its localized display name.
-- Maps langCode -> English word -> BISTL() for dynamic locale resolution.
local LANG_NAME_KEY = {
    ["zh"] = "Chinese", ["en"] = "English", ["ko"] = "Korean",
    ["ja"] = "Japanese", ["ru"] = "Russian", ["de"] = "German",
    ["fr"] = "French", ["es"] = "Spanish", ["pt"] = "Portuguese",
}

local function GetLanguageDisplayName(langCode)
    if not langCode then return "?" end
    local key = LANG_NAME_KEY[langCode]
    if key and BISTL then
        local result = BISTL(key)
        if result and string.len(result) > 0 then return result end
    end
    -- Fallback: use the code itself (e.g. "zh", "en")
    return langCode
end

-- ============================================================================
-- DETECTION LIST MANAGEMENT
-- ============================================================================
local function PruneExpired()
    local now = GetTime()
    for key, entry in pairs(detectedAddons) do
        if now - entry.lastSeen > EXPIRY_SECONDS then
            detectedAddons[key] = nil
        end
    end
end

-- Internal version used by OnAddonMessage
local function AddDetected(name, realm, version, incomingLang, outgoingLang)
    local key = name .. "-" .. (realm or "")
    local existing = detectedAddons[key]
    if existing then
        -- Update existing entry
        existing.version = version
        existing.incomingLang = incomingLang
        existing.outgoingLang = outgoingLang
        existing.lastSeen = GetTime()
        existing.count = existing.count + 1
    else
        -- Add new entry (oldest first)
        detectedAddons[key] = {
            name = name,
            realm = realm,
            version = version,
            incomingLang = incomingLang,
            outgoingLang = outgoingLang,
            lastSeen = GetTime(),
            count = 1,
        }
    end
    -- Enforce max entries — remove oldest if exceeded
    local count = 0
    for _ in pairs(detectedAddons) do
        count = count + 1
    end
    if count > MAX_DETECTED then
        -- Find and remove the oldest entry
        local oldestKey = nil
        local oldestTime = GetTime()
        for k, v in pairs(detectedAddons) do
            if v.lastSeen < oldestTime then
                oldestTime = v.lastSeen
                oldestKey = k
            end
        end
        if oldestKey then
            detectedAddons[oldestKey] = nil
        end
    end
end

-- Public API: add a detected addon user (callable from BIS.lua)
function BIS_AddonDetect_AddDetected(name, realm, version, incomingLang, outgoingLang)
    AddDetected(name, realm, version, incomingLang, outgoingLang)
end

-- ============================================================================
-- PUBLIC API
-- ============================================================================

-- Get a flat list of detected addons, sorted by last-seen time (newest first).
-- Each entry: { name, realm, version, langDisplay, timeAgo }
function BIS_AddonDetect_GetList()
    PruneExpired()
    local result = {}
    for key, entry in pairs(detectedAddons) do
        table.insert(result, {
            name = entry.name,
            realm = entry.realm,
            version = entry.version,
            langDisplay = GetLanguageDisplayName(entry.incomingLang),
            incomingLang = entry.incomingLang,
            outgoingLang = entry.outgoingLang,
            timeAgo = GetTime() - entry.lastSeen,
            count = entry.count,
        })
    end
    -- Sort by last-seen (newest first)
    table.sort(result, function(a, b)
        return a.timeAgo < b.timeAgo
    end)
    return result
end

-- Clear all detected entries
function BIS_AddonDetect_Clear()
    detectedAddons = {}
end

-- Add a test entry for diagnostic purposes (simulates a detected user)
function BIS_AddonDetect_AddTestEntry(name, realm, version, incomingLang, outgoingLang)
    local key = name .. "-" .. realm
    detectedAddons[key] = {
        name = name,
        realm = realm,
        version = version,
        incomingLang = incomingLang,
        outgoingLang = outgoingLang,
        lastSeen = GetTime(),
        count = 1,
    }
end

-- ============================================================================
-- BROADCAST
-- ============================================================================
local broadcastTimer = 0

local function BroadcastAddonPresence()
    if not addonLoaded or not playerReady then return end
    if not BISDB or not BISDB.enabled then return end

    local playerName = UnitName("player")
    local incomingLang = BISDB.incomingToLang or "en"
    local outgoingLang = BISDB.outgoingToLang or "en"

    -- Format: BIS:VERSION:NAME:INCOMING_LANG:OUTGOING_LANG
    local msg = ADDON_PREFIX .. ":" .. ADDON_VERSION .. ":" .. playerName .. ":" .. incomingLang .. ":" .. outgoingLang
    SendAddonMessage(ADDON_PREFIX, msg, "RAID")
    SendAddonMessage(ADDON_PREFIX, msg, "GUILD")
end

-- ============================================================================
-- CHAT_MSG_ADDON LISTENER
-- ============================================================================
local function OnAddonMessage()
    -- Display addon messages based on showHiddenAddon setting; never translate
    local shouldDisplay = BISDB and BISDB.showHiddenAddon == true
    if shouldDisplay then
        BIS_DisplayingAddonMessage = true
        DEFAULT_CHAT_FRAME:AddMessage(
            "[BIS] Addon |cFF00CCFF" .. (arg1 or "(none)") .. "|r via " .. (arg3 or "unknown") .. " from |cFF00CCFF" .. (arg4 or "(unknown)") .. "|r: " .. (arg2 or "")
        )
        BIS_DisplayingAddonMessage = false
    end

    -- Only process BIS-prefixed messages for detection
    if arg1 ~= ADDON_PREFIX then return end

    -- Parse: [BIS:]VERSION:NAME:LANG
    -- arg2 is the message without the prefix (prefix goes into arg1),
    -- but handle both cases for robustness.
    local rest = arg2
    local pos = 1

    -- Strip leading "BIS:" if present (shouldn't be, but be tolerant)
    if string.sub(rest, 1, 4) == ADDON_PREFIX .. ":" then
        pos = 5  -- skip past "BIS:" (4 chars)
    end

    local nextPos = string.find(rest, ":", pos)
    if not nextPos then return end
    local version = string.sub(rest, pos, nextPos - 1)
    pos = nextPos + 1

    nextPos = string.find(rest, ":", pos)
    if not nextPos then return end
    local name = string.sub(rest, pos, nextPos - 1)
    pos = nextPos + 1

    nextPos = string.find(rest, ":", pos)
    if not nextPos then return end
    local outgoingLang = string.sub(rest, pos, nextPos - 1)
    pos = nextPos + 1

    local incomingLang = string.sub(rest, pos)
    if not incomingLang or string.len(incomingLang) == 0 then return end

    AddDetected(name, nil, version, incomingLang, outgoingLang)
end

-- ============================================================================
-- FRAMES & EVENT REGISTRATION
-- ============================================================================
local broadcastFrame = CreateFrame("Frame")
broadcastFrame:SetScript("OnUpdate", function()
    local elapsed = arg1
    broadcastTimer = broadcastTimer + elapsed
    if broadcastTimer >= BROADCAST_INTERVAL then
        broadcastTimer = 0
        BroadcastAddonPresence()
    end
end)

local detectFrame = CreateFrame("Frame")
detectFrame:RegisterEvent("CHAT_MSG_ADDON")
detectFrame:SetScript("OnEvent", OnAddonMessage)

-- ============================================================================
-- START / STOP
-- ============================================================================
function BIS_AddonDetect_Start()
    addonLoaded = true
    playerReady = true
    broadcastTimer = 0
end

function BIS_AddonDetect_Stop()
    playerReady = false
end

-- Force an immediate broadcast (for testing/verification)
function BIS_AddonDetect_ForceBroadcast()
    if not addonLoaded or not playerReady then return end
    BroadcastAddonPresence()
end
