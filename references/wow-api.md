# WoW 1.12.1 API Reference — Extracted Events

Extracted from: more-api-info.md
Target: WoW 1.12 (Turtle/Vanilla), Lua 5.0, Interface 11200

---

## Event System Basics

Events are the core message-passing system in WoW's UI. Frames register for events via `RegisterEvent()` and handle them via `SetScript("OnEvent", ...)`.

### Argument Convention (Vanilla-specific)
- Vanilla Lua 5.0 does **not** support varargs `(...)` in event handlers.
- All event callbacks receive arguments from the enclosing closure:
  - `self` — the frame the event was registered on
  - `event` — the event name string
  - `arg1` through `arg9` — event-specific arguments (max 9)
- **Never** pass explicit arguments to the anonymous function; they are available via closure.

---

## Events Reference

### Unit & Combat Events

| Event | arg1 | Notes |
|-------|------|-------|
| `UNIT_HEALTH` | unitId ("target", "player", "mouseover") | Fires when any unit's health changes |
| `UNIT_INVENTORY_CHANGED` | unitId | Fired on equip/unequip |
| `UNIT_ENERGY` | unitId | Energy/glow/rage changes |
| `UNIT_FLAGS` | unitId | Entering combat (unclear full scope) |
| `UNIT_PORTRAIT_UPDATE` | unitId | Portrait changes |
| `UNIT_MODEL_CHANGED` | unitId | 3D model changes |
| `UNIT_NAME_UPDATE` | unitId ("player") | Unit name changes |
| `UNIT_AURA` | unitId | Buff/debuff/item bonus gained or faded |
| `UNIT_COMBAT` | arg1=unitId, arg2=event (HEAL/DAMAGE/DODGE/BLOCK/WOUND/MISS/PARRY/RESIST), arg3=critical indicator (CRITICAL/GLANCING/CRUSHING), arg4=amount, arg5=schoolMask (0=physical, 1=holy, 2=fire, 3=nature, 4=frost, 5=shadow, 6=arcane) | NPC/player combat and damage |
| `PLAYER_TARGET_CHANGED` | — | Target changed or lost |
| `UPDATE_MOUSEOVER_UNIT` | — | Mouseover unitId changes (3D model only; does NOT fire when UnitExists("mouseover") becomes nil) |
| `PLAYER_XP_UPDATE` | "player" | XP updated (quest completion or kill) |
| `PLAYER_COMBO_POINTS` | — | Combo points changed |
| `PLAYER_REGEN_DISABLED` | — | Entered combat (regen disabled). Hate list of NPC or PvP action. |
| `PLAYER_REGEN_ENABLED` | — | Left combat (regen restored). Few seconds after latest PvP attack. |
| `PLAYER_ENTER_COMBAT` | — | **MELEE ONLY** — initiates autoattack. Gun/spell/aggro do NOT trigger. |
| `PLAYER_LEAVE_COMBAT` | — | Left combat via death, defeat, or ability. Does NOT fire if fleeing on foot. |
| `PLAYER_ALIVE` | — | Released to graveyard OR accepted pre-release resurrect. Does NOT fire for ghost → alive. |
| `PLAYER_UNGHOST` | — | Player is alive after being a ghost. Fires on: corpse run resurrect, spirit healer accept, zone into dead instance, login. |
| `PLAYER_FLAGS_CHANGED` | unitId ("player") | AFK/DND flags change. Simultaneous changes condensed into single event. |
| `PLAYER_UPDATE_RESTING` | — | Resting state changed (inn/major town) |

### Chat Message Events

| Event | arg1 | Notes |
|-------|------|-------|
| `CHAT_MSG_SYSTEM` | text | Yellow system messages. Timing matters: "Quest accepted" fires BEFORE quest log updates; "Quest completed" fires AFTER quest removed from log. |
| `CHAT_MSG_CHANNEL_NOTICE` | arg1="YOU_CHANGED"/"YOU_LEFT"/"THROTTLED", arg4=channelName (e.g. "2. Trade - City"), arg7=zoneChannelID, arg8=channelIndex, arg9=channelBaseName | Channel join/leave/throttle events |
| `CHAT_MSG_COMBAT_HOSTILE_DEATH` | text ("Snowshow Rabbit dies." / "You have slain Snowshow Rabbit!") | Enemy death in combat chat |
| `CHAT_MSG_SPELL_SELF_DAMAGE` | Combat log string ("Your Fireball hits Snivvle for 842.") | Harmful spells: direct damage, debuffs, DoTs. Also fires on resist/immune. |
| `CHAT_MSG_COMBAT_SELF_HITS` | text | Player hits a creature. Also falling/drowning/burning damage. |
| `CHAT_MSG_COMBAT_XP_GAIN` | text ("Rockjaw Invader dies, you gain 44 experience.") | XP from kills or quest completion. Does NOT fire if no XP gained. |
| `CHAT_MSG_SPELL_DAMAGESHIELDS_ON_SELF` | — | Damage shield reflecting damage (e.g., Thorns) |
| `CHAT_MSG_COMBAT_XP_GAIN` | text | XP gain messages |
| `CHAT_MSG_SPELL_FAILED_LOCALPLAYER` | full combat chat text + reason | Spell cast failures ("You fail to cast Heal: Interrupted", "Not enough mana") |

### Spell & Action Bar Events

| Event | arg1 | Notes |
|-------|------|-------|
| `SPELLCAST_FAILED` | — | Spell cast failed |
| `SPELLCAST_STOP` | — | Spell cast stopped |
| `CURRENT_SPELL_CAST_CHANGED` | — | Currently casting spell changed |
| `ACTIONBAR_UPDATE_STATE` | — | Cooldown and disabling on actionbar |
| `ACTIONBAR_UPDATE_COOLDOWN` | — | Actionbar/inventory slot cooldown start/stop. Also fires on zone entry. |
| `SPELL_UPDATE_COOLDOWN` | — | Fires on spell cast AND every second while channeling. Triggers on GCD. Does NOT fire when cooldown expires. |
| `ACTIONBAR_UPDATE_USABLE` | — | Actionbar/inventory becomes usable/unusable (stealth, potion, rage/mana/energy). Range does not affect. |
| `ACTIONBAR_SLOT_CHANGED` | slot number | Actionbar slot contents change. Also fires when button dimmed state changes (buff expiration, channel end). |
| `SPELL_UPDATE_USABLE` | — | Spell becomes usable or unusable |
| `UPDATE_BONUS_ACTIONBAR` | — | Bonus actionbar update |
| `UPDATE_SHAPESHIFT_FORMS` | — | Available shapeshift forms changed (skill gain) |

### Bag & Inventory Events

| Event | arg1 | Notes |
|-------|------|-------|
| `BAG_UPDATE` | bagID (default bag = 0) | Bag inventory changed |
| `ITEM_LOCK_CHANGED` | "LeftButton" (?) for bag item changes | Container/inventory item lock status changed |

### Player State Events

| Event | arg1 | Notes |
|-------|------|-------|
| `PLAYER_MONEY` | — | Money gained or lost. Compare GetMoney() across fires to determine amount. |
| `UPDATE_EXHAUSTION` | — | Rested bonus changed. Query with GetXPExhaustion(). |
| `UPDATE_FACTION` | — | Faction reputation changed |
| `UPDATE_LFG_TYPES` | — | LFG types update |
| `UPDATE_TICKET` | arg1-arg7 unknown | GM ticket status change |
| `UPDATE_PENDING_MAIL` | — | Pending mail available |
| `TABARD_CANSAVE_CHANGED` | — | Tabard save state changed |
| `MEETINGSTONE_CHANGED` | — | Dungeon finder/meetingstone changed |

### Zone & Map Events

| Event | arg1 | Notes |
|-------|------|-------|
| `ZONE_CHANGED` | — | Player enters an outdoors subzone |
| `ZONE_CHANGED_NEW_AREA` | — | Truly new zone (e.g., Duskwood → Stranglethorn Vale). New set of channels. |
| `MINIMAP_ZONE_CHANGED` | — | Minimap zone text changed |
| `WORLD_MAP_UPDATE` | — | World map should update. In battlegrounds, fires only on zone change (not within a zone). |
| `UPDATE_INSTANCE_INFO` | — | Raid info data available (RequestRaidInfo) |
| `MINIMAP_UPDATE_ZOOM` | — | Minimap scaling changed (outdoor ↔ indoor transition). Compare minimapZoom/minimapInsideZoom CVars. |

### Player & Login Events

| Event | arg1 | Notes |
|-------|------|-------|
| `PLAYER_LOGIN` | — | Before PLAYER_ENTERING_WORLD on login/reload. Does NOT fire on instance enter/leave. |
| `PLAYER_ENTERING_WORLD` | — | Login, /reloadUI, or zone transition. Fires when loading screen appears. |
| `ADDON_LOADED` | addonName ("MyAwesomeAddon") | Fired after each addon is loaded |
| `VARIABLES_LOADED` | — | CVars, keybindings, Blizzard variables loaded |
| `UPDATE_BINDINGS` | — | Keybindings changed |
| `UPDATE_MACROS` | — | Macro content/name/icon changed |
| `DISPLAY_SIZE_CHANGED` | — | Window resize / resolution change |

### UI & Display Events

| Event | arg1 | Notes |
|-------|------|-------|
| `UPDATE_CHAT_COLOR` | arg1=chatType (CHANNEL9 etc.), arg2=r, arg3=g, arg4=b | Chat color update |
| `UPDATE_CHAT_WINDOWS` | — | Chat settings available on load |
| `UPDATE_INVENTORY_ALERTS` | — | Item durability yellow (low) or red (broken) |
| `COMBAT_TEXT_UPDATE` | arg1=combatTextType ("DAMAGE"/"SPELL_DAMAGE"/"DAMAGE_CRIT"...), arg2=amount | Floating combat text. Watched entity set via CombatTextSetActiveUnit(). |

### Faction & Guild Events

| Event | arg1 | Notes |
|-------|------|-------|
| `UPDATE_FACTION` | — | Reputation of a faction changed |
| `PLAYER_GUILD_UPDATE` | "player" | Player gkicked, gquit, etc. |

### Social List Events

| Event | arg1 | Notes |
|-------|------|-------|
| `FRIENDLIST_UPDATE` | — | Fires on: login, open friends window (x2), switch tabs (x2), add/remove friend, friend online/offline |
| `IGNORELIST_UPDATE` | — | Fires twice per add/remove |

### Quest & Pet Events

| Event | arg1 | Notes |
|-------|------|-------|
| `QUEST_LOG_UPDATE` | — | Quest log updated |
| `PET_BAR_UPDATE` | — | Pet bar needs re-render/refresh |
| `SKILL_LINES_CHANGED` | — | Major skill list change (learn/unlearn, Journeyman → Master). Does NOT fire for rank increases. |

### Cursor & Language Events

| Event | arg1 | Notes |
|-------|------|-------|
| `CURSOR_UPDATE` | — | Right-click terrain, mouseover before UPDATE_MOUSEOVER_UNIT, mouseout after. Excludes doodads and non-interactive units. |
| `LANGUAGE_LIST_CHANGED` | — | Language list changed |

### Battlefield Events

| Event | arg1 | Notes |
|-------|------|-------|
| `UPDATE_WORLD_STATES` | — | Battlefield state changes (flag capture, etc.). Occasionally in outdoor world too. |

### Merchant & Loot Events

| Event | arg1 | Notes |
|-------|------|-------|
| `MERCHANT_SHOW` | — | Merchant frame shown |
| `MERCHANT_UPDATE` | — | Merchant inventory updated |
| `MERCHANT_CLOSED` | — | Merchant frame closed (called twice) |
| `LOOT_CLOSED` | — | Player stopped looting. Fires BEFORE final CHAT_MSG_LOOT event. |

---

## Key Implementation Notes for Development

### Event Handler Pattern (Vanilla 1.12)
```lua
local myFrame = CreateFrame("Frame")
myFrame:RegisterEvent("UNIT_HEALTH")
myFrame:SetScript("OnEvent", function()
    -- self and event are always available via closure
    -- arg1, arg2, ... arg9 are event-specific
    DEFAULT_CHAT_FRAME:AddMessage(event .. " " .. tostring(arg1))
end)
```

### Critical Timing Gotchas
- `CHAT_MSG_SYSTEM` fires **before** related state changes (quest log, etc.)
- `LOOT_CLOSED` fires **before** final loot chat messages
- `PLAYER_LOGIN` does NOT fire on instance transitions
- `MERCHANT_CLOSED` fires twice

### Combat Event Distinctions
- `PLAYER_ENTER_COMBAT` / `PLAYER_LEAVE_COMBAT` = melee autoattack only
- `PLAYER_REGEN_DISABLED` / `PLAYER_REGEN_ENABLED` = broader (hate list, PvP)
- `UNIT_FLAGS` also fires on combat entry but scope unclear

### Chat Message Filtering Patterns
Use these events for detecting system-generated messages:
- `CHAT_MSG_SYSTEM` — yellow system text
- `CHAT_MSG_CHANNEL_NOTICE` — channel join/leave/throttle
- `CHAT_MSG_COMBAT_*` — combat log messages
- UI_ERROR_MESSAGE — red error messages ("Your inventory is full.")

### Addon Initialization Order
1. Frame created with `OnLoad` → register events
2. `ADDON_LOADED` fires when addon files are processed
3. `VARIABLES_LOADED` for saved variables
4. `PLAYER_LOGIN` for final initialization (after everything loaded)
5. `PLAYER_ENTERING_WORLD` for zone-specific setup

---

## Glossary of Common Abbreviations Used in Events

| Term | Meaning |
|------|---------|
| unitId | String identifying a game entity: "player", "target", "mouseover", "party1", etc. |
| schoolMask | Numeric damage type: 0=physical, 1=holy, 2=fire, 3=nature, 4=frost, 5=shadow, 6=arcane |
| bagID | Bag slot index; default player bag = 0 |
| channelIndex | Numeric order of joined channels |
| zoneChannelID | Static zone channel ID: 1=General, 2=Trade, 22=LocalDefense |
