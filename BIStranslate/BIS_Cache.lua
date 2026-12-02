-- BIS_Cache.lua
-- Translation cache (SavedVariables) with usage ranking.
--
-- BISCACHE[text] = { translation, hits, lastDay }   (legacy: plain string)
--
-- Pruning runs once per login (never mid-session, so no hitching):
--   * entries seen only once and unused for STALE_DAYS are deleted
--   * if the cache is still above MAX_ENTRIES it is cut down to PRUNE_TO, lowest
--     "chance of coming back" first (hits, decayed by age)
--   * entries seen at least KEEP_HITS times are protected (they act as the learned dictionary)

BISCACHE = BISCACHE or {}

local MAX_ENTRIES = 8000
local PRUNE_TO    = 6000
local KEEP_HITS   = 5
local KEEP_DAYS   = 90
local STALE_DAYS  = 45

local cacheHits = 0
local cacheMisses = 0
local lastPruned = 0
local lastHitKey = nil
local lastHitTime = 0

local function Today()
    if time then return math.floor(time() / 86400) end
    return 0   -- no clock available: age-based pruning is skipped, size-based pruning still works
end

-- Last translated lines (newest first), for diagnostic listing via /bis recent.
local recent = {}
local RECENT_MAX = 8

-- Debug trace (/bis debug). The sink is wired up by BIS.lua; no-op until then.
local function Trace(a, b, c, d)
    if BIS_Trace then BIS_Trace(a, b, c, d) end
end

local function Remember(key, translation, tier)
    -- Player/guild name keys start with byte 1; they are not chat lines.
    if string.byte(key, 1) == 1 then return end
    for i = 1, table.getn(recent) do
        if recent[i][1] == key then
            recent[i][2] = translation   -- same line seen by another chat frame
            return
        end
    end
    table.insert(recent, 1, { key, translation })
    if table.getn(recent) > RECENT_MAX then table.remove(recent) end
    Trace("Lookup hit:", tier or "save", string.sub(key, 1, 40))
end

-- Check if a translation exists in the cache
function BIS_CacheGet(text)
    local e = BISCACHE[text]
    if e then
        cacheHits = cacheHits + 1
        if type(e) == "table" then
            -- The same chat line fires once per chat frame; count it once.
            local now = GetTime()
            if lastHitKey ~= text or (now - lastHitTime) > 2 then
                e[2] = (e[2] or 1) + 1
                e[3] = Today()
            end
            lastHitKey = text
            lastHitTime = now
            Remember(text, e[1], "cache")
            return e[1], true
        end
        Remember(text, e, "cache(legacy)")
        return e, true   -- legacy plain string; upgraded at next login prune
    end

    cacheMisses = cacheMisses + 1
    return nil, false
end

-- Save a translation to cache (keeps the usage counters of an existing entry).
-- quiet = true: do not list it in the recent-lines buffer (used for reverse pairs).
function BIS_CacheSave(text, translation, quiet)
    if text and translation and text ~= "" and translation ~= "" then
        if not quiet then Remember(text, translation) end
        local e = BISCACHE[text]
        if type(e) == "table" then
            e[1] = translation
        else
            BISCACHE[text] = { translation, 1, Today() }
        end
        return true
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Pruning (login only)
-- ---------------------------------------------------------------------------
function BIS_CachePrune()
    local cache = BISCACHE
    if type(cache) ~= "table" then return 0 end
    local today = Today()
    local removed = 0
    local total = 0

    -- Pass 1: upgrade legacy strings, drop stale single-use entries.
    local stale = {}
    for k, v in pairs(cache) do
        if type(v) == "string" then
            cache[k] = { v, 1, today }   -- existing key: safe during traversal
            total = total + 1
        elseif type(v) == "table" and v[1] then
            local hits = v[2] or 1
            local age = today - (v[3] or today)
            if hits <= 1 and age > STALE_DAYS then
                table.insert(stale, k)
            else
                total = total + 1
            end
        else
            table.insert(stale, k)   -- malformed
        end
    end
    for i = 1, table.getn(stale) do
        cache[stale[i]] = nil
        removed = removed + 1
    end

    -- Pass 2: still too big -> remove the least likely to come back.
    if total > MAX_ENTRIES then
        local list = {}
        for k, v in pairs(cache) do
            local hits = v[2] or 1
            local age = today - (v[3] or today)
            if not (hits >= KEEP_HITS and age <= KEEP_DAYS) then
                table.insert(list, { k, hits / (1 + age / 7) })
            end
        end
        table.sort(list, function(a, b) return a[2] < b[2] end)
        local need = total - PRUNE_TO
        for i = 1, table.getn(list) do
            if need <= 0 then break end
            cache[list[i][1]] = nil
            removed = removed + 1
            need = need - 1
        end
    end

    lastPruned = removed
    Trace("Cache prune: removed", removed, "kept", total - removed)
    return removed
end

-- Prune once at login, after SavedVariables are loaded.
local pruneFrame = CreateFrame("Frame")
pruneFrame:RegisterEvent("PLAYER_LOGIN")
pruneFrame:SetScript("OnEvent", function()
    if type(BISCACHE) ~= "table" then BISCACHE = {} end
    BIS_CachePrune()
    this:UnregisterEvent("PLAYER_LOGIN")
end)

-- Get cache statistics
function BIS_CacheStats()
    local count = 0
    for _ in pairs(BISCACHE) do
        count = count + 1
    end
    return {
        entries = count,
        hits = cacheHits,
        misses = cacheMisses,
        hitRate = (cacheHits + cacheMisses > 0) and
                  (cacheHits / (cacheHits + cacheMisses) * 100) or 0,
        pruned = lastPruned
    }
end

-- Clear the cache
function BIS_CacheClear()
    BISCACHE = {}
    cacheHits = 0
    cacheMisses = 0
end

-- Reset session statistics only
function BIS_CacheResetStats()
    cacheHits = 0
    cacheMisses = 0
end

-- Return the recent translated lines buffer (for /bis recent)
function BIS_RecentList()
    return recent
end
