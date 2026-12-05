-- BIS.lua
-- Main addon file: chat hooks, display, and coordination
-- Universal translator for WoW 1.12 — any incoming language auto-detected by LLM.

-- ============================================================================
-- SAVED VARIABLES (initialized on load)
-- ============================================================================
BISDB = BISDB or {}
BISDebugLog = BISDebugLog or {}

-- ============================================================================
-- LOCAL STATE
-- ============================================================================
local DEBUG_MODE = false
local addonLoaded = false

local pendingMessages = {}
local messageCounter = 0
local timedOutMessages = {}       -- msgId -> true, set by CleanupPendingMessages
local timedOutOutgoing = {}       -- queueId -> true, set by CleanupOutgoingQueue

-- Outgoing translation state
local outgoingQueue = {}
local outgoingCounter = 0
local originalSendChatMessage = SendChatMessage
local BIS_DisplayingAddonMessage = false   -- true while OnAddonMessage displays an addon message via AddMessage

-- ============================================================================
-- BILINGUAL OUTPUT (v2.1)
-- ============================================================================
-- Every message this addon sends carries a {##} tag where:
-- first # = sender's incoming language code (0-8)
-- second # = outgoing language code (0-8)
-- so that another copy of the addon can recognise it and skip
-- re-translation when both users share the same incoming language preference.

-- Language code to incomingToLang mapping (matches LANGUAGES table order in Config.lua)
local CODE_TO_LANG = { "en", "zh", "ko", "ja", "ru", "de", "fr", "es", "pt" }

-- incomingToLang value to numeric code lookup
local LANG_TO_CODE = {}
for _i, _lang in ipairs(CODE_TO_LANG) do
    LANG_TO_CODE[_lang] = _i - 1
end

-- Generate the {##} tag: first digit = sender's incoming language code,
-- second digit = outgoing language code (what messages are translated TO).
local function GetBitTag()
    local lang = BISDB and BISDB.incomingToLang or "en"
    local code = LANG_TO_CODE[lang] or 0
    local target = BISDB and BISDB.outgoingToLang or "en"
    local targetCode = LANG_TO_CODE[target] or 0
    return " {" .. tostring(code) .. tostring(targetCode) .. "}"
end

-- Fallback constant for old-format compatibility in StripTag.
local SPLIT_DELAY = 0.5        -- seconds between the two halves of a split message
local MAX_CHAT_BYTES = 255     -- client chat limit

-- Channels where a long bilingual pair may be sent as two separate messages.
-- WHISPER and BATTLEGROUND are included to match the v2 behaviour; both can be
-- switched off wholesale with /bis split off.
local SPLIT_CHANNELS = {
    SAY = true, YELL = true, PARTY = true, GUILD = true,
    RAID = true, CHANNEL = true, WHISPER = true, BATTLEGROUND = true,
}

-- Strip the tag; returns cleaned text, whether a tag was present, and
-- for the new format: sender's incoming language code and outgoing language code.
local function StripTag(text)
    if not text then return text, false, nil end
    -- Check old-format {{WT}} first so it works even without {##} in the string.
    local wtPos = string.find(text, " {{WT}}", 1, true)
    if wtPos then
        return string.sub(text, 1, wtPos - 1) .. string.sub(text, wtPos + 10), true, nil, nil
    end
    -- Try new format: " {##}" — search for " {" (2 chars)
    local pos = string.find(text, " {", 1, true)
    if not pos then return text, false, nil end
    -- Check: chars after " {" must be two digits, followed by "}"
    local nextCharPos = pos + 2
    local firstDigit = string.sub(text, nextCharPos, nextCharPos)
    local secondDigit = string.sub(text, nextCharPos + 1, nextCharPos + 1)
    if string.find(firstDigit, "^%d$") and string.find(secondDigit, "^%d$") then
        -- Verify closing brace follows the second digit
        local closePos = nextCharPos + 2
        if string.sub(text, closePos, closePos) == "}" then
            local senderLangCode = CODE_TO_LANG[tonumber(firstDigit) + 1]
            local targetLangCode = CODE_TO_LANG[tonumber(secondDigit) + 1]
            return string.sub(text, 1, pos - 1) .. string.sub(text, closePos + 1), true, senderLangCode, targetLangCode
        end
    end
    return text, false, nil, nil
end

-- Cut at a UTF-8 character boundary so we never emit a half-encoded glyph.
local function TruncateUtf8(text, maxBytes)
    if not text then return text end
    local len = string.len(text)
    if len <= maxBytes then return text end
    local cut = maxBytes - 3
    if cut < 1 then cut = 1 end
    while cut > 0 and cut < len do
        local b = string.byte(text, cut + 1)
        if b and b >= 128 and b <= 191 then
            cut = cut - 1
        else
            break
        end
    end
    return string.sub(text, 1, cut) .. "..."
end

-- Forward declaration so SplitUtf8At can reference it
local FindAllHyperlinks

-- Cut into head/tail at a UTF-8 boundary without adding an ellipsis.
-- Returns head="" when maxBytes is too small to hold one character.
local function SplitUtf8At(text, maxBytes)
    if not text then return "", "" end
    local len = string.len(text)
    if len <= maxBytes then return text, "" end
    local cut = maxBytes
    if cut < 1 then cut = 1 end
    while cut > 0 and cut < len do
        local b = string.byte(text, cut + 1)
        if b and b >= 128 and b <= 191 then
            cut = cut - 1
        else
            break
        end
    end
    if cut < 1 then cut = 1 end

    -- Avoid splitting hyperlinks in the middle
    local hyperlinks = FindAllHyperlinks(text)
    for _, link in ipairs(hyperlinks) do
        if cut > link.startPos and cut <= link.endPos then
            local newCut = link.startPos - 1
            if newCut >= 1 then
                cut = newCut
            end
        end
    end

    -- Avoid splitting color codes in the middle (standalone |c sequences)
    local pos = 1
    while pos <= string.len(text) do
        local cStart = string.find(text, "|c", pos)
        if not cStart then break end
        if cStart >= cut then break end  -- Color code starts at or after cut, no issue
        local codeEnd = cStart + 8
        if cut <= codeEnd then
            local newCut = cStart - 1
            if newCut >= 1 then
                cut = newCut
            end
        end
        pos = cStart + 1
    end

    return string.sub(text, 1, cut), string.sub(text, cut + 1)
end

-- Cut text into as many pieces as needed, each at most maxBytes, never
-- splitting a UTF-8 character. Used for the "long message" split.
local function SplitUtf8Chunks(text, maxBytes)
    local chunks = {}
    local rest = text or ""
    if maxBytes < 4 then maxBytes = 4 end
    while string.len(rest) > maxBytes do
        local head, tail = SplitUtf8At(rest, maxBytes)
        if head == "" then break end
        table.insert(chunks, head)
        rest = tail
    end
    if string.len(rest) > 0 then
        table.insert(chunks, rest)
    end
    return chunks
end

-- Throttled send queue: two halves must never leave in the same frame.
local sendQueue = {}
local sendCounter = 0

local function QueueSend(msg, chatType, language, target, delay)
    sendCounter = sendCounter + 1
    sendQueue[sendCounter] = {
        msg = msg,
        chatType = chatType,
        language = language,
        target = target,
        at = GetTime() + (delay or 0),
        order = sendCounter
    }
end


-- Incoming channel detection state
local currentIncomingChannel = nil
local currentIsSystemMessage = false   -- True for client notifications (loot, money, etc.)
local currentIsCombatMessage = false   -- True for combat log messages (damage, healing, etc.)
local currentIsEmoteNPC = false        -- True for emotes and NPC speech
local currentIsMonsterNPC = false      -- True for Monster/NPC speech events
local currentIsPlayerEmote = false     -- True for Player emote events
local currentIsBGSystem = false        -- True for BG system message events
local currentIsAddonMessage = false    -- True for ADDON_MESSAGE events
local currentIsDamageMeters = false    -- True for DamageMeters addon messages
local currentEventName = nil           -- The raw event name
local currentSender = nil              -- Sender name from event arg2

-- Cache the locale string on first use so GetLocale() is reliably available.
-- GetLocale() may not be ready when BIS.lua first loads (TOC load order).
local _clientLocaleCached = false
local CLIENT_LOCALE = ""

local function EnsureClientLocale()
    if not _clientLocaleCached then
        local ok, loc = pcall(GetLocale)
        if ok and loc and string.len(loc) > 0 then
            CLIENT_LOCALE = loc
        else
            CLIENT_LOCALE = "enUS" -- fallback to English if unavailable
        end
        _clientLocaleCached = true
    end
end

local EVENT_TO_CHANNEL = {
    CHAT_MSG_SAY = "SAY",
    CHAT_MSG_YELL = "YELL",
    CHAT_MSG_WHISPER = "WHISPER",
    CHAT_MSG_PARTY = "PARTY",
    CHAT_MSG_GUILD = "GUILD",
    CHAT_MSG_OFFICER = "GUILD",
    CHAT_MSG_RAID = "RAID",
    CHAT_MSG_RAID_LEADER = "RAID",
    CHAT_MSG_RAID_WARNING = "RAID",
    CHAT_MSG_BATTLEGROUND = "BATTLEGROUND",
    CHAT_MSG_BATTLEGROUND_LEADER = "BATTLEGROUND",
    CHAT_MSG_CHANNEL = "CHANNEL",
}

-- Events to skip translation for (system msgs, emotes, NPC speech, notifications)
-- Only these specific events are skipped; unknown events still translate.
-- System messages: client-generated notifications (loot, money, skill, channel
-- notices, UI errors/info). These are already in the client's display language.
local SYSTEM_MESSAGES_ONLY = {
    CHAT_MSG_SYSTEM = true,
    CHAT_MSG_CHANNEL_JOIN = true,
    CHAT_MSG_CHANNEL_LEAVE = true,
    CHAT_MSG_LOOT = true,
    CHAT_MSG_MONEY = true,
    CHAT_MSG_OPENING = true,
    CHAT_MSG_SKILL = true,
    -- Channel list/notice events (client-localized channel notifications)
    CHAT_MSG_CHANNEL_LIST = true,
    CHAT_MSG_CHANNEL_NOTICE = true,
    CHAT_MSG_CHANNEL_NOTICE_USER = true,
    -- Global/UI messages (client-localized)
    SYSMSG = true,
    UI_ERROR_MESSAGE = true,
    UI_INFO_MESSAGE = true,
    CHAT_MSG_AFK = true,
    CHAT_MSG_DND = true,
}

-- Combat log & spell events: damage, healing, buffs, debuffs, pet actions,
-- honor/XP gains, BG system messages, and periodic effects from combat.
-- These come from the WoW combat log and may be in a foreign language on
-- non-English servers. Source: wow-events-reference.txt
-- Uses prefix-based matching so new CHAT_MSG_COMBAT_* / CHAT_MSG_SPELL_*
-- events are automatically caught without editing the table.
local COMBAT_EVENTS_PREFIXES = {
    "CHAT_MSG_COMBAT_",   -- Catches CHAT_MSG_COMBAT_*
    "CHAT_MSG_SPELL_",    -- Catches CHAT_MSG_SPELL_*
    -- Specific events not covered by the above prefixes:
    "CHAT_MSG_BG_SYSTEM_ALLIANCE",
    "CHAT_MSG_BG_SYSTEM_HORDE",
    "CHAT_MSG_BG_SYSTEM_NEUTRAL",
}

-- Helper: check if any stored prefix matches the event string.
local function MatchPrefixEvent(prefixes, event)
    for i = 1, table.getn(prefixes) do
        local prefix = prefixes[i]
        if string.sub(event, 1, string.len(prefix)) == prefix then
            return true
        end
    end
    return false
end

local function IsCombatEvent(event)
    return MatchPrefixEvent(COMBAT_EVENTS_PREFIXES, event)
end

-- Monster/NPC speech events (for per-filter control and event detection)
local MONSTER_NPC_EVENTS = {
    CHAT_MSG_MONSTER_SAY = true,
    CHAT_MSG_MONSTER_YELL = true,
    CHAT_MSG_MONSTER_WHISPER = true,
    CHAT_MSG_MONSTER_EMOTE = true,
}

-- Player emote events (for per-filter control)
local PLAYER_EMOTE_EVENTS = {
    CHAT_MSG_EMOTE = true,
    CHAT_MSG_TEXT_EMOTE = true,
}

-- Battleground system message events (for per-filter control)
local BG_SYSTEM_EVENTS = {
    CHAT_MSG_BG_SYSTEM_ALLIANCE = true,
    CHAT_MSG_BG_SYSTEM_HORDE = true,
    CHAT_MSG_BG_SYSTEM_NEUTRAL = true,
}

-- System/notification events (expanded for per-filter control)
local SYSTEM_EVENTS = {
    CHAT_MSG_SYSTEM = true,
    SYSMSG = true,
    UI_ERROR_MESSAGE = true,
    UI_INFO_MESSAGE = true,
    CHAT_MSG_CHANNEL_JOIN = true,
    CHAT_MSG_CHANNEL_LEAVE = true,
    CHAT_MSG_CHANNEL_NOTICE = true,
    CHAT_MSG_CHANNEL_NOTICE_USER = true,
    CHAT_MSG_CHANNEL_LIST = true,
    CHAT_MSG_AFK = true,
    CHAT_MSG_DND = true,
    CHAT_MSG_SKILL = true,
    CHAT_MSG_LOOT = true,
    CHAT_MSG_MONEY = true,
    CHAT_MSG_OPENING = true,
}

-- Events that count as "user chat" (translatable by default).  These are
-- checked at line ~2508 to set currentIsChatMessage, which gates whether a
-- message reaches the translation pipeline at all (conservative default:
-- unknown events do NOT translate).
-- Includes user-chat, system/notification, combat log, emote/NPC speech,
-- and battleground system message events.
-- Uses prefix-based matching for CHAT_MSG_COMBAT_* / CHAT_MSG_SPELL_* so
-- new combat/spell events are automatically caught without editing the table.
local USER_CHAT_EVENTS_PREFIXES = {
    -- Wildcard prefixes (match any event starting with the prefix):
    "CHAT_MSG_COMBAT_",
    "CHAT_MSG_SPELL_",
    -- System/notification events (covered by SYSTEM_EVENTS table)
    "CHAT_MSG_SYSTEM",
    "SYSMSG",
    "UI_ERROR_MESSAGE",
    "UI_INFO_MESSAGE",
    "CHAT_MSG_CHANNEL_",  -- Covers CHAT_MSG_CHANNEL_JOIN/LEAVE/NOTICE/NOTICE_USER/LIST
    "CHAT_MSG_AFK",
    "CHAT_MSG_DND",
    "CHAT_MSG_SKILL",
    "CHAT_MSG_LOOT",
    "CHAT_MSG_MONEY",
    "CHAT_MSG_OPENING",
    -- Player emote events (covered by PLAYER_EMOTE_EVENTS table)
    "CHAT_MSG_EMOTE",
    "CHAT_MSG_TEXT_EMOTE",
    -- Monster/NPC speech events (covered by MONSTER_NPC_EVENTS table)
    "CHAT_MSG_MONSTER_",  -- Covers CHAT_MSG_MONSTER_SAY/YELL/WHISPER/EMOTE
    -- Battleground system message events (covered by BG_SYSTEM_EVENTS table)
    "CHAT_MSG_BG_SYSTEM_ALLIANCE",
    "CHAT_MSG_BG_SYSTEM_HORDE",
    "CHAT_MSG_BG_SYSTEM_NEUTRAL",
    -- User chat channel events (covered by EVENT_TO_CHANNEL table)
    "CHAT_MSG_SAY",
    "CHAT_MSG_YELL",
    "CHAT_MSG_WHISPER",
    "CHAT_MSG_WHISPER_INFORM",
    "CHAT_MSG_PARTY",
    "CHAT_MSG_GUILD",
    "CHAT_MSG_OFFICER",
    "CHAT_MSG_RAID",
    "CHAT_MSG_RAID_LEADER",
    "CHAT_MSG_RAID_WARNING",
    "CHAT_MSG_BATTLEGROUND",
    "CHAT_MSG_BATTLEGROUND_LEADER",
}

-- Helper: check if any stored prefix matches the event string, or exact match.
local function MatchUserChatEvent(prefixes, event)
    for i = 1, table.getn(prefixes) do
        local prefix = prefixes[i]
        if string.sub(event, 1, string.len(prefix)) == prefix then
            return true
        end
    end
    return false
end

local function IsUserChatEvent(event)
    return MatchUserChatEvent(USER_CHAT_EVENTS_PREFIXES, event)
end

local defaults = {
    enabled = true,
    -- Provider: "openai" (OpenAI-compatible HTTP) or "volc" (Volcengine MT)
    provider = "openai",
    openaiEndpoint = "http://localhost:11434/v1/chat/completions",
    openaiApiKey = "test",
    openaiModel = "translategemma",
    volcAccessKey = "",
    volcSecretKey = "",
    volcRegion = "cn-north-1",
    volcCodePage = "utf-8",
    debugMode = false,
    -- Outgoing translation settings
    outgoingEnabled = true,
    channels = {
        SAY = true, YELL = true, WHISPER = true, GUILD = true,
        PARTY = true, RAID = true, BATTLEGROUND = true, CHANNEL = true,
    },
    filters = {
        MONSTER_NPC_EMOTE = false,      -- Monster/NPC speech and emotes
        PLAYER_EMOTE = true,            -- Player emote events
        BATTLEGROUND_MESSAGES = false,  -- BG system messages
        COMBAT = false,                 -- Combat log & spell messages
        SYSTEM = false,                 -- System/notification messages
        enableServerItemQuery = false,    -- Reserved for future use; currently no-op
        translateUnknownItemNames = true,  -- Translate foreign item names via LLM when WDB lookup fails
        translateQuestNames = true,       -- Translate quest link display names via LLM
        translateEnchantNames = true,    -- Translate enchantment link display names via LLM
    },
    showHiddenAddon = false,          -- Addon broadcast display toggle
    splitLongEnabled = true,          -- Split long messages into two separate messages
    bilingualSplitEnabled = true,   -- Append original text with // separator to outgoing translations
    alwaysShowOriginal = true,      -- Always show original locally when bi-lingual split disabled; strip bilingual suffix when {##} code matches our language
    delayTranslationStart = false,  -- If true, start translation immediately; if false, defer to PLAYER_LOGIN
    glossaryEnabled = true,         -- Pre-translate known gaming terms before LLM
    pauseWhenAFK = true,            -- Skip incoming translation while the player is AFK
    nameTooltips = true,            -- Add a translated line to unit/chat-link tooltips for CJK player names
    -- Language settings: source is auto-detected by the LLM.
    incomingToLang = "zh",   -- what incoming messages are translated TO (also drives UI locale)
    outgoingToLang = "en",   -- what outgoing messages are translated TO
}

-- ============================================================================
-- DEBUG LOGGING
-- ============================================================================
local function DebugLog(a1, a2, a3, a4, a5)
    if not DEBUG_MODE then return end

    local msg = ""
    if a1 then msg = msg .. tostring(a1) .. " " end
    if a2 then msg = msg .. tostring(a2) .. " " end
    if a3 then msg = msg .. tostring(a3) .. " " end
    if a4 then msg = msg .. tostring(a4) .. " " end
    if a5 then msg = msg .. tostring(a5) .. " " end

    local timestamp = string.format("%.1f", GetTime())
    local logEntry = "[" .. timestamp .. "] " .. msg

    table.insert(BISDebugLog, logEntry)

    while table.getn(BISDebugLog) > 500 do
        table.remove(BISDebugLog, 1)
    end

    -- Send to DLL for file logging (if available)
    if BIS_API and BIS_API.IsAvailable() then
        pcall(function()
            BIS_DLL("BIS", "log", logEntry)
        end)
    end
end

-- Sink used by BIS_Cache.lua and BIS_ItemNames.lua (they check for it at call time).
function BIS_Trace(a, b, c, d)
    DebugLog(a, b, c, d)
end

-- ============================================================================
-- HYPERLINK LOCALIZATION
-- ============================================================================
-- Parse hyperlinks and replace display names with English equivalents
-- using the client's GetItemInfo() API

-- Parse a hyperlink to extract its components
-- Returns: linkType, linkData, displayText, colorCode (or nils if parse fails)
local function ParseHyperlink(link)
    local colorCode = nil
    local linkType = nil
    local linkData = nil
    local displayText = nil

    -- Check for colored link: |cFFRRGGBB|H...
    local colorStart = string.find(link, "^|c%x%x%x%x%x%x%x%x")
    if colorStart then
        colorCode = string.sub(link, 3, 10)  -- Extract FFRRGGBB
    end

    -- Find |H to start of link data
    local hStart, hEnd = string.find(link, "|H")
    if not hStart then return nil end

    -- Find |h[ to find end of link data and start of display text
    local displayStart, displayStartEnd = string.find(link, "|h%[", hEnd)
    if not displayStart then return nil end

    -- Extract type:data between |H and |h[
    local typeData = string.sub(link, hEnd + 1, displayStart - 1)

    -- Split type:data by first colon
    local colonPos = string.find(typeData, ":")
    if colonPos then
        linkType = string.sub(typeData, 1, colonPos - 1)
        linkData = string.sub(typeData, colonPos + 1)
    else
        linkType = typeData
        linkData = ""
    end

    -- Find ]|h to get display text
    local displayEnd = string.find(link, "%]|h", displayStartEnd)
    if not displayEnd then return nil end

    displayText = string.sub(link, displayStartEnd + 1, displayEnd - 1)

    return linkType, linkData, displayText, colorCode
end

-- Extract item ID from link data (format: itemId:enchantId:suffixId:uniqueId)
local function GetItemIdFromLinkData(linkData)
    local colonPos = string.find(linkData, ":")
    if colonPos then
        return tonumber(string.sub(linkData, 1, colonPos - 1))
    else
        return tonumber(linkData)
    end
end

-- Extract quest ID from link data (format: questId:questLevel)
local function GetQuestIdFromLinkData(linkData)
    local colonPos = string.find(linkData, ":")
    if colonPos then
        return tonumber(string.sub(linkData, 1, colonPos - 1))
    else
        return tonumber(linkData)
    end
end

-- Quest name resolution removed: pfQuest database no longer used.
-- Quest links are passed through as-is; LLM handles translation in segmentation.

-- Localize a hyperlink by replacing the display text with the English name
-- Currently supports: items (via GetItemInfo)
-- Falls back to original if localization not available
local function LocalizeHyperlink(link)
    DebugLog("LocalizeHyperlink called:", string.sub(link, 1, 40))

    local linkType, linkData, displayText
    -- Extract color code directly from raw link to avoid ParseHyperlink issues
    local colorCode = nil
    local cStart = string.find(link, "^|c%x%x%x%x%x%x%x%x")
    if cStart then
        colorCode = string.sub(link, 3, 10)
        if string.len(colorCode) ~= 8 then
            colorCode = nil
        end
    end

    linkType, linkData, displayText = ParseHyperlink(link)

    if not linkType then
        DebugLog("  Parse failed, returning original")
        return link  -- Couldn't parse, return original
    end

    DebugLog("  Parsed:", linkType, linkData and string.sub(linkData, 1, 20) or "nil")

    if linkType == "item" then
        local itemId = GetItemIdFromLinkData(linkData)
        DebugLog("  Item ID:", itemId)
        if itemId then
            -- GetItemInfo returns: name, link, quality, iLevel, ...
            local itemName, itemLink = GetItemInfo(itemId)
            -- Fallback: the name store / shipped table (WDB wipe, or the item was
            -- never seen in this session).
            if not itemName and BIS_GetItemName then
                itemName = BIS_GetItemName(itemId)
            end
            DebugLog("  GetItemInfo returned:", itemName or "nil")

            if itemName then
                -- Always rebuild the link manually to ensure correct structure
                -- Use original color code from the Chinese link, just replace the name
                local result
                if colorCode then
                    result = "|c" .. colorCode .. "|H" .. linkType .. ":" .. linkData .. "|h[" .. itemName .. "]|h|r"
                else
                    result = "|H" .. linkType .. ":" .. linkData .. "|h[" .. itemName .. "]|h"
                end
                DebugLog("  Rebuilt link with English name")
                return result
            end
        end
    elseif linkType == "quest" then
        DebugLog("  Quest link, skipping local resolution (LLM handles translation)")
    elseif linkType == "enchant" then
        DebugLog("  Enchant link, skipping localization (LLM handles translation)")
    else
        DebugLog("  Not an item, quest, or enchant link, skipping localization")
    end
    -- Quest/enchant localization via client WDB not supported in vanilla WoW 1.12 (no GetSpellInfo API)

    DebugLog("  No localized name, returning original")
    return link  -- No localized name found, return original
end

-- Resolve item name for a hyperlink by trying GetItemInfo + SetHyperlink probe.
-- Returns (resolvedName, success). Falls back to nil if not in WDB.
local function ResolveItemNameForLink(itemId)
    if not itemId then return nil, false end

    -- Client WDB first, then the saved name store, then the shipped static table
    -- (BIS_ItemNames.lua). The store matters when the WDB folder was wiped.
    if BIS_GetItemName then
        local name, fromClient = BIS_GetItemName(itemId)
        if name then
            DebugLog("ResolveItemNameForLink: resolved:", name)
            return name, fromClient
        end
    else
        local itemName = GetItemInfo(itemId)
        if itemName then
            DebugLog("ResolveItemNameForLink: found in WDB:", itemName)
            return itemName, true
        end
    end

    DebugLog("ResolveItemNameForLink: item not in WDB, returning nil")
    return nil, false
end

-- ============================================================================
-- ROBUST HYPERLINK EXTRACTION
-- ============================================================================
-- WoW 1.12 hyperlink format: |cFFRRGGBB|Htype:data|h[DisplayText]|h|r
-- Key: Extract FULL hyperlinks including color codes as single units

-- Find all hyperlinks in text, returning their positions and content
FindAllHyperlinks = function(text)
    local hyperlinks = {}
    local pos = 1

    while pos <= string.len(text) do
        -- Look for hyperlink start - either |c (colored) or |H (plain)
        local colorStart = string.find(text, "|c%x%x%x%x%x%x%x%x|H", pos)
        local plainStart = string.find(text, "|H", pos)

        local linkStart = nil
        local hasColor = false

        -- Determine which comes first
        if colorStart and (not plainStart or colorStart <= plainStart) then
            linkStart = colorStart
            hasColor = true
        elseif plainStart then
            -- Check if this |H is preceded by a color code (part of colored link)
            local isPartOfColoredLink = false
            if colorStart then
                local checkStart = math.max(1, plainStart - 10)
                local prefix = string.sub(text, checkStart, plainStart - 1)
                if string.len(prefix) >= 9 and string.sub(prefix, 1, 2) == "|c" then
                    local hexPart = string.sub(prefix, 3)
                    if string.len(hexPart) == 8 then
                        local valid = true
                        for i = 1, 8 do
                            local ch = string.byte(string.sub(hexPart, i, i))
                            if not ((ch >= string.byte('0') and ch <= string.byte('9')) or
                                    (ch >= string.byte('A') and ch <= string.byte('F')) or
                                    (ch >= string.byte('a') and ch <= string.byte('f'))) then
                                valid = false
                                break
                            end
                        end
                        if valid then
                            isPartOfColoredLink = true
                        end
                    end
                end
            end
            if not colorStart or plainStart < colorStart then
                if not isPartOfColoredLink then
                    linkStart = plainStart
                    hasColor = false
                else
                    -- This |H is part of a colored link; skip past it
                    pos = plainStart + 1
                end
            end
        end

        if not linkStart then
            break
        end

        -- Find the end of the hyperlink: |h[...]|h followed by optional |r
        -- Pattern: find |h[ then find ]|h
        local displayStart = string.find(text, "|h%[", linkStart)
        if not displayStart then
            pos = linkStart + 1
        else
            -- Find closing ]|h
            local displayEnd = string.find(text, "%]|h", displayStart)
            if not displayEnd then
                pos = linkStart + 1
            else
                local linkEnd = displayEnd + 2  -- Position after ]|h

                -- Check for |r after the link
                if string.sub(text, linkEnd + 1, linkEnd + 2) == "|r" then
                    linkEnd = linkEnd + 2
                end

                -- If we have color, make sure we started from |c
                local actualStart = linkStart
                if hasColor then
                    actualStart = colorStart
                end

                local fullLink = string.sub(text, actualStart, linkEnd)

                DebugLog("Found hyperlink:", string.sub(fullLink, 1, 80))

                table.insert(hyperlinks, {
                    startPos = actualStart,
                    endPos = linkEnd,
                    content = fullLink
                })

                pos = linkEnd + 1
            end
        end
    end

    return hyperlinks
end

-- Split message into segments: text and hyperlinks
-- Returns array of {type="text"|"link", content=string}
-- Split message into segments: text and hyperlinks.
-- Incoming variant resolves item/quest names for display text.
local function SplitIntoSegmentsIncoming(text)
    local segments = {}
    local hyperlinks = FindAllHyperlinks(text)

    if table.getn(hyperlinks) == 0 then
        -- No hyperlinks, entire text is translatable
        if text ~= "" then
            table.insert(segments, {type = "text", content = text, index = 1})
        end
        return segments
    end

    local lastEnd = 0
    local segIndex = 0
    for _, link in ipairs(hyperlinks) do
        -- Add text before this hyperlink
        if link.startPos > lastEnd + 1 then
            local textBefore = string.sub(text, lastEnd + 1, link.startPos - 1)
            if textBefore ~= "" then
                segIndex = segIndex + 1
                table.insert(segments, {type = "text", content = textBefore, index = segIndex})
            end
        end

        -- Resolve display name for item/quest links; mark unresolved ones for LLM translation.
        local resolvedLink = link.content
        local linkType, linkData, displayText, colorCode = ParseHyperlink(link.content)
        local skipOriginalLink = false
        if linkType == "item" then
            local itemId = GetItemIdFromLinkData(linkData)
            local resolvedName, _ = ResolveItemNameForLink(itemId)
            if resolvedName then
                -- WDB hit: rebuild with resolved English name
                if colorCode then
                    resolvedLink = "|c" .. colorCode .. "|H" .. linkType .. ":" .. linkData .. "|h[" .. resolvedName .. "]|h|r"
                else
                    resolvedLink = "|H" .. linkType .. ":" .. linkData .. "|h[" .. resolvedName .. "]|h"
                end
            else
                -- WDB miss: check if user wants unknown item names translated
                local translateUnknown = BISDB.filters and BISDB.filters.UNKNOWN_ITEM_NAMES ~= false
                if translateUnknown then
                    -- Translate foreign item names via LLM
                    segIndex = segIndex + 1
                    table.insert(segments, {type = "link", content = resolvedLink, unresolvedDisplayText = displayText, unresolvedLinkType = linkType, unresolvedLinkData = linkData, unresolvedColorCode = colorCode})
                    skipOriginalLink = true
                else
                    -- Skip translation of unknown item names — keep original foreign name in link
                    skipOriginalLink = true
                    table.insert(segments, {type = "link", content = resolvedLink})
                end
            end
        elseif linkType == "quest" then
            -- No WDB resolution for quests in vanilla WoW; mark for LLM translation
            local translateQuest = BISDB.filters and BISDB.filters.translateQuestNames ~= false
            if translateQuest then
                segIndex = segIndex + 1
                table.insert(segments, {type = "link", content = resolvedLink, unresolvedDisplayText = displayText, unresolvedLinkType = linkType, unresolvedLinkData = linkData, unresolvedColorCode = colorCode})
                skipOriginalLink = true
            else
                -- Skip translation of quest names — keep original foreign name in link
                skipOriginalLink = true
                table.insert(segments, {type = "link", content = resolvedLink})
            end
        elseif linkType == "enchant" then
            -- Enchantment links: no WDB resolution available in Vanilla WoW 1.12
            -- Check if user wants enchantment names translated via LLM
            local translateEnchant = BISDB.filters and BISDB.filters.translateEnchantNames ~= false
            if translateEnchant then
                -- Mark for LLM translation
                segIndex = segIndex + 1
                table.insert(segments, {type = "link", content = resolvedLink, unresolvedDisplayText = displayText, unresolvedLinkType = linkType, unresolvedLinkData = linkData, unresolvedColorCode = colorCode})
                skipOriginalLink = true
            else
                -- Skip translation of enchantment names — keep original display text
                skipOriginalLink = true
                table.insert(segments, {type = "link", content = resolvedLink})
            end
        end

        if not skipOriginalLink then
            table.insert(segments, {type = "link", content = resolvedLink})
        end
        lastEnd = link.endPos
    end

    -- Add text after last hyperlink
    if lastEnd < string.len(text) then
        local textAfter = string.sub(text, lastEnd + 1)
        if textAfter ~= "" then
            segIndex = segIndex + 1
            table.insert(segments, {type = "text", content = textAfter, index = segIndex})
        end
    end

    return segments
end

-- Outgoing variant: hyperlinks keep their link data; item links are rebuilt with
-- the English name when the message is being sent in English, so the receiver
-- reads "Linen Cloth" instead of the sender's localized name.
local function SplitIntoSegmentsOutgoing(text)
    local segments = {}
    local hyperlinks = FindAllHyperlinks(text)

    if table.getn(hyperlinks) == 0 then
        if text ~= "" then
            table.insert(segments, {type = "text", content = text, index = 1})
        end
        return segments
    end

    local wantEnglish = BISDB and BISDB.outgoingToLang == "en"

    local lastEnd = 0
    local segIndex = 0
    for _, link in ipairs(hyperlinks) do
        if link.startPos > lastEnd + 1 then
            local textBefore = string.sub(text, lastEnd + 1, link.startPos - 1)
            if textBefore ~= "" then
                segIndex = segIndex + 1
                table.insert(segments, {type = "text", content = textBefore, index = segIndex})
            end
        end

        -- Preserve hyperlink exactly as typed, unless an English item name is known.
        local content = link.content
        if wantEnglish then
            local linkType, linkData, displayText, colorCode = ParseHyperlink(content)
            if linkType == "item" then
                local itemId = GetItemIdFromLinkData(linkData)
                local englishName = itemId and BIS_GetItemNameEN(itemId) or nil
                if englishName and englishName ~= displayText then
                    if colorCode then
                        content = "|c" .. colorCode .. "|Hitem:" .. linkData .. "|h[" .. englishName .. "]|h|r"
                    else
                        content = "|Hitem:" .. linkData .. "|h[" .. englishName .. "]|h"
                    end
                end
            end
        end

        table.insert(segments, {type = "link", content = content})
        lastEnd = link.endPos
    end

    if lastEnd < string.len(text) then
        local textAfter = string.sub(text, lastEnd + 1)
        if textAfter ~= "" then
            segIndex = segIndex + 1
            table.insert(segments, {type = "text", content = textAfter, index = segIndex})
        end
    end

    return segments
end

-- Non-empty, non-numeric-only text segments are translatable (source language is auto-detected by LLM)
-- Segments containing only digits are skipped (e.g., "123", "456").
-- Unresolved hyperlink display texts also count as translatable content.
local function HasTranslatableContent(segments)
    for _, seg in ipairs(segments) do
        if seg.type == "text" and string.len(seg.content) > 0 then
            local stripped = string.gsub(seg.content, "%s", "")
            if not string.find(stripped, "^%d+$") then
                return true
            end
        end
        if seg.unresolvedDisplayText then
            local stripped = string.gsub(seg.unresolvedDisplayText, "%s", "")
            if string.find(stripped, "%S") and not string.find(stripped, "^%d+$") then
                return true
            end
        end
    end
    return false
end

-- Extract text-only segments for per-segment translation (no placeholders)
-- Also includes unresolved hyperlink display texts (to be translated by LLM).
-- Segments containing only blank space are removed from the reassembled message.
-- When replacedText is provided (outgoing pipeline with glossary), segments whose
-- content exactly matches a glossary replacement value are excluded from texts
-- — they are already in the target language and must not be sent to the API again.
-- Returns four values: regular texts array, unresolved texts array, item IDs for unresolved, whitespaceOnly set.
local function BuildTranslatableText(segments, replacedText)
    local texts = {}
    local unresolvedTexts = {}
    local unresolvedItemIds = {}
    local whitespaceOnly = {}
    for _, seg in ipairs(segments) do
        if seg.type == "text" then
            if string.find(seg.content, "%S") then
                local stripped = string.gsub(seg.content, "%s", "")
                if not string.find(stripped, "^%d+$") then
                    -- Outgoing glossary: skip segments that are pure glossary replacements
                    local skip = false
                    if replacedText then
                        for term, replacement in pairs(replacedText) do
                            if seg.content == replacement then
                                skip = true
                                DebugLog("Skipping glossary-replacement segment:", seg.content)
                                break
                            end
                        end
                    end
                    if not skip then
                        table.insert(texts, seg.content)
                    end
                end
            else
                whitespaceOnly[seg.index] = true
            end
        elseif seg.unresolvedDisplayText then
            local stripped = string.gsub(seg.unresolvedDisplayText, "%s", "")
            if string.find(stripped, "%S") and not string.find(stripped, "^%d+$") then
                table.insert(unresolvedTexts, seg.unresolvedDisplayText)
                -- Store ID for WDB re-check before API call (items only)
                if seg.unresolvedLinkType == "item" then
                    local itemId = GetItemIdFromLinkData(seg.unresolvedLinkData)
                    table.insert(unresolvedItemIds, itemId)
                else
                    -- Quest and enchant: nil (no WDB re-check needed)
                    table.insert(unresolvedItemIds, nil)
                end
            else
                whitespaceOnly[seg.index] = true
            end
        end
    end
    return texts, unresolvedTexts, unresolvedItemIds, whitespaceOnly
end

-- Reconstruct message by interleaving translated text segments with original links.
-- textTranslations is indexed 1-based for regular text segments.
-- unresolvedTranslations is indexed 1-based for unresolved hyperlink display texts.
-- whitespaceOnly is a set of segment indices whose content should be dropped entirely.
-- Unresolved hyperlink display texts are rebuilt with the translated name.
local function ReconstructMessage(segments, textTranslations, unresolvedTranslations, whitespaceOnly)
    local result = {}
    local transIdx = 1
    local unresolvedIdx = 1
    local segCount = table.getn(segments)

    for i, seg in ipairs(segments) do
        if seg.type == "text" then
            -- Drop segments that were originally whitespace-only
            if whitespaceOnly and whitespaceOnly[seg.index] then
                transIdx = transIdx + 1
            else
                local translated = textTranslations and textTranslations[transIdx] or seg.content
                if translated and string.len(translated) > 0 then
                    table.insert(result, translated)
                else
                    table.insert(result, seg.content) -- fallback to original
                end
                transIdx = transIdx + 1
            end
        elseif seg.unresolvedDisplayText then
            -- Drop segments that were originally whitespace-only
            if whitespaceOnly and whitespaceOnly[seg.index] then
                unresolvedIdx = unresolvedIdx + 1
            else
                local translatedName = unresolvedTranslations and unresolvedTranslations[unresolvedIdx] or seg.unresolvedDisplayText
                unresolvedIdx = unresolvedIdx + 1
                -- Add leading space before hyperlink if previous segment is text
                if i > 1 then
                    local prevSeg = segments[i - 1]
                    if prevSeg and prevSeg.type == "text" then
                        table.insert(result, " ")
                    end
                end
                if translatedName and string.len(translatedName) > 0 then
                    local linkBase = "|H" .. seg.unresolvedLinkType .. ":" .. seg.unresolvedLinkData .. "|h[" .. translatedName .. "]|h"
                    if seg.unresolvedColorCode then
                        linkBase = "|c" .. seg.unresolvedColorCode .. linkBase .. "|r"
                    end
                    table.insert(result, linkBase)
                else
                    -- LLM failed: fall back to original foreign name
                    local linkBase = "|H" .. seg.unresolvedLinkType .. ":" .. seg.unresolvedLinkData .. "|h[" .. seg.unresolvedDisplayText .. "]|h"
                    if seg.unresolvedColorCode then
                        linkBase = "|c" .. seg.unresolvedColorCode .. linkBase .. "|r"
                    end
                    table.insert(result, linkBase)
                end
                -- Always add trailing space after hyperlink when followed by text
                if i < segCount then
                    local nextSeg = segments[i + 1]
                    if nextSeg and nextSeg.type == "text" then
                        table.insert(result, " ")
                    end
                end
            end
        else
            -- Add leading space before hyperlink if previous segment is text
            if i > 1 then
                local prevSeg = segments[i - 1]
                if prevSeg and prevSeg.type == "text" then
                    table.insert(result, " ")
                end
            end
            table.insert(result, seg.content) -- link preserved as-is (resolved or outgoing)
            -- Always add trailing space after hyperlink when followed by text
            if i < segCount then
                local nextSeg = segments[i + 1]
                if nextSeg and nextSeg.type == "text" then
                    table.insert(result, " ")
                end
            end
        end
    end

    return table.concat(result)
end

-- Per-segment translation: translate each text segment individually.
-- Calls BIS_API.Translate for each segment, collects results in callback.
local function TranslateSegments(segments, callback, frame, originalAddMessage, r, g, b, id, holdTime)
    local texts, unresolvedTexts, unresolvedItemIds, whitespaceOnly = BuildTranslatableText(segments)
    local textTranslations = {}
    local unresolvedTranslations = {}
    local doneCount = 0
    local totalTextSegs = table.getn(texts)
    local totalUnresolvedSegs = table.getn(unresolvedTexts)

    if totalTextSegs == 0 and totalUnresolvedSegs == 0 then
        -- All links case: no text to translate, return original
        callback("", true)
        return
    end

    -- WDB re-check: filter out unresolved items that are now resolvable from WDB.
    -- This ensures cached translations don't persist after WDB has been populated.
    local apiUnresolvedTexts = {}
    local apiUnresolvedIndices = {}
    for i = 1, totalUnresolvedSegs do
        local itemId = unresolvedItemIds[i]
        if not itemId or ResolveItemNameForLink(itemId) then
            -- Either no item ID (non-item link), or WDB now has it — skip API call
            DebugLog("Skipping API for unresolved seg " .. i .. ": " .. (itemId and "WDB resolved" or "no item"))
        else
            -- Item name not in WDB: check if user wants unknown item names translated
            local translateUnknown = BISDB.filters and BISDB.filters.UNKNOWN_ITEM_NAMES ~= false
            if translateUnknown then
                DebugLog("Including unresolved seg " .. i .. " for API translation (unknown item names enabled)")
                table.insert(apiUnresolvedTexts, unresolvedTexts[i])
                table.insert(apiUnresolvedIndices, i)
            else
                DebugLog("Skipping unresolved seg " .. i .. ": unknown item name translation disabled")
            end
        end
        -- Non-item unresolved segments (quest/enchant): always send to API if filter enabled
        if itemId and not ResolveItemNameForLink(itemId) then
            -- This is an unresolved item that was skipped by WDB check above
        else
            -- Non-item unresolved (quest/enchant): check appropriate filter
            if BISDB.filters then
                -- Quest unresolved: check translateQuestNames
                local seg = segments and segments[i] or nil
                local shouldTranslate = false
                if seg then
                    if seg.unresolvedLinkType == "quest" then
                        shouldTranslate = BISDB.filters.translateQuestNames ~= false
                    elseif seg.unresolvedLinkType == "enchant" then
                        shouldTranslate = BISDB.filters.translateEnchantNames ~= false
                    end
                end
                if shouldTranslate then
                    DebugLog("Including unresolved seg " .. i .. " for API translation (" .. (seg and seg.unresolvedLinkType or "unknown") .. " names enabled)")
                    table.insert(apiUnresolvedTexts, unresolvedTexts[i])
                    table.insert(apiUnresolvedIndices, i)
                else
                    DebugLog("Skipping unresolved seg " .. i .. ": " .. (seg and seg.unresolvedLinkType or "unknown") .. " name translation disabled")
                end
            end
        end
    end

    local apiTotalUnresolved = table.getn(apiUnresolvedTexts)
    local apiTotalSegs = totalTextSegs + apiTotalUnresolved

    -- Send all segments to the API for translation.
    local function onTranslation(idx, translation, err)
        if translation and string.len(translation) > 0 then
            if idx <= totalTextSegs then
                textTranslations[idx] = translation
            else
                local origIdxVal = apiUnresolvedIndices[idx - totalTextSegs]
                unresolvedTranslations[origIdxVal] = translation
            end
        end
        doneCount = doneCount + 1

        if doneCount >= apiTotalSegs then
            -- Reconstruct message from API translations and hyperlinks.
            local result = {}
            local transIdx = 1
            local unresolvedIdx = 1
            local segCount = table.getn(segments)
            for i, seg in ipairs(segments) do
                if seg.type == "text" then
                    if whitespaceOnly and whitespaceOnly[seg.index] then
                        transIdx = transIdx + 1
                    else
                        local translated = textTranslations[transIdx] or seg.content
                        if translated ~= seg.content then
                            -- API translation; keep as-is (no spaces, join separator adds them)
                        else
                            -- Fallback: strip original spacing to avoid double-spaces
                            translated = string.gsub(seg.content, "^%s+", "")
                            translated = string.gsub(translated, "%s+$", "")
                        end
                        table.insert(result, translated)
                        transIdx = transIdx + 1
                    end
                elseif seg.unresolvedDisplayText then
                    if whitespaceOnly and whitespaceOnly[seg.index] then
                        -- skip
                    else
                        local translatedName = unresolvedTranslations and unresolvedTranslations[unresolvedIdx] or seg.unresolvedDisplayText
                        unresolvedIdx = unresolvedIdx + 1
                        -- Add leading space before hyperlink if previous segment is text
                        if i > 1 then
                            local prevSeg = segments[i - 1]
                            if prevSeg and prevSeg.type == "text" then
                                table.insert(result, " ")
                            end
                        end
                        if translatedName and string.len(translatedName) > 0 then
                            local linkBase = "|H" .. seg.unresolvedLinkType .. ":" .. seg.unresolvedLinkData .. "|h[" .. translatedName .. "]|h"
                            if seg.unresolvedColorCode then
                                linkBase = "|c" .. seg.unresolvedColorCode .. linkBase .. "|r"
                            end
                            table.insert(result, linkBase)
                        else
                            local linkBase = "|H" .. seg.unresolvedLinkType .. ":" .. seg.unresolvedLinkData .. "|h[" .. seg.unresolvedDisplayText .. "]|h"
                            if seg.unresolvedColorCode then
                                linkBase = "|c" .. seg.unresolvedColorCode .. linkBase .. "|r"
                            end
                            table.insert(result, linkBase)
                        end
                        -- Always add trailing space after hyperlink when followed by text
                        if i < segCount then
                            local nextSeg = segments[i + 1]
                            if nextSeg and nextSeg.type == "text" then
                                table.insert(result, " ")
                            end
                        end
                    end
                else
                    -- Add leading space before hyperlink if previous segment is text
                    if i > 1 then
                        local prevSeg = segments[i - 1]
                        if prevSeg and prevSeg.type == "text" then
                            table.insert(result, " ")
                        end
                    end
                    table.insert(result, seg.content)
                    -- Always add trailing space after hyperlink when followed by text
                    if i < segCount then
                        local nextSeg = segments[i + 1]
                        if nextSeg and nextSeg.type == "text" then
                            table.insert(result, " ")
                        end
                    end
                end
            end

            local reconstructed = table.concat(result)
            callback(reconstructed, true)
        end
    end

    for i = 1, totalTextSegs do
        (function(idx)
            BIS_API.Translate(texts[idx][1], function(translation, err)
                onTranslation(idx, translation, err)
            end)
        end)(i)
    end
    for i = 1, apiTotalUnresolved do
        (function(idx)
            BIS_API.Translate(apiUnresolvedTexts[idx], function(translation, err)
                onTranslation(totalTextSegs + idx, translation, err)
            end)
        end)(i)
    end
end

-- ============================================================================
-- GLOSSARY TERM REPLACEMENT
-- ============================================================================
-- Pre-process known gaming terms (Chinese/English shorthand) before API
-- translation. Reduces API cost and improves consistency for common WoW
-- raiding terminology. Only active for Chinese↔English pairs.

-- Escape special regex characters in a string (Lua 5.0 compatible).
local function EscapeRegex(s)
    s = string.gsub(s, "([%-.%[%]+%?%(%)*%+%|%[%]%{}])", "\\%1")
    return s
end

-- Apply glossary replacement to text.
-- Uses word-boundary-aware matching: terms are only replaced when they appear
-- as standalone words (bounded by whitespace, punctuation, or string start/end),
-- not as substrings of other words. Case-insensitive for English terms.
-- Check if position pos falls inside a WoW color code region (|c + 8 hex chars).
-- Color codes use format |cFFRRGGBB (alpha + RGB, 8 hex digits).
-- Returns true if pos is within a valid color code region, false otherwise.
local function IsInColorCode(text, pos)
    local scan = 1
    while scan <= string.len(text) do
        local cStart = string.find(text, "|c", scan)
        if not cStart then break end
        local hexPart = string.sub(text, cStart + 2, cStart + 9)
        if string.len(hexPart) == 8 then
            local valid = true
            for i = 1, 8 do
                local ch = string.sub(hexPart, i, i)
                if not string.find(ch, "[0-9a-fA-F]") then
                    valid = false
                    break
                end
            end
            if valid then
                local hexEnd = cStart + 9
                if pos >= cStart and pos <= hexEnd then
                    return true
                end
                scan = hexEnd + 1
            else
                scan = cStart + 1
            end
        else
            scan = cStart + 1
        end
    end
    return false
end

-- Check if position pos falls inside a WoW hyperlink region (|H...|h).
-- Hyperlinks may optionally start with a color code |cRRGGBB before |H.
-- Returns true if pos is within any hyperlink bracket region.
local function IsInHyperlink(text, pos)
    local scan = 1
    while scan <= string.len(text) do
        local hStart = string.find(text, "|H", scan)
        if not hStart then break end

        -- Check for optional color code before |H
        local cStart = hStart
        local hasColor = false
        if hStart > 1 and string.sub(text, hStart - 10, hStart - 2) == "|c" then
            local hexPart = string.sub(text, hStart - 8, hStart - 1)
            if string.len(hexPart) == 8 then
                local valid = true
                for i = 1, 8 do
                    local ch = string.sub(hexPart, i, i)
                    if not string.find(ch, "[0-9a-fA-F]") then
                        valid = false
                        break
                    end
                end
                if valid then
                    hasColor = true
                    cStart = hStart - 10
                end
            end
        end

        -- Verify this |H is followed by [ (valid hyperlink structure)
        local bracketPos = string.find(text, "|h%[", hStart)
        if not bracketPos then
            scan = hStart + 1
            break
        end

        -- Find closing ]|h
        local closeBracket = string.find(text, "%]|h", bracketPos)
        if not closeBracket then
            scan = hStart + 1
            break
        end

        local linkEnd = closeBracket + 2
        -- Check for |r after link
        if string.sub(text, linkEnd + 1, linkEnd + 2) == "|r" then
            linkEnd = linkEnd + 2
        end

        local actualStart = cStart
        if hasColor then
            actualStart = cStart
        end

        if pos >= actualStart and pos <= linkEnd then
            return true
        end

        scan = linkEnd + 1
    end
    return false
end

-- Match and replace a single glossary term in result text, skipping color code and hyperlink regions.
-- For Latin terms: resultLower is the lowercased version of result.
-- Returns updated result, resultLower, next search position, and whether a match was made.
local function MatchAndReplaceTerm(result, resultLower, term, termLower, replacement, pos, isLatin)
    if not resultLower then resultLower = result end
    while pos <= string.len(resultLower) do
        local matchPos = string.find(resultLower, termLower, pos, true)
        if not matchPos then break end

        -- Skip if match falls inside a color code or hyperlink region
        if IsInColorCode(result, matchPos) or IsInHyperlink(result, matchPos) then
            pos = matchPos + 1
            resultLower = string.lower(result)
            -- Loop naturally continues to next iteration
        else
            if isLatin then
                -- Check word boundaries in the lowercased version
                local beforeOk = (matchPos == 1) or not string.find(string.sub(resultLower, matchPos - 1, matchPos - 1), "[%a]")
                local afterEnd = matchPos + string.len(termLower) - 1
                local afterOk = (afterEnd == string.len(resultLower)) or not string.find(string.sub(resultLower, afterEnd + 1, afterEnd + 1), "[%a]")

                if beforeOk and afterOk then
                    DebugLog("Glossary match: '" .. term .. "' → '" .. replacement .. "'")
                    result = string.sub(result, 1, matchPos - 1) .. replacement .. string.sub(result, afterEnd + 1)
                    resultLower = string.sub(resultLower, 1, matchPos - 1) .. replacement .. string.sub(resultLower, afterEnd + 1)
                    pos = matchPos + string.len(replacement)
                else
                    pos = matchPos + 1
                end
            else
                -- Pure CJK terms: word boundary via non-CJK characters
                local beforeOk = (matchPos == 1) or string.find(string.sub(result, matchPos - 1, matchPos - 1), "[^%u4E00-%u9FFF%s%p]")
                local afterEnd = matchPos + string.len(term) - 1
                local afterOk = (afterEnd == string.len(result)) or string.find(string.sub(result, afterEnd + 1, afterEnd + 1), "[^%u4E00-%u9FFF%s%p]")

                if beforeOk and afterOk then
                    DebugLog("Glossary match: '" .. term .. "' → '" .. replacement .. "'")
                    result = string.sub(result, 1, matchPos - 1) .. replacement .. string.sub(result, afterEnd + 1)
                    pos = matchPos + string.len(replacement)
                else
                    pos = matchPos + 1
                end
            end
        end
    end
    return result, resultLower, pos
end

local function ApplyGlossary(text, glossary)
    if not text or not glossary then return text end
    local result = text
    for term, replacement in pairs(glossary) do
        if string.len(term) > 1 then
            -- English/Latin terms: case-insensitive word-boundary matching
            if string.find(term, "%a") then
                local termLower = string.lower(term)
                local resultLower = string.lower(result)
                local pos = 1
                result, resultLower, pos = MatchAndReplaceTerm(result, resultLower, term, termLower, replacement, pos, true)
            else
                -- Pure CJK terms: word boundary via non-CJK characters
                local pos = 1
                result, _, pos = MatchAndReplaceTerm(result, nil, term, term, replacement, pos, false)
            end
        end
    end
    return result
end

-- Split a glossary-applied segment into sub-segments at glossary replacement
-- positions. Returns a table of {type="text", content=ChineseText} segments
-- interleaved with {type="glossary", content=EnglishReplacement} segments.
local function SplitGlossarySegment(segmentContent, glossary)
    local subSegments = {}

    -- Find all glossary replacements in the segment
    local replacements = {}
    for term, replacement in pairs(glossary) do
        local pos = string.find(segmentContent, replacement, 1, true)
        if pos then
            table.insert(replacements, {pos = pos, replacement = replacement})
        end
    end

    -- Sort by position, then deduplicate: if multiple glossary entries share
    -- the same replacement string, keep only one (the first occurrence).
    table.sort(replacements, function(a, b) return a.pos < b.pos end)
    local deduped = {}
    local seen = {}
    for _, r in ipairs(replacements) do
        if not seen[r.pos .. "|" .. r.replacement] then
            seen[r.pos .. "|" .. r.replacement] = true
            table.insert(deduped, r)
        end
    end
    replacements = deduped

    -- Remove overlapping replacements: if one replacement is a substring of
    -- another at the same or earlier position, keep only the longer one.
    -- This prevents fragments like "ed before..." from being created when
    -- "Killed before", "Killed", "Kill" etc. all match in the same span.
    local overlapRemoved = {}
    for i, r1 in ipairs(replacements) do
        local keep = true
        for j, r2 in ipairs(replacements) do
            if i ~= j and r2.pos <= r1.pos then
                -- r2 starts at or before r1; if r1 is fully within r2, mark as fragment
                local r2End = r2.pos + string.len(r2.replacement) - 1
                local r1End = r1.pos + string.len(r1.replacement) - 1
                if r1.pos >= r2.pos and r1End <= r2End then
                    keep = false
                    break
                end
            end
        end
        if keep then
            table.insert(overlapRemoved, r1)
        end
    end
    replacements = overlapRemoved

    local lastPos = 1
    for _, rep in ipairs(replacements) do
        local startPos = rep.pos
        -- Text before the replacement
        if startPos > lastPos then
            local textBefore = string.sub(segmentContent, lastPos, startPos - 1)
            textBefore = string.gsub(textBefore, "^%s+", "")
            textBefore = string.gsub(textBefore, "%s+$", "")
            if string.find(textBefore, "%S") then
                table.insert(subSegments, {type = "text", content = textBefore})
            end
        end
        -- The glossary replacement
        table.insert(subSegments, {type = "glossary", content = rep.replacement})
        lastPos = startPos + string.len(rep.replacement)
    end

    -- Remaining text after last replacement
    if lastPos <= string.len(segmentContent) then
        local remaining = string.sub(segmentContent, lastPos)
        remaining = string.gsub(remaining, "^%s+", "")
        remaining = string.gsub(remaining, "%s+$", "")
        if string.find(remaining, "%S") then
            -- Check if remaining text is itself a glossary replacement
            -- (e.g. same replacement string appears multiple times after ApplyGlossary)
            local isGlossaryRep = false
            for term, replacement in pairs(glossary) do
                if remaining == replacement then
                    isGlossaryRep = true
                    break
                end
            end
            if isGlossaryRep then
                table.insert(subSegments, {type = "glossary", content = remaining})
            else
                table.insert(subSegments, {type = "text", content = remaining})
            end
        end
    end

    return subSegments
end

-- ============================================================================
-- CHAT FRAME HOOKING
-- ============================================================================

local function HookChatFrames()
    if not originalAddMessage and DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        originalAddMessage = DEFAULT_CHAT_FRAME.AddMessage
    end

    for i = 1, NUM_CHAT_WINDOWS do
        local frameName = "ChatFrame" .. i
        local frame = getglobal(frameName)

        if frame and frame.AddMessage and not frame.BISHooked then
            frame.BISHooked = true
            local frameOriginalAddMessage = frame.AddMessage

            frame.AddMessage = function(self, text, r, g, b, id, holdTime)
                -- Debug: log event name and channel for every message
                DebugLog("[EVENT] event=", tostring(currentEventName), " channel=", tostring(currentIncomingChannel), " text=", string.sub(text, 1, 60))

                -- Messages carrying a {##} tag from another addon user:
                -- Compare both sender language codes (incoming lang code and
                -- outgoing lang code) against receiver's incomingToLang.  If either
                -- matches, strip the bilingual separator "//" and display only the
                -- half that is already in the receiver's language — no further
                -- translation needed.  Old-format {{WT}} tags are stripped but
                -- still translated for backward compatibility.
                local cleanText, hasTag, senderLangCode, targetLangCode = StripTag(text)
                if hasTag then
                    if senderLangCode then
                        local myLang = BISDB and BISDB.incomingToLang or "en"
                        local matchLang = nil
                        if string.lower(senderLangCode) == string.lower(myLang) then
                            matchLang = senderLangCode
                        elseif string.lower(targetLangCode) == string.lower(myLang) then
                            matchLang = targetLangCode
                        end
                        if matchLang then
                            -- alwaysShowOriginal controls two behaviors:
                            -- 1) Show original locally in outgoing when bi-lingual split is disabled
                            -- 2) Strip bilingual suffix (" // ...") in incoming when {##} matches our language
                            if BISDB.alwaysShowOriginal then
                                local sepPos = string.find(cleanText, " // ", 1, true)
                                if sepPos then
                                    local firstHalf  = string.sub(cleanText, 1, sepPos - 1)
                                    local secondHalf = string.sub(cleanText, sepPos + 4)
                                    if string.lower(matchLang) == string.lower(senderLangCode) then
                                        text = firstHalf  -- sender's incoming lang
                                    else
                                        -- Extract the prefix from firstHalf (e.g. "[Jim] says: ")
                                        -- so that the receiver sees the prefix on the translation too.
                                        local prefixEnd = string.find(firstHalf, ": ", 1, true)
                                        local prefix = prefixEnd and string.sub(firstHalf, 1, prefixEnd + 1) or ""
                                        text = prefix .. secondHalf  -- sender's outgoing lang
                                    end
                                else
                                    text = cleanText
                                end
                            else
                                -- Strip the {##} tag but keep the bilingual message intact
                                -- so both sender's and receiver's language halves are visible.
                                text = cleanText
                            end
                            frameOriginalAddMessage(self, text, r, g, b, id, holdTime)
                            return
                        end
                        text = cleanText  -- no match: strip tag, continue to translation
                    else
                        -- Old format ({{WT}}): strip and still translate (backward compat)
                        -- Also detect sender as addon user with Legacy version
                        if currentSender and BIS_AddonDetect_AddDetected then
                            BIS_AddonDetect_AddDetected(currentSender, nil, "Legacy", nil, nil)
                        end
                        text = cleanText
                    end
                end


                if not BISDB or not BISDB.enabled then
                    frameOriginalAddMessage(self, text, r, g, b, id, holdTime)
                    return
                end

                -- AFK pause: while the /afk flag is up the player is away from the
                -- keyboard, so incoming lines are left untranslated (no API spend).
                if BISDB.pauseWhenAFK then
                    local afk = false
                    local ok, value = pcall(UnitIsAFK, "player")
                    if ok then afk = value and true or false end
                    if afk then
                        frameOriginalAddMessage(self, text, r, g, b, id, holdTime)
                        return
                    end
                end

                -- Check incoming channel filter
                if currentIncomingChannel then
                    local channels = BISDB.channels
                    if channels and not channels[currentIncomingChannel] then
                        frameOriginalAddMessage(self, text, r, g, b, id, holdTime)
                        return
                    end
                end

                -- [COMMENTED OUT] Pattern-based combat message detection (supplements event-based COMBAT_EVENTS)
                -- Catches combat messages that may slip through event detection.
                -- To restore, remove the comment markers.
                -- local function IsCombatMessageByText(text)
                --     -- Damage dealing
                --     if string.find(text, " deals ", nil, true) then
                --         return true
                --     end
                --     -- Damage taken
                --     if string.find(text, " suffers ", nil, true) then
                --         return true
                --     end
                --     -- Damage received (with damage keyword to avoid false positives)
                --     if string.find(text, " receives ", nil, true) and string.find(text, " damage ", nil, true) then
                --         return true
                --     end
                --     -- Damage reflection
                --     if string.find(text, " reflects ", nil, true) then
                --         return true
                --     end
                --     -- Hit / miss / crit
                --     if string.find(text, " hits ", nil, true) then
                --         return true
                --     end
                --     if string.find(text, " crits ", nil, true) then
                --         return true
                --     end
                --     if string.find(text, " misses ", nil, true) then
                --         return true
                --     end
                --     -- Evasion / parry / dodge
                --     if string.find(text, " evades.", nil, true) then
                --         return true
                --     end
                --     if string.find(text, " parries.", nil, true) then
                --         return true
                --     end
                --     if string.find(text, " dodges.", nil, true) then
                --         return true
                --     end
                --     -- Spell gain/loss (buff/debuff application)
                --     if string.find(text, " gains ", nil, true) then
                --         return true
                --     end
                --     if string.find(text, " loses ", nil, true) then
                --         return true
                --     end
                --     -- Spell affliction
                --     if string.find(text, " is afflicted by ", nil, true) then
                --         return true
                --     end
                --     -- Spell resistance
                --     if string.find(text, " was resisted by ", nil, true) then
                --         return true
                --     end
                --     -- Spell failure / immunity
                --     if string.find(text, " is immune", nil, true) then
                --         return true
                --     end
                --     if string.find(text, " fails", nil, true) then
                --         return true
                --     end
                --     -- Spell effect removal (debuff/aura removal)
                --     if string.find(text, " removed", nil, true) then
                --         return true
                --     end
                --     return false
                -- end

                -- Skip system messages (loot, money, skill, etc.)
                -- Detected via ChatFrame_OnEvent flag.
                local skipSystem = currentIsSystemMessage
                if skipSystem then
                    local doSkip = not (BISDB.filters and BISDB.filters.SYSTEM)
                    if doSkip then
                        frameOriginalAddMessage(self, text, r, g, b, id, holdTime)
                        return
                    end
                end

                -- Skip combat messages when disabled (includes all spell/aura events)
                -- Text-based fallback (IsCombatMessageByText) is commented out for testing.
                if currentIsCombatMessage and not (BISDB.filters and BISDB.filters.COMBAT) then
                    frameOriginalAddMessage(self, text, r, g, b, id, holdTime)
                    return
                end

                -- Skip player emotes when disabled (use currentIsPlayerEmote for precise control)
                if currentIsPlayerEmote and not (BISDB.filters and BISDB.filters.PLAYER_EMOTE) then
                    frameOriginalAddMessage(self, text, r, g, b, id, holdTime)
                    return
                end

                -- Skip NPC speech / monster events when disabled (use currentIsMonsterNPC to avoid catching player emotes)
                if currentIsMonsterNPC and not (BISDB.filters and BISDB.filters.MONSTER_NPC_EMOTE) then
                    frameOriginalAddMessage(self, text, r, g, b, id, holdTime)
                    return
                end

                -- Skip Battleground system messages when disabled
                if currentIsBGSystem and not (BISDB.filters and BISDB.filters.BATTLEGROUND_MESSAGES) then
                    frameOriginalAddMessage(self, text, r, g, b, id, holdTime)
                    return
                end

                -- DamageMeters messages: detect by prefix, never translate, only show
                -- when showHiddenAddon is enabled.  DamageMeters sends colored text via
                -- DMPrint (direct AddMessage) and via ChatThrottleLib:SendAddonMessage
                -- ("RAID"), both of which reach the hooked AddMessage.  Check BEFORE addon
                -- filter because DamageMeters messages are also addon messages and would
                -- otherwise get {##} tag appended at the addon filter.
                local function IsDamageMetersMessage(t)
                    -- DMPrint outputs colored text directly to the chat frame
                    local stripped = string.gsub(t, "^%s+", "")
                    -- Strip WoW color codes (|cFFRRGGBB) so prefix detection works on colored text
                    local clean = string.gsub(stripped, "^|c%x%x%x%x%x%x%x%x", "")
                    -- Use string.find with ^ anchor for prefix detection (avoids string.sub length mismatch)
                    -- Check for DamageMeters: prefix, or any SYNC_/REQ_ prefix (DamageMeters protocol messages)
                    local isDmg = string.find(clean, "^DamageMeters:") or string.find(clean, "^SYNC_") or string.find(clean, "^REQ_")
                    DebugLog("[DM-CHECK] clean=", clean, " match=", isDmg ~= nil)
                    return isDmg ~= nil
                end
                if currentIsDamageMeters or IsDamageMetersMessage(text) then
                    DebugLog("[FILTER] SKIP: DamageMeters message")
                    if BISDB and BISDB.showHiddenAddon then
                        -- Display but never translate — no {##} tag needed since messages are never sent to API
                        frameOriginalAddMessage(self, text, r, g, b, id, holdTime)
                    else
                        -- Silently skip
                    end
                    return
                end

                -- Addon messages are never translated, regardless of settings;
                -- append {##} tag so other BIStranslate instances skip re-translation.
                -- Also skip when the message is being re-displayed by OnAddonMessage
                -- (the ChatFrame_OnEvent context has been reset, so currentIsAddonMessage
                -- is false — BIS_DisplayingAddonMessage catches that case).
                if currentIsAddonMessage or BIS_DisplayingAddonMessage then
                    DebugLog("[FILTER] SKIP: addon message (addonFlag=", tostring(currentIsAddonMessage), " displayFlag=", tostring(BIS_DisplayingAddonMessage), ")")
                    frameOriginalAddMessage(self, text .. GetBitTag(), r, g, b, id, holdTime)
                    return
                end

                -- Skip BIS internal addon messages (debug output, slash command responses)
                -- These are addon-internal messages, not player chat.
                local bisCheck = string.gsub(text, "^%s+", "")
                bisCheck = string.gsub(bisCheck, "^|c%x%x%x%x%x%x%x%x", "")
                if string.sub(bisCheck, 1, 5) == "[BIS]" then
                    DebugLog("[FILTER] SKIP: BIS internal message")
                    frameOriginalAddMessage(self, text, r, g, b, id, holdTime)
                    return
                end

                -- Whitelist gate: only known user-chat events reach the translation
                -- pipeline.  This acts as a conservative default — unknown events are
                -- silently passed through without translation.
                if not currentIsChatMessage then
                    DebugLog("[FILTER] SKIP: unknown chat event (", tostring(currentEventName), ")")
                    frameOriginalAddMessage(self, text, r, g, b, id, holdTime)
                    return
                end

                -- Log original message for debugging
                -- Also show which filter caught this (if any) and whether it's skipped or sent to API
                DebugLog("[FILTER-TRACE] event=", tostring(currentEventName), " channel=", tostring(currentIncomingChannel),
                    " sys=", tostring(currentIsSystemMessage), " cmb=", tostring(currentIsCombatMessage),
                    " emt=", tostring(currentIsPlayerEmote), " npc=", tostring(currentIsMonsterNPC),
                    " bg=", tostring(currentIsBGSystem), " add=", tostring(currentIsAddonMessage),
                    " chat=", tostring(currentIsChatMessage),
                    " dmg=", tostring(currentIsDamageMeters), " bis=", string.sub(text, 1, 5),
                    " dm=", IsDamageMetersMessage(text))
                DebugLog("[FILTER-TRACE] NO FILTER MATCHED -> sending to API:", string.sub(text, 1, 60))
                DebugLog("ORIGINAL MSG:", text)
                DebugLog("(lang:", tostring(currentLangCode), ")")
                -- Raw message with color codes escaped so they're visible
                local rawMsg = string.gsub(text, "|c(%x%x%x%x%x%x%x%x)", "|c[%1]")
                DebugLog("RAW MSG:", rawMsg)

                -- Apply glossary before segmentation (only for Chinese↔English pairs)
                local textToTranslate = text
                local glossaryApplied = false
                local glossaryReplacement = ""
                local incomingLang = BISDB.incomingToLang
                if BISDB.glossaryEnabled then
                    if incomingLang == "zh" and BISGlossaryENtoZH then
                        textToTranslate = ApplyGlossary(text, BISGlossaryENtoZH)
                        glossaryApplied = true
                        glossaryReplacement = textToTranslate
                        DebugLog("Glossary applied (EN→ZH):", textToTranslate)
                    elseif incomingLang == "en" and BISGlossaryZHtoEN then
                        textToTranslate = ApplyGlossary(text, BISGlossaryZHtoEN)
                        glossaryApplied = true
                        glossaryReplacement = textToTranslate
                        DebugLog("Glossary applied (ZH→EN):", textToTranslate)
                    end
                end

                -- Split into segments (text and hyperlinks) — incoming variant resolves item names
                local segments = SplitIntoSegmentsIncoming(textToTranslate)

                -- Track original segments (before glossary) for per-segment comparison
                local originalSegments = SplitIntoSegmentsIncoming(text)

                DebugLog("Segments found:", table.getn(segments))
                for idx, seg in ipairs(segments) do
                    DebugLog("  Seg", idx, seg.type, ":", seg.content)
                end

                -- Split glossary-matched segments into sub-segments (text vs glossary terms)
                if glossaryApplied then
                    local currentGlossary = incomingLang == "zh" and BISGlossaryENtoZH or BISGlossaryZHtoEN
                    for idx = table.getn(segments), 1, -1 do
                        local seg = segments[idx]
                        if seg.type == "text" then
                            local origSeg = originalSegments[idx] and originalSegments[idx].content or ""
                            if origSeg ~= seg.content then
                                local subSegs = SplitGlossarySegment(seg.content, currentGlossary)
                                if table.getn(subSegs) > 1 then
                                    -- Replace the original segment with sub-segments
                                    table.remove(segments, idx)
                                    for i = table.getn(subSegs), 1, -1 do
                                        table.insert(segments, idx, subSegs[i])
                                    end
                                end
                            end
                        end
                    end
                    -- Update segment count after splitting
                    DebugLog("Segments after split:", table.getn(segments))
                    for idx, seg in ipairs(segments) do
                        DebugLog("  Seg", idx, seg.type, ":", seg.content)
                    end
                end

                -- Check if there's translatable content (non-empty text outside hyperlinks)
                if not HasTranslatableContent(segments) then
                    frameOriginalAddMessage(self, text, r, g, b, id, holdTime)
                    return
                end

                -- Build text to send to translation API (text-only segments)
                local textToTranslate, unresolvedTexts, _, whitespaceOnly = BuildTranslatableText(segments)

                DebugLog("To translate:", table.concat(textToTranslate))

                -- Check cache first
                local cached, found = BIS_CacheGet(text)
                if found then
                    DebugLog("Cache hit")
                    BIS_API.TrackCacheHit(string.len(text))
                    frameOriginalAddMessage(self, cached, r, g, b, id, holdTime)
                    return
                end

                -- Need API translation — per-segment approach
                if BIS_API and BIS_API.IsAvailable() then
                    messageCounter = messageCounter + 1
                    local msgId = tostring(messageCounter)

                    pendingMessages[msgId] = {
                        frame = self,
                        originalAddMessage = frameOriginalAddMessage,
                        originalText = text,
                        segments = segments,
                        r = r,
                        g = g,
                        b = b,
                        id = id,
                        holdTime = holdTime,
                        timestamp = GetTime()
                    }

                    DebugLog("Queued for API:", msgId)

                    -- Per-segment translation: translate each text segment individually
                    local translatedSegments = {}
                    local textTranslations = {}
                    local unresolvedTranslations = {}
                    local doneCount = 0
                    local totalTextSegs = table.getn(textToTranslate)
                    local totalUnresolvedSegs = table.getn(unresolvedTexts)
                    local glossarySegCount = 0

                    local function onTranslation(idx, translation, err)
                        if err then
                            DebugLog("Translation error segment " .. idx .. ":", err)
                        else
                            DebugLog("Segment " .. idx .. " translation:", string.len(translation or "") > 0 and translation or "(empty)")
                        end
                        if translation and string.len(translation) > 0 then
                            if idx <= totalTextSegs then
                                textTranslations[idx] = translation
                            else
                                unresolvedTranslations[idx - totalTextSegs] = translation
                            end
                        end
                        doneCount = doneCount + 1

                        local threshold = totalTextSegs + totalUnresolvedSegs + glossarySegCount
                        if doneCount >= threshold then
                            -- Verify all text translations have been received before proceeding
                            -- Glossary callbacks increment doneCount synchronously but don't populate textTranslations
                            local allReceived = true
                            for t = 1, totalTextSegs do
                                if not textTranslations[t] then
                                    allReceived = false
                                    break
                                end
                            end
                            if not allReceived then
                                return
                            end

                            local pending = pendingMessages[msgId]
                            if pending then
                                pendingMessages[msgId] = nil

                                if timedOutMessages[msgId] then
                                    DebugLog('Callback received after timeout, skipping')
                                    return
                                end

                                DebugLog("Reconstruction: totalTextSegs=" .. totalTextSegs .. ", totalUnresolvedSegs=" .. totalUnresolvedSegs .. ", doneCount=" .. doneCount)
                                for t = 1, totalTextSegs do
                                    DebugLog("  Translation[" .. t .. "]: " .. (textTranslations[t] or "(missing)"))
                                end

                                -- Post-process: reconstruct message with translated segments
                                local result = {}
                                local transIdx = 1
                                local unresolvedIdx = 1
                                local segList = pending.segments
                                local segCount = table.getn(segList)
                                for i = 1, segCount do
                                    local seg = segList[i]
                                    if seg.type == 'text' then
                                        if whitespaceOnly and whitespaceOnly[seg.index] then
                                            transIdx = transIdx + 1
                                        else
                                            local translated = textTranslations[transIdx] or seg.content
                                            -- Preserve embedded spacing — join without separator preserves it
                                            table.insert(result, translated)
                                        end
                                        transIdx = transIdx + 1
                                    elseif seg.unresolvedDisplayText then
                                        if whitespaceOnly and whitespaceOnly[seg.index] then
                                            -- skip
                                        else
                                            local translatedName = unresolvedTranslations and unresolvedTranslations[unresolvedIdx] or seg.unresolvedDisplayText
                                            unresolvedIdx = unresolvedIdx + 1
                                            -- Add leading space before hyperlink if previous segment is text
                                            if i > 1 then
                                                local prevSeg = segList[i - 1]
                                                if prevSeg and prevSeg.type == 'text' then
                                                    table.insert(result, " ")
                                                end
                                            end
                                            if translatedName and string.len(translatedName) > 0 then
                                                local linkBase = '|H' .. seg.unresolvedLinkType .. ':' .. seg.unresolvedLinkData .. '|h[' .. translatedName .. ']|h'
                                                if seg.unresolvedColorCode then
                                                    linkBase = '|c' .. seg.unresolvedColorCode .. linkBase .. '|r'
                                                end
                                                table.insert(result, linkBase)
                                            else
                                                local linkBase = '|H' .. seg.unresolvedLinkType .. ':' .. seg.unresolvedLinkData .. '|h[' .. seg.unresolvedDisplayText .. ']|h'
                                                if seg.unresolvedColorCode then
                                                    linkBase = '|c' .. seg.unresolvedColorCode .. linkBase .. '|r'
                                                end
                                                table.insert(result, linkBase)
                                            end
                                            -- Always add trailing space after hyperlink when followed by text
                                            if i < segCount then
                                                local nextSeg = segList[i + 1]
                                                if nextSeg and nextSeg.type == 'text' then
                                                    table.insert(result, " ")
                                                end
                                            end
                                        end
                                    else
                                        -- Add leading space before hyperlink if previous segment is text
                                        if i > 1 then
                                            local prevSeg = segList[i - 1]
                                            if prevSeg and prevSeg.type == 'text' then
                                                table.insert(result, " ")
                                            end
                                        end
                                        table.insert(result, seg.content)
                                        -- Always add trailing space after hyperlink when followed by text
                                        if i < segCount then
                                            local nextSeg = segList[i + 1]
                                            if nextSeg and nextSeg.type == 'text' then
                                                table.insert(result, " ")
                                            end
                                        end
                                    end
                                end

                                local finalText = table.concat(result)

                                local elapsed = GetTime() - pending.timestamp
                                DebugLog('Final:', finalText)
                                DebugLog('Translation time: ' .. string.format("%.3f", elapsed) .. 's')

                                -- Debug: Check if links still have proper structure
                                if string.find(finalText, '|H') and string.find(finalText, '|h') then
                                    DebugLog('Final has |H and |h markers - link structure OK')
                                else
                                    DebugLog('WARNING: Final missing link markers!')
                                end

                                BIS_CacheSave(pending.originalText, finalText)
                                pending.originalAddMessage(pending.frame, finalText, pending.r, pending.g, pending.b, pending.id, pending.holdTime)
                            end
                        end
                    end

                    -- Map text segment indices to segments array indices
                    local textSegToSegIdx = {}
                    local segIdx = 0
                    for si = 1, table.getn(segments) do
                        if segments[si].type == "text" then
                            segIdx = segIdx + 1
                            textSegToSegIdx[segIdx] = si
                        elseif segments[si].type == "glossary" then
                            glossarySegCount = glossarySegCount + 1
                        end
                    end

                    for i = 1, totalTextSegs do
                        (function(idx)
                            local segIdx = textSegToSegIdx[idx]
                            local seg = segments[segIdx]
                            -- Skip API for glossary-type segments (already English)
                            if seg.type == "glossary" then
                                DebugLog("Skipping API for glossary sub-segment:", seg.content)
                                onTranslation(idx, nil, nil)
                            else
                                -- Also skip API for content matching a glossary replacement (already English)
                                local content = textToTranslate[idx]
                                if glossaryApplied and currentGlossary then
                                    local isGlossaryMatch = false
                                    for term, replacement in pairs(currentGlossary) do
                                        if content == replacement then
                                            isGlossaryMatch = true
                                            break
                                        end
                                    end
                                    if isGlossaryMatch then
                                        DebugLog("Skipping API for glossary-matched content:", content)
                                        onTranslation(idx, nil, nil)
                                    else
                                        -- Guard against empty/mismatched segment after glossary processing
                                        if not content or content == "" then
                                            DebugLog("Skipping empty segment after glossary processing:", idx)
                                            textTranslations[idx] = seg.content
                                            onTranslation(idx, nil, "Skipped: empty after glossary processing")
                                        else
                                            BIS_API.Translate(content, function(translation, err)
                                                onTranslation(idx, translation, err)
                                            end)
                                        end
                                    end
                                else
                                    -- Guard against empty/mismatched segment after glossary processing
                                    if not content or content == "" then
                                        DebugLog("Skipping empty segment after glossary processing:", idx)
                                        textTranslations[idx] = seg.content
                                        onTranslation(idx, nil, "Skipped: empty after glossary processing")
                                    else
                                        BIS_API.Translate(content, function(translation, err)
                                            onTranslation(idx, translation, err)
                                        end)
                                    end
                                end
                            end
                        end)(i)
                    end

                    -- Process glossary-type segments (increment doneCount for reconstruction)
                    -- Glossary segments are inserted as seg.content in reconstruction's else branch
                    for si = 1, table.getn(segments) do
                        if segments[si].type == "glossary" then
                            onTranslation(totalTextSegs + 1, nil, nil)
                        end
                    end

                    for i = 1, totalUnresolvedSegs do
                        (function(idx)
                            BIS_API.Translate(unresolvedTexts[idx], function(translation, err)
                                onTranslation(totalTextSegs + idx, translation, err)
                            end)
                        end)(i)
                    end

                    return
                else
                    DebugLog("DLL not available")
                end

                frameOriginalAddMessage(self, text, r, g, b, id, holdTime)
            end

            DebugLog("Hooked", frameName)
        end
    end
end

local function CleanupPendingMessages()
    local now = GetTime()
    for msgId, pending in pairs(pendingMessages) do
        if now - pending.timestamp > 30 then
            DebugLog("Message timed out:", msgId)
            pending.originalAddMessage(pending.frame, pending.originalText, pending.r, pending.g, pending.b, pending.id, pending.holdTime)
            timedOutMessages[msgId] = true
            pendingMessages[msgId] = nil
        end
    end
end

-- ============================================================================
-- OUTGOING TRANSLATION (auto-detected source -> configurable target)
-- ============================================================================

-- Clean up queued outgoing messages after timeout
local function CleanupOutgoingQueue()
    local now = GetTime()
    for queueId, item in pairs(outgoingQueue) do
        if now - item.timestamp > 30 then
            DebugLog("Outgoing message timed out:", queueId)
            -- Send the UNTRANSLATED original with no tag, so other installs
            -- still pick it up and translate it for their own owner.
            originalSendChatMessage(item.originalMsg, item.chatType, item.language, item.channel)
            if originalAddMessage then
                originalAddMessage(DEFAULT_CHAT_FRAME, "|cFF00FF00[BIS] Sent (timeout): |r " .. item.originalMsg)
            end
            timedOutOutgoing[queueId] = true
        end
    end
end

-- Send outgoing translated messages with optional bilingual split features.
-- Two independent features:
-- 1. bilingualSplitEnabled: Append " // " + original text after translated message
-- 2. splitLongEnabled: allow one text longer than a single message to continue
--    in following messages instead of being cut off
-- 3. splitBilingualByChannel: on the channels listed in SPLIT_CHANNELS, send the
--    pair as two messages (original first, translation SPLIT_DELAY later) when it
--    does not fit in one.
-- Invariants: every message we send is <= 255 bytes including the {##} tag, and
-- no UTF-8 character is ever split. When a channel may not be split, the line is
-- shrunk to fit instead of being left for the client to truncate.
-- The {##} tag is always appended to outgoing messages for re-translation prevention.
local function SendBilingual(queued, original, translated)
    local chatType = queued.chatType

    original = original or ""
    translated = translated or ""

    -- Generate the sender's language-specific tag and compute its actual byte length.
    local wtTag = GetBitTag()
    local wtTagLen = string.len(wtTag)
    local tagRoom = MAX_CHAT_BYTES - wtTagLen
    if tagRoom < 8 then tagRoom = 8 end

    -- Determine message format based on feature settings
    local useBilingual = BISDB.bilingualSplitEnabled and true or false
    local useSplitLong = (BISDB.bilingualSplitEnabled or BISDB.splitLongEnabled) and true or false
    local splitOK = ((BISDB.bilingualSplitEnabled ~= false) or BISDB.splitLongEnabled) and SPLIT_CHANNELS[chatType] and true or false

    DebugLog("SendBilingual called, bilingual=" .. tostring(useBilingual)
        .. " splitLong=" .. tostring(useSplitLong)
        .. " splitChannel=" .. tostring(splitOK)
        .. " chatType=" .. tostring(chatType)
        .. " origBytes=" .. string.len(original)
        .. " transBytes=" .. string.len(translated))

    -- Send a list of ready-made pieces, one message each, SPLIT_DELAY apart.
    -- Returns the delay at which the next piece would be due.
    local function SendPieces(pieces, startDelay)
        local delay = startDelay or 0
        for i = 1, table.getn(pieces) do
            local piece = pieces[i]
            if piece and piece ~= "" then
                QueueSend(piece .. wtTag, chatType, queued.language, queued.channel, delay)
                DebugLog("  queued piece " .. i .. " (" .. string.len(piece) .. "B) at +" .. delay .. "s")
                delay = delay + SPLIT_DELAY
            end
        end
        return delay
    end

    -- One text -> one or more pieces, depending on whether it may continue.
    local function PrepareParts(text, allowMulti)
        if string.len(text) <= tagRoom then
            return { text }
        end
        if allowMulti then
            return SplitUtf8Chunks(text, tagRoom)
        end
        return { TruncateUtf8(text, tagRoom) or "" }
    end

    if useBilingual then
        local combined = original .. " // " .. translated .. wtTag
        if string.len(combined) <= MAX_CHAT_BYTES then
            DebugLog("Send combined bilingual message")
            QueueSend(combined, chatType, queued.language, queued.channel, 0)
            return
        end

        if splitOK then
            -- Original first, translation after: the receiver reads their own
            -- language second, which is what the two-line format is for.
            DebugLog("Bilingual pair exceeds " .. MAX_CHAT_BYTES .. "B, splitting by channel")
            local pieces = PrepareParts(original, useSplitLong)
            local nextDelay = SendPieces(pieces, 0)
            SendPieces(PrepareParts(translated, useSplitLong), nextDelay)
            return
        end

        -- Channel may not be split: shrink both halves so the line fits and
        -- keeps its trailing tag. Never hand an over-255B line to the client.
        DebugLog("Channel not splittable, shrinking bilingual line to fit")
        local budget = MAX_CHAT_BYTES - wtTagLen - 4 -- 4 = " // "
        if budget < 16 then budget = 16 end
        local line = ""
        while budget > 12 do
            local roomForFirst = math.floor(budget / 2)
            local roomForSecond = budget - roomForFirst
            local a = TruncateUtf8(original, roomForFirst) or ""
            local b = TruncateUtf8(translated, roomForSecond) or ""
            line = a .. " // " .. b .. wtTag
            if string.len(line) <= MAX_CHAT_BYTES then break end
            budget = budget - 4
        end
        QueueSend(line, chatType, queued.language, queued.channel, 0)
        return
    end

    -- When bilingualSplitEnabled is false, optionally display the original text locally
    -- in the chat frame so the sender can see what they typed. This is visible only
    -- to the local player, not sent to chat. Controlled by alwaysShowOriginal setting.
    if BISDB.alwaysShowOriginal then
        local info = ChatTypeInfo["SYSTEM"]
        DEFAULT_CHAT_FRAME:AddMessage("(" .. original .. ")", info.r, info.g, info.b, info.id)
        DebugLog("Displayed local original:", original)
    end

    -- Translation only: continue in a second message when the channel allows it,
    -- otherwise keep one shrunk message.
    local pieces = PrepareParts(translated, splitOK and useSplitLong)
    DebugLog("Send translated in " .. table.getn(pieces) .. " message(s)")
    SendPieces(pieces, 0)
end

-- Hooked SendChatMessage for outgoing translation
local function HookedSendChatMessage(msg, chatType, language, channel)
    -- Handle nil chatType (WoW 1.12 compatibility)
    if not chatType then
        DebugLog("chatType is nil, sending original")
        return originalSendChatMessage(msg, chatType, language, channel)
    end

    -- Skip addon channel messages (they carry addon data, not translatable chat)
    if chatType == "ADDON" then
        DebugLog("Addon channel message, skipping outgoing translation")
        return originalSendChatMessage(msg, chatType, language, channel)
    end

    -- Skip if outgoing disabled
    if not BISDB or not BISDB.outgoingEnabled then
        return originalSendChatMessage(msg, chatType, language, channel)
    end

    -- Skip if channel not enabled
    local channels = BISDB.channels
    if channels and not channels[chatType] then
        DebugLog("Channel not enabled for outgoing:", chatType)
        -- Still append {##} tag so other addon users can recognise it
        -- AFK channel always gets translated regardless of channel settings
        local msgToSend = msg
        if chatType ~= "AFK" then
            msgToSend = msg .. GetBitTag()
        end
        return originalSendChatMessage(msgToSend, chatType, language, channel)
    end

    -- Strip leading and trailing whitespace from the message
    msg = string.gsub(msg, "^%s+", "")
    msg = string.gsub(msg, "%s+$", "")

    -- Skip empty messages
    if not msg or msg == "" then
        return originalSendChatMessage(msg, chatType, language, channel)
    end

    -- Skip server commands (messages starting with ".")
    local trimmedMsg = string.gsub(msg, "^%s*", "")
    if string.sub(trimmedMsg, 1, 1) == "." then
        DebugLog("Server command detected, skipping outgoing translation")
        return originalSendChatMessage(msg, chatType, language, channel)
    end

    -- Skip if DLL not available
    if not BIS_API or not BIS_API.IsAvailable() then
        DebugLog("DLL not available for outgoing translation")
        return originalSendChatMessage(msg, chatType, language, channel)
    end

    -- Apply glossary before segmentation (only for Chinese↔English pairs)
    local msgToTranslate = msg
    local glossaryApplied = false
    local glossaryReplacement = ""
    local outgoingLang = BISDB.outgoingToLang
    if BISDB.glossaryEnabled then
        if outgoingLang == "en" and BISGlossaryZHtoEN then
            msgToTranslate = ApplyGlossary(msg, BISGlossaryZHtoEN)
            glossaryApplied = true
            glossaryReplacement = msgToTranslate
            DebugLog("Glossary applied (ZH→EN):", msgToTranslate)
        elseif outgoingLang == "zh" and BISGlossaryENtoZH then
            msgToTranslate = ApplyGlossary(msg, BISGlossaryENtoZH)
            glossaryApplied = true
            glossaryReplacement = msgToTranslate
            DebugLog("Glossary applied (EN→ZH):", msgToTranslate)
        end
    end

    -- Chinese item names typed as plain text (no link): replace with the English
    -- name from the shipped table so the receiver reads a real item name.
    if outgoingLang == "en" and BIS_ReplaceItemNames then
        local replaced = BIS_ReplaceItemNames(msgToTranslate)
        if replaced and replaced ~= msgToTranslate then
            msgToTranslate = replaced
            if not glossaryApplied then
                glossaryApplied = true
                glossaryReplacement = msgToTranslate
            else
                glossaryReplacement = msgToTranslate
            end
            DebugLog("Item names applied (ZH→EN):", msgToTranslate)
        end
    end

    -- Split message into segments (text and hyperlinks) — outgoing variant preserves links exactly as typed
    local segments = SplitIntoSegmentsOutgoing(msgToTranslate)
    DebugLog("Outgoing segments:", table.getn(segments))

    -- Track original segments (before glossary) for per-segment comparison
    local originalSegments = SplitIntoSegmentsOutgoing(msg)

    -- Split glossary-matched segments into sub-segments (text vs glossary terms)
    if glossaryApplied then
        local currentGlossary = outgoingLang == "en" and BISGlossaryZHtoEN or BISGlossaryENtoZH
        for idx = table.getn(segments), 1, -1 do
            local seg = segments[idx]
            if seg.type == "text" then
                local origSeg = originalSegments[idx] and originalSegments[idx].content or ""
                if origSeg ~= seg.content then
                    local subSegs = SplitGlossarySegment(seg.content, currentGlossary)
                    if table.getn(subSegs) > 1 then
                        -- Replace the original segment with sub-segments
                        table.remove(segments, idx)
                        for i = table.getn(subSegs), 1, -1 do
                            table.insert(segments, idx, subSegs[i])
                        end
                    end
                end
            end
        end
        -- Update segment count after splitting
        DebugLog("Outgoing segments after split:", table.getn(segments))
        for idx, seg in ipairs(segments) do
            DebugLog("  Seg", idx, seg.type, ":", seg.content)
        end
    end

    -- Build text to translate (text-only segments, no placeholders)
    -- Pass glossary table so segments that are pure glossary replacements are excluded
    local currentGlossary = outgoingLang == "en" and BISGlossaryZHtoEN or BISGlossaryENtoZH
    local textToTranslate, _, _, whitespaceOnly = BuildTranslatableText(segments, currentGlossary)
    DebugLog("Outgoing to translate:", table.concat(textToTranslate))

    -- Per-segment translation: translate each text segment individually
    local textTranslations = {}
    local doneCount = 0
    local totalSegs = table.getn(textToTranslate)

    -- No translatable text content (hyperlinks only or all glossary):
    -- if glossary was applied, send the glossary-replaced text directly
    -- (it is already in the target language — no API needed).
    if totalSegs == 0 then
        DebugLog("Outgoing has no translatable content, sending ", msgToTranslate)
        -- Nothing to send to the API: pass the glossary-replaced text through the
        -- normal bilingual path so the 255-byte rule and the channel split still apply.
        SendBilingual({
            chatType = chatType,
            language = language,
            channel = channel,
        }, msg, msgToTranslate)
        return
    end

    -- Send all segments to the API for translation.
    outgoingCounter = outgoingCounter + 1
    local queueId = tostring(outgoingCounter)

    outgoingQueue[queueId] = {
        originalMsg = msg,
        segments = segments,
        chatType = chatType,
        language = language,
        channel = channel,
        toLang = BISDB.outgoingToLang or "en",
        timestamp = GetTime()
    }

    DebugLog("Outgoing queued:", queueId, msg)

    local function onTranslation(idx, translation, err)
        if err then
            DebugLog("Outgoing translation error segment " .. idx .. ":", err)
        end
        if translation and string.len(translation) > 0 then
            textTranslations[idx] = translation
        end
        doneCount = doneCount + 1

        if doneCount >= totalSegs then
            local queued = outgoingQueue[queueId]
            if not queued then
                DebugLog("Outgoing callback but queue item gone:", queueId)
                return
            end
            outgoingQueue[queueId] = nil

            if timedOutOutgoing[queueId] then
                DebugLog("Outgoing callback received after timeout, skipping")
                return
            end

            -- Reconstruct message from API translations and hyperlinks.
            -- API translations for type="text" segments, preserve glossary segments in else branch.
            local result = {}
            local transIdx = 1
            for _, seg in ipairs(queued.segments) do
                if seg.type == "text" then
                    if whitespaceOnly and whitespaceOnly[seg.index] then
                        transIdx = transIdx + 1
                    else
                        local translated = textTranslations[transIdx] or seg.content
                        if translated ~= seg.content then
                            -- API translation; keep as-is (no spaces, join separator adds them)
                        else
                            -- Fallback: strip original spacing to avoid double-spaces
                            translated = string.gsub(seg.content, "^%s+", "")
                            translated = string.gsub(translated, "%s+$", "")
                        end
                        table.insert(result, translated)
                        transIdx = transIdx + 1
                    end
                elseif seg.unresolvedDisplayText then
                    if whitespaceOnly and whitespaceOnly[seg.index] then
                        -- skip
                    else
                        local translatedName = seg.unresolvedDisplayText
                        local linkBase = "|H" .. seg.unresolvedLinkType .. ":" .. seg.unresolvedLinkData .. "|h[" .. translatedName .. "]|h"
                        if seg.unresolvedColorCode then
                            linkBase = "|c" .. seg.unresolvedColorCode .. linkBase .. "|r"
                        end
                        table.insert(result, linkBase)
                    end
                else
                    table.insert(result, seg.content)
                end
            end

            local reconstructed = table.concat(result, " ")
            DebugLog("Outgoing reconstructed:", reconstructed)

            -- Save outgoing translation to cache (for /bis recent)
            BIS_CacheSave(queued.originalMsg, reconstructed)

            -- Send bilingual: original // translated
            SendBilingual(queued, queued.originalMsg, reconstructed)
        end
    end

    -- Send text segments to API for translation.
    -- Only non-glossary text segments are sent to API; glossary segments are preserved in reconstruction.
    for i = 1, totalSegs do
        (function(idx)
            local content = textToTranslate[idx]
            if content and content ~= "" then
                BIS_API.TranslateOutgoing(content, function(translation, err)
                    onTranslation(idx, translation, err)
                end)
            end
        end)(i)
    end
end

-- Track if hook is installed (for diagnostics)
local outgoingHookInstalled = false

-- Install the outgoing message hook
local function InstallOutgoingHook()
    if SendChatMessage ~= HookedSendChatMessage then
        DebugLog("Installing outgoing SendChatMessage hook")
        SendChatMessage = HookedSendChatMessage
        outgoingHookInstalled = true
    end
end

-- Remove the outgoing message hook
local function RemoveOutgoingHook()
    if SendChatMessage == HookedSendChatMessage then
        DebugLog("Removing outgoing SendChatMessage hook")
        SendChatMessage = originalSendChatMessage
        outgoingHookInstalled = false
    end
end

-- ============================================================================
-- GLOBAL FUNCTIONS FOR CONFIG UI
-- ============================================================================

-- Toggle outgoing translation (called from config UI)
function BIS_SetOutgoingEnabled(enabled)
    if enabled then
        BISDB.outgoingEnabled = true
        InstallOutgoingHook()
    else
        BISDB.outgoingEnabled = false
        RemoveOutgoingHook()
    end
end

-- Toggle incoming translation (called from config UI)
function BIS_SetIncomingEnabled(enabled)
    BISDB.enabled = enabled
end

-- Set channel enabled state (applies to both incoming and outgoing)
function BIS_SetChannelEnabled(channel, enabled)
    if not BISDB.channels then
        BISDB.channels = {}
    end
    BISDB.channels[channel] = enabled
end

-- Set channel enabled state (alias — applies to both directions)
function BIS_SetIncomingChannelEnabled(channel, enabled)
    BIS_SetChannelEnabled(channel, enabled)
end

-- ============================================================================
-- PROVIDER CONFIGURATION HELPERS
-- ============================================================================

function BIS_ApplyProviderConfig(force)
    if not BIS_API or not BIS_API.IsAvailable() then
        return false, "DLL not available"
    end
    return BIS_API.ConfigureFromSaved(force)
end

-- ============================================================================
-- SLASH COMMANDS
-- ============================================================================
SLASH_BISTRANSLATE1 = "/bis"

SlashCmdList["BISTRANSLATE"] = function(msg)
    if not BISDB then
        BISDB = {}
        InitializeSettings()
    end

    local cmd, arg = BIS_API.strsplit(" ", msg, 2)
    cmd = string.lower(cmd or "")

    if cmd == "on" or cmd == "enable" then
        BISDB.enabled = true
        DEFAULT_CHAT_FRAME:AddMessage("|cFF00FF00[BIS] Enabled|r" .. " {00}")

    elseif cmd == "off" or cmd == "disable" then
        BISDB.enabled = false
        DEFAULT_CHAT_FRAME:AddMessage("|cFFFF0000[BIS] Disabled|r" .. " {00}")

    elseif cmd == "status" then
        local bt = GetBitTag()
        local dllStatus = BIS_API.IsAvailable()
            and "|cFF00FF00Connected|r"
            or "|cFFFF0000Not loaded|r"

        local providerStatus = BIS_API.GetProviderStatus()
        local cacheStats = BIS_CacheStats()
        local pendingCount = BIS_API.GetPendingCount()
        local lastProviderError = BIS_API.GetLastError()

        local queuedCount = 0
        for _ in pairs(pendingMessages) do
            queuedCount = queuedCount + 1
        end

        local outgoingQueuedCount = 0
        for _ in pairs(outgoingQueue) do
            outgoingQueuedCount = outgoingQueuedCount + 1
        end

        local translationOn = BISDB.enabled and true or false

        local configuredStatus = providerStatus.configured
            and "|cFF00FF00yes|r"
            or "|cFFFF0000no|r"
        local readyStatus = providerStatus.ready
            and "|cFF00FF00ready|r"
            or "|cFFFF0000not ready|r"

        local targetLangIn = BISDB.incomingToLang or "zh"
        local targetLangOut = BISDB.outgoingToLang or "en"

        DEFAULT_CHAT_FRAME:AddMessage("  DLL: " .. dllStatus .. bt)
        DEFAULT_CHAT_FRAME:AddMessage("  Provider: " .. BIS_API.GetProviderLabel() .. " (" .. readyStatus .. ")" .. bt)
        DEFAULT_CHAT_FRAME:AddMessage("  Configured: " .. configuredStatus .. bt)
        if providerStatus.endpoint and providerStatus.endpoint ~= "" then
            DEFAULT_CHAT_FRAME:AddMessage("  Endpoint: " .. providerStatus.endpoint .. bt)
        end
        if lastProviderError and lastProviderError ~= "" then
            DEFAULT_CHAT_FRAME:AddMessage("  Last error: |cFFFF0000" .. lastProviderError .. "|r" .. bt)
        else
            DEFAULT_CHAT_FRAME:AddMessage("  Last error: none" .. bt)
        end
        DEFAULT_CHAT_FRAME:AddMessage("  Translation: " .. (translationOn and "|cFF00FF00ON|r" or "|cFFFF0000OFF|r") .. bt)
        DEFAULT_CHAT_FRAME:AddMessage("  Incoming (auto -> " .. targetLangIn .. "): " .. (translationOn and "|cFF00FF00ON|r" or "|cFFFF0000OFF|r") .. bt)
        DEFAULT_CHAT_FRAME:AddMessage("  Outgoing (auto -> " .. targetLangOut .. "): " .. (translationOn and "|cFF00FF00ON|r" or "|cFFFF0000OFF|r") .. bt)
        DEFAULT_CHAT_FRAME:AddMessage("  Cached translations: " .. cacheStats.entries .. bt)
        DEFAULT_CHAT_FRAME:AddMessage("  Dictionary entries: " .. (cacheStats.dictEntries or 0) .. bt)
        DEFAULT_CHAT_FRAME:AddMessage("  Shared dictionary entries: " .. (cacheStats.sharedEntries or 0) .. bt)
        DEFAULT_CHAT_FRAME:AddMessage("  Cache hit rate: " .. string.format("%.1f%%", cacheStats.hitRate) .. bt)
        DEFAULT_CHAT_FRAME:AddMessage("  Pending API requests: " .. pendingCount .. bt)
        DEFAULT_CHAT_FRAME:AddMessage("  Queued incoming: " .. queuedCount .. bt)
        DEFAULT_CHAT_FRAME:AddMessage("  Queued outgoing: " .. outgoingQueuedCount .. bt)
        local queuedSendCount = 0
        for _ in pairs(sendQueue) do queuedSendCount = queuedSendCount + 1 end
        DEFAULT_CHAT_FRAME:AddMessage("  Pending sends: " .. queuedSendCount .. bt)

    elseif cmd == "debug" then
        DEBUG_MODE = not DEBUG_MODE
        BISDB.debugMode = DEBUG_MODE

        local dbgMsg = "[BIS] Debug mode: " .. (DEBUG_MODE and "|cFF00FF00ON|r" or "|cFFFF0000OFF|r")
        if DEBUG_MODE then
            if BIS_API then
                local avail = BIS_API.IsAvailable()
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] bis debug: IsAvailable=" .. tostring(avail))
                if avail then
                    local ok, err = pcall(function()
                        BIS_DLL("BIS", "log", "[BIS] Debug mode enabled")
                    end)
                    if ok then
                        DEFAULT_CHAT_FRAME:AddMessage("[BIS] Log: BIStranslate_lua_debug.log" .. GetBitTag())
                    else
                        DEFAULT_CHAT_FRAME:AddMessage("[BIS] Log call failed: " .. tostring(err))
                    end
                else
                    DEFAULT_CHAT_FRAME:AddMessage("[BIS] DLL not available - skipping log init")
                end
            else
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] BIS_API not initialized")
            end
        end

        -- Dump current settings to debug log when enabling
        if DEBUG_MODE and BIS_API and BIS_API.IsAvailable() then
            local ok, err = pcall(function()
                local s = {}
                table.insert(s, "[BIS] Settings dump on debug enable:")
                table.insert(s, "  enabled=" .. tostring(BISDB and BISDB.enabled))
                table.insert(s, "  outgoingEnabled=" .. tostring(BISDB and BISDB.outgoingEnabled))
                table.insert(s, "  outgoingToLang=" .. tostring(BISDB and BISDB.outgoingToLang or "nil"))
                table.insert(s, "  incomingToLang=" .. tostring(BISDB and BISDB.incomingToLang or "nil"))
                table.insert(s, "  glossaryEnabled=" .. tostring(BISDB and BISDB.glossaryEnabled))
                table.insert(s, "  DLL available=" .. tostring(BIS_API.IsAvailable()))
                if BISDB and BISDB.channels then
                    for ch, v in pairs(BISDB.channels) do
                        table.insert(s, "  channel." .. ch .. "=" .. tostring(v))
                    end
                end
                if BISDB and BISDB.filters then
                    for k, v in pairs(BISDB.filters) do
                        table.insert(s, "  filter." .. k .. "=" .. tostring(v))
                    end
                end
                for _, line in ipairs(s) do
                    BIS_DLL("BIS", "log", line)
                end
            end)
            if not ok then
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] Settings dump failed: " .. tostring(err))
            end
        end

        if not DEBUG_MODE then
            if BIS_API and BIS_API.IsAvailable() then
                local ok, err = pcall(function()
                    BIS_DLL("BIS", "log", "[BIS] Debug mode disabled")
                end)
                if not ok then
                    DEFAULT_CHAT_FRAME:AddMessage("[BIS] Log call failed on disable: " .. tostring(err))
                end
            end
        end

        DEFAULT_CHAT_FRAME:AddMessage("[BIS] Debug mode: " .. (DEBUG_MODE and "|cFF00FF00ON|r" or "|cFFFF0000OFF|r") .. GetBitTag())

    elseif cmd == "log" then
        local bt = GetBitTag()
        DEFAULT_CHAT_FRAME:AddMessage("[BIS] Recent log entries:" .. bt)
        local logs = BISDebugLog or {}
        local start = math.max(1, table.getn(logs) - 19)
        for i = start, table.getn(logs) do
            DEFAULT_CHAT_FRAME:AddMessage("  " .. logs[i] .. bt)
        end

    elseif cmd == "clearlog" then
        BISDebugLog = {}
        if BIS_API and BIS_API.IsAvailable() then
            local success, result = pcall(function()
                BIS_DLL("BIS", "clear_lua_log")
            end)
            if not success then
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] Error clearing DLL debug log: " .. tostring(result))
            end
        end
        DEFAULT_CHAT_FRAME:AddMessage("[BIS] Debug log cleared" .. " {00}")

    elseif cmd == "clearcache" then
        if BIS_CacheClear then
            BIS_CacheClear()
        end
        DEFAULT_CHAT_FRAME:AddMessage("[BIS] Translation cache cleared" .. " {00}")

    elseif cmd == "detected" or cmd == "addonlist" then
        -- List or clear detected BIStranslate users
        local subCmd = arg and string.lower(arg) or ""
        if subCmd == "clear" then
            if BIS_AddonDetect_Clear then
                BIS_AddonDetect_Clear()
            end
            DEFAULT_CHAT_FRAME:AddMessage("[BIS] Detected addon list cleared." .. GetBitTag())
        elseif subCmd == "test" then
            -- Simulate a detection entry for testing purposes (solo verification)
            local playerName = UnitName("player")
            if BIS_AddonDetect_AddTestEntry then
                BIS_AddonDetect_AddTestEntry(playerName, "1.12.1-Build1", "1.12.1-Build1", "en", "en")
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] Test entry added: " .. playerName .. " v1.12.1-Build1" .. GetBitTag())
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] Run `/bis detected` to see it, or `/bis addonlist clear` to remove it." .. GetBitTag())
            else
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] Addon detection module not loaded." .. GetBitTag())
            end
        elseif subCmd == "status" then
            -- Show broadcast diagnostic info
            local list = BIS_AddonDetect_GetList and BIS_AddonDetect_GetList() or {}
            local count = table.getn(list)
            local enabled = BISDB and BISDB.enabled
            local dllOk = BIS_API and BIS_API.IsAvailable()
            DEFAULT_CHAT_FRAME:AddMessage("  Broadcast: " .. (enabled and "|cFF00FF00Active|r" or "|cFFFF0000Inactive (addon disabled)|r") .. GetBitTag())
            DEFAULT_CHAT_FRAME:AddMessage("  DLL: " .. (dllOk and "|cFF00FF00Connected|r" or "|cFFFF0000Not loaded|r") .. GetBitTag())
            DEFAULT_CHAT_FRAME:AddMessage("  Detected entries: " .. count .. GetBitTag())
        elseif subCmd == "broadcast" then
            -- Force an immediate broadcast for testing
            if BIS_AddonDetect_ForceBroadcast then
                local playerName = UnitName("player")
                local langCode = BISDB and BISDB.incomingToLang or "en"
                BIS_AddonDetect_ForceBroadcast()
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] Broadcast sent: BIS:" .. ADDON_VERSION .. ":" .. playerName .. ":" .. langCode .. GetBitTag())
                DEFAULT_CHAT_FRAME:AddMessage("  Wait ~1s then run `/bis detected` to verify." .. GetBitTag())
                -- Refresh the UI list if config is open
                if configFrame and configFrame.RefreshDetectedList then
                    configFrame.RefreshDetectedList()
                end
            else
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] Addon detection module not loaded." .. GetBitTag())
            end
        else
            local list = BIS_AddonDetect_GetList and BIS_AddonDetect_GetList() or {}
            if table.getn(list) == 0 then
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] No other BIStranslate users detected." .. GetBitTag())
            else
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] Detected BIStranslate users (" .. table.getn(list) .. "):" .. GetBitTag())
                for i, entry in ipairs(list) do
                    local timeSec = math.floor(entry.timeAgo + 0.5)
                    local timeStr
                    if timeSec < 60 then
                        timeStr = timeSec .. "s"
                    elseif timeSec < 3600 then
                        timeStr = math.floor(timeSec / 60) .. "m"
                    else
                        timeStr = math.floor(timeSec / 3600) .. "h"
                    end
                    DEFAULT_CHAT_FRAME:AddMessage("  " .. i .. ". " .. entry.name .. " v" .. entry.version .. " [" .. entry.langDisplay .. "] " .. timeStr .. GetBitTag())
                end
            end
        end

    elseif cmd == "testlink" then
        local bt = GetBitTag()
        -- Test hyperlink parsing and localization
        local testMsg = "|cffffffff|Hplayer:TestName|h[TestName]|h|r says hello"
        DEFAULT_CHAT_FRAME:AddMessage("[BIS] Testing hyperlink parse:" .. bt)
        DEFAULT_CHAT_FRAME:AddMessage("  Input: " .. testMsg .. bt)
        local segs = SplitIntoSegmentsIncoming(testMsg)
        for idx, seg in ipairs(segs) do
            DEFAULT_CHAT_FRAME:AddMessage("  Seg " .. idx .. " [" .. seg.type .. "]: " .. seg.content .. bt)
        end

    elseif cmd == "testitem" then
        local bt = GetBitTag()
        -- Test item localization with a known item
        DEFAULT_CHAT_FRAME:AddMessage("[BIS] Testing item localization..." .. bt)
        local itemId = 2589  -- Default: Linen Cloth (common item)
        if arg and arg ~= "" then
            itemId = tonumber(arg) or 19716
        end
        DEFAULT_CHAT_FRAME:AddMessage("  Item ID: " .. tostring(itemId) .. bt)
        local itemName = GetItemInfo(itemId)
        if itemName then
            DEFAULT_CHAT_FRAME:AddMessage("  GetItemInfo returned: " .. itemName .. bt)
            -- Create a fake Chinese link to test localization
            local testLink = "|cffa335ee|Hitem:" .. itemId .. BISTL(":0:0:0|h[Test Item]|h|r")
            DEFAULT_CHAT_FRAME:AddMessage("  Test link: " .. testLink .. bt)
            local localized = LocalizeHyperlink(testLink)
            DEFAULT_CHAT_FRAME:AddMessage("  Localized: " .. localized .. bt)
        else
            DEFAULT_CHAT_FRAME:AddMessage("  GetItemInfo returned nil - item not in client cache" .. bt)
            DEFAULT_CHAT_FRAME:AddMessage("  Try: /bis testitem with an item ID you've seen (hover over an item link first)" .. bt)
        end


    elseif cmd == "recent" then
        local bt = GetBitTag()
        local list = BIS_RecentList()
        if table.getn(list) == 0 then
            DEFAULT_CHAT_FRAME:AddMessage("[BIS] No translated lines yet" .. bt)
        else
            for i = 1, table.getn(list) do
                DEFAULT_CHAT_FRAME:AddMessage("  " .. i .. ". " .. string.sub(list[i][1], 1, 60) .. bt)
                DEFAULT_CHAT_FRAME:AddMessage("     -> " .. string.sub(list[i][2], 1, 60) .. bt)
            end
            DEFAULT_CHAT_FRAME:AddMessage("[BIS] Use /bis fix <n> <text> to correct a line" .. bt)
        end

    elseif cmd == "fix" then
        local bt = GetBitTag()
        local numStr, fixedText = BIS_API.strsplit(" ", arg or "", 2)
        local n = tonumber(numStr or "")
        if not n or not fixedText or fixedText == "" then
            DEFAULT_CHAT_FRAME:AddMessage("[BIS] Usage: /bis fix <n> <correct text>" .. bt)
        elseif BIS_FixRecent(n, fixedText) then
            DEFAULT_CHAT_FRAME:AddMessage("[BIS] Line " .. n .. " saved to dictionary" .. bt)
        else
            DEFAULT_CHAT_FRAME:AddMessage("[BIS] No such recent line: " .. tostring(n) .. bt)
        end

    elseif cmd == "dict" then
        local bt = GetBitTag()
        local sub, rest = BIS_API.strsplit(" ", arg or "", 2)
        sub = sub or ""

        if sub == "" or sub == "count" then
            DEFAULT_CHAT_FRAME:AddMessage("[BIS] Dictionary: " .. BIS_DictCount()
                .. ", shared: " .. BIS_SharedCount() .. bt)
            DEFAULT_CHAT_FRAME:AddMessage("  /bis dict <source> = <translation>" .. bt)
            DEFAULT_CHAT_FRAME:AddMessage("  /bis dict del <source>" .. bt)
        elseif string.lower(sub) == "del" then
            if rest and BIS_DictDel(rest) then
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] Removed from dictionary" .. bt)
            else
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] Not in dictionary: " .. tostring(rest) .. bt)
            end
        elseif string.lower(sub) == "clear" then
            BISDICT = {}
            DEFAULT_CHAT_FRAME:AddMessage("[BIS] Dictionary cleared" .. bt)
        else
            -- "/bis dict <source> = <translation>"
            local entry = arg or ""
            local sepPos = string.find(entry, " = ", 1, true)
            if sepPos then
                local source = string.sub(entry, 1, sepPos - 1)
                local target = string.sub(entry, sepPos + 3)
                if BIS_DictSet(source, target) then
                    DEFAULT_CHAT_FRAME:AddMessage("[BIS] Dictionary entry saved" .. bt)
                else
                    DEFAULT_CHAT_FRAME:AddMessage("[BIS] Empty source or translation" .. bt)
                end
            else
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] Usage: /bis dict <source> = <translation>" .. bt)
            end
        end

    elseif cmd == "provider" then
        local bt = GetBitTag()
        local wanted = string.lower(BIS_API.trim(arg or ""))
        if wanted == "openai" or wanted == "volc" then
            BIS_API.SetProvider(wanted)
            local ok, err = BIS_ApplyProviderConfig(true)
            if ok then
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] Provider: " .. BIS_API.GetProviderLabel() .. bt)
            else
                DEFAULT_CHAT_FRAME:AddMessage("[BIS] Provider saved, not configured: " .. (err or "unknown") .. bt)
            end
        else
            DEFAULT_CHAT_FRAME:AddMessage("[BIS] Provider: " .. BIS_API.GetProviderLabel() .. bt)
            DEFAULT_CHAT_FRAME:AddMessage("  /bis provider openai|volc" .. bt)
        end

    elseif cmd == "volcak" or cmd == "volcsk" or cmd == "volcregion" or cmd == "volccodepage" then
        local bt = GetBitTag()
        local value = BIS_API.trim(arg or "")
        if value == "" then
            DEFAULT_CHAT_FRAME:AddMessage("[BIS] " .. cmd .. " = " ..
                tostring(BISDB[cmd == "volcak" and "volcAccessKey"
                    or cmd == "volcsk" and "volcSecretKey"
                    or cmd == "volcregion" and "volcRegion"
                    or "volcCodePage"]) .. bt)
        else
            if cmd == "volcak" then BISDB.volcAccessKey = value
            elseif cmd == "volcsk" then BISDB.volcSecretKey = value
            elseif cmd == "volcregion" then BISDB.volcRegion = value
            else BISDB.volcCodePage = value end
            DEFAULT_CHAT_FRAME:AddMessage("[BIS] Saved." .. bt)
            if BIS_API.GetProvider() == "volc" then
                local ok, err = BIS_ApplyProviderConfig(true)
                DEFAULT_CHAT_FRAME:AddMessage(ok and "[BIS] Volcengine MT configured" or
                    ("[BIS] Volcengine MT not configured: " .. (err or "unknown")) .. bt)
            end
        end

    elseif cmd == "test" or cmd == "testout" then
        local bt = GetBitTag()
        local outgoing = (cmd == "testout")
        local sample = arg
        if not sample or sample == "" then
            sample = outgoing and BISTL("Test message, please ignore.") or "Hello, how are you?"
        end
        DEFAULT_CHAT_FRAME:AddMessage("[BIS] Test " .. (outgoing and "outgoing" or "incoming")
            .. ": " .. sample .. bt)
        local translate = outgoing and BIS_API.TranslateOutgoing or BIS_API.Translate
        local ok, err = translate(sample, function(result, err)
            local b = GetBitTag()
            if result then
                DEFAULT_CHAT_FRAME:AddMessage("  |cFF00FF00OK|r -> " .. result .. b)
            else
                DEFAULT_CHAT_FRAME:AddMessage("  |cFFFF0000FAILED|r " .. tostring(err) .. b)
            end
        end)
        if not ok then
            DEFAULT_CHAT_FRAME:AddMessage("  |cFFFF0000Not queued|r " .. tostring(err) .. bt)
        end

    elseif cmd == "names" then
        local bt = GetBitTag()
        local staticEN, staticZH = 0, 0
        if BIS_ItemEN then for _ in pairs(BIS_ItemEN) do staticEN = staticEN + 1 end end
        if BIS_ItemZH then for _ in pairs(BIS_ItemZH) do staticZH = staticZH + 1 end end
        local stored = 0
        if BISItemNames then for k in pairs(BISItemNames) do if type(k) == "number" then stored = stored + 1 end end end
        DEFAULT_CHAT_FRAME:AddMessage("[BIS] Item names: stored " .. stored
            .. ", EN table " .. staticEN .. ", ZH->EN table " .. staticZH .. bt)

    -- =====================================================================
    -- CONFIGURATION UI COMMANDS
    -- =====================================================================
    elseif cmd == "show" or cmd == "config" or cmd == "options" then
        BIS_ShowConfig()

    else
        local bt = GetBitTag()
        local help = BIS_GetHelpText()
        local cmdList = {
            { "on|enable", 1 },
            { "off|disable", 2 },
            { "status", 3 },
            { "debug", 4 },
            { "log", 5 },
            { "clearlog", 6 },
            { "clearcache", 7 },
            { "recent", 8 },
            { "show|config|options", 9 },
            { "provider openai|volc", 10 },
            { "volcak|volcsk|volcregion|volccodepage <v>", 11 },
            { "dict [<src> = <dst>|del|clear]", 12 },
            { "fix <n> <text>", 13 },
            { "test|testout [text]", 14 },
            { "names", 15 },
            { "split on|off", 16 },
        }
        for i = 1, table.getn(cmdList) do
            local text = help[cmdList[i][2]] or cmdList[i][1]
            DEFAULT_CHAT_FRAME:AddMessage("  /bis " .. cmdList[i][1] .. bt .. "  " .. text)
        end
    end
end

-- ============================================================================
-- ADDON INITIALIZATION
-- ============================================================================
local function InitializeSettings()
    if not BISDB then BISDB = {} end
    if not BISDebugLog then BISDebugLog = {} end

    for key, value in pairs(defaults) do
        if BISDB[key] == nil then
            BISDB[key] = value
        end
    end

    DEBUG_MODE = BISDB.debugMode or false
end

-- ============================================================================
-- HELPER: Install ChatFrame_OnEvent hook (used by both OnAddonLoaded and OnPlayerLogin)
-- ============================================================================
local function InstallChatFrameOnEventHook()
    local originalChatFrameOnEvent = ChatFrame_OnEvent
    ChatFrame_OnEvent = function(event)
        currentIncomingChannel = EVENT_TO_CHANNEL[event]
        currentIsSystemMessage = SYSTEM_EVENTS[event] or false
        currentIsCombatMessage = IsCombatEvent(event)
        currentIsEmoteNPC = MONSTER_NPC_EVENTS[event] or false
        currentIsMonsterNPC = MONSTER_NPC_EVENTS[event] or false
        currentIsPlayerEmote = PLAYER_EMOTE_EVENTS[event] or false
        currentIsBGSystem = BG_SYSTEM_EVENTS[event] or false
        currentIsAddonMessage = (event == "CHAT_MSG_ADDON")
        currentIsChatMessage = IsUserChatEvent(event)
        currentEventName = event
        -- Store sender name from event args (arg2 = sender for CHAT_MSG_*)
        currentSender = arg2
        -- Store language code from event args (arg3 = language for CHAT_MSG_*)
        currentLangCode = arg3
        originalChatFrameOnEvent(event)
        currentIncomingChannel = nil
        currentIsSystemMessage = false
        currentIsCombatMessage = false
        currentIsEmoteNPC = false
        currentIsMonsterNPC = false
        currentIsPlayerEmote = false
        currentIsBGSystem = false
        currentIsAddonMessage = false
        currentIsChatMessage = false
        currentIsDamageMeters = false
        currentEventName = nil
        currentSender = nil
        currentLangCode = nil
    end
end

-- ============================================================================
-- HELPER: Start translation engine (hooks chat frames + addon detection)
-- ============================================================================
local function StartTranslationEngine()
    HookChatFrames()
    if BIS_AddonDetect_Start then
        BIS_AddonDetect_Start()
    end
    InstallChatFrameOnEventHook()
end

local function OnAddonLoaded()
    if addonLoaded then return end
    addonLoaded = true

    InitializeSettings()

    local dllOk = BIS_API.CheckDLL()

    if dllOk then
        BIS_API.ConfigureFromSaved(false)
    end

    -- Control when translation engine starts:
    -- delayTranslationStart == true (checked) → start immediately on addon load
    -- delayTranslationStart == false (default, unchecked) → defer to PLAYER_LOGIN
    -- delayTranslationStart == false (unchecked) → wait 5 seconds after addon loaded
    if BISDB and BISDB.delayTranslationStart == true then
        StartTranslationEngine()
        DEFAULT_CHAT_FRAME:AddMessage("|cFF00CCFF[BIS] Translation Engine Ready.|r")
    else
        local readyFrame = CreateFrame("Frame")
        local elapsed = 0
        readyFrame:SetScript("OnUpdate", function()
            elapsed = elapsed + arg1
            if elapsed >= 5 then
                elapsed = 0
                readyFrame:Hide()
                StartTranslationEngine()
                DEFAULT_CHAT_FRAME:AddMessage("|cFF00CCFF[BIS] Translation Engine Ready.|r")
            end
        end)
    end

    local dllStatus = dllOk and "|cFF00FF00DLL OK|r" or "|cFFFFFF00DLL not loaded|r"

    DEFAULT_CHAT_FRAME:AddMessage("|cFF00CCFFBIStranslate|r v1.12.1-Build1 by Bash, Indua, and Sylvanasth - " .. dllStatus .. " | /bis show")
end

local function OnPlayerLogin()
    -- Mirror OnAddonLoaded: respect the checkbox setting for timing
    if BISDB and BISDB.delayTranslationStart == true then
        StartTranslationEngine()
        DEFAULT_CHAT_FRAME:AddMessage("|cFF00CCFF[BIS] Translation Engine Ready.|r")
    else
        local readyFrame = CreateFrame("Frame")
        local elapsed = 0
        readyFrame:SetScript("OnUpdate", function()
            elapsed = elapsed + arg1
            if elapsed >= 5 then
                elapsed = 0
                readyFrame:Hide()
                StartTranslationEngine()
                DEFAULT_CHAT_FRAME:AddMessage("|cFF00CCFF[BIS] Translation Engine Ready.|r")
            end
        end)
    end

    if not BIS_API.IsAvailable() then
        BIS_API.CheckDLL()
        if BIS_API.IsAvailable() then
            BIS_API.ConfigureFromSaved(false)
        end
    end

    -- Install outgoing hook if enabled
    if BISDB and BISDB.outgoingEnabled then
        InstallOutgoingHook()
    end
end

-- ============================================================================
-- EVENT FRAME
-- ============================================================================
local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")

eventFrame:SetScript("OnEvent", function()
    if event == "ADDON_LOADED" and arg1 == "BIS" then
        OnAddonLoaded()
    elseif event == "PLAYER_LOGIN" then
        OnPlayerLogin()
    end
end)

local cleanupFrame = CreateFrame("Frame")
local cleanupElapsed = 0
cleanupFrame:SetScript("OnUpdate", function()
    cleanupElapsed = cleanupElapsed + arg1
    if cleanupElapsed >= 5 then
        cleanupElapsed = 0
        CleanupPendingMessages()
        CleanupOutgoingQueue()
    end
end)

-- ============================================================================
-- THROTTLED SEND QUEUE
-- ============================================================================
-- Sends whatever is due; a split message's second half arrives SPLIT_DELAY
-- later so the client/server does not drop it as a burst.
local sendFrame = CreateFrame("Frame")
local sendElapsed = 0
sendFrame:SetScript("OnUpdate", function()
    sendElapsed = sendElapsed + arg1
    if sendElapsed < 0.05 then return end
    sendElapsed = 0

    local now = GetTime()
    local ready = {}
    for id, item in pairs(sendQueue) do
        if item.at <= now then
            table.insert(ready, item)
            sendQueue[id] = nil
        end
    end

    if table.getn(ready) == 0 then return end
    if table.getn(ready) > 1 then
        table.sort(ready, function(a, b) return a.order < b.order end)
    end
    for _, item in ipairs(ready) do
        originalSendChatMessage(item.msg, item.chatType, item.language, item.target)
    end
end)

-- ============================================================================
-- PUBLIC API EXPORTS — addon detection
-- ============================================================================
-- With BIS_AddonDetect.lua loading before BIS.lua, these globals are already
-- defined. The fallback stubs are unnecessary and would shadow them.
