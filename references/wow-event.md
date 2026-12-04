# WoW 1.12 Event Reference — Extracted from events.md

Extracted from: wow-api/events.md
Target: WoW 1.12.1 (Turtle/Vanilla), Lua 5.0, Interface 11200

---

## Event System Basics

Events are the core message-passing system in WoW's UI. Frames register for events via `RegisterEvent()` and handle them via `SetScript("OnEvent", ...)`. An `OnLoad` event fires during frame creation, allowing registration.

### Argument Convention (Vanilla Lua 5.0)
- **No varargs `(...)`** — all arguments come from the enclosing closure created by the event system.
- Always available: `self` (the frame), `event` (event name string)
- Event-specific: `arg1` through `arg9` (max 9 additional args)
- **Never** pass explicit arguments to the anonymous function; they are available via closure.

```lua
local myFrame = CreateFrame("Frame")
myFrame:RegisterEvent("UNIT_HEALTH")
myFrame:SetScript("OnEvent", function()
    -- self and event always available via closure
    -- arg1, arg2, ... arg9 are event-specific
    DEFAULT_CHAT_FRAME:AddMessage(event .. " " .. tostring(arg1))
end)
```

---

## Events by Category

### Player Lifecycle & Login

| Event | arg1 | Notes |
|-------|------|-------|
| `PLAYER_LOGIN` | — | Before `PLAYER_ENTERING_WORLD` on login/reload. Does NOT fire on instance transitions. |
| `PLAYER_ENTERING_WORLD` | — | Login, /reloadUI, zone transition, graveyard respawn. Fires when loading screen appears. Check `GetPlayerMapPosition()` (x=0,y=0) for instance entry. |
| `PLAYER_LOGOUT` | — | After `PLAYER_LEAVING_WORLD`, before variables saved. |
| `PLAYER_LEAVING_WORLD` | — | Logout or other situations. |
| `PLAYER_LEVEL_UP` | arg1=new level, arg2=hp gained, arg3=mana gained, arg4=talent points, arg5-9=str/agi/sta/int/spi | **Use arg1 for level** — `UnitLevel("player")` may be wrong shortly after. arg4 is always 1 except levels 1–9. |
| `PLAYER_LOGIN` / `PLAYER_ENTERING_WORLD` | — | Init order: frame OnLoad → ADDON_LOADED → VARIABLES_LOADED → PLAYER_LOGIN → PLAYER_ENTERING_WORLD |

### Player State & Combat

| Event | arg1 | Notes |
|-------|------|-------|
| `PLAYER_REGEN_DISABLED` | — | Entered combat (regen disabled). Aggro or PvP action. Broader than ENTER/LEAVE_COMBAT. |
| `PLAYER_REGEN_ENABLED` | — | Left combat, a few seconds after latest PvP attack. Regen restored. |
| `PLAYER_ENTER_COMBAT` | — | **MELEE AUTOATTACK ONLY** — initiates autoattack. Gun/spell/aggro do NOT trigger. |
| `PLAYER_LEAVE_COMBAT` | — | Opponents die or player dies. Does NOT fire if fleeing on foot. |
| `PLAYER_ALIVE` | — | Releases to graveyard, accepts pre-release resurrect, feigns death (hunter), lands from jump/fall. NOT for ghost → alive (`PLAYER_UNGHOST` handles that). |
| `PLAYER_UNGHOST` | — | Player is alive after being a ghost. Fires on: corpse run accept, spirit healer accept, zone into dead instance, login. |
| `PLAYER_DEAD` | — | Player has died. |
| `PLAYER_CONTROL_LOST` | — | Unable to control character (fear, taxi). |
| `PLAYER_CONTROL_GAINED` | — | Control restored after PLAYER_CONTROL_LOST. |
| `PLAYER_FLAGS_CHANGED` | unitId ("player") | AFK/DND flags change. Simultaneous changes condensed into single event. |
| `PLAYER_XP_UPDATE` | "player" | XP updated (quest completion or kill). |
| `PLAYER_COMBO_POINTS` | always "player" | **Do NOT use arg1 as combo count** — use `GetComboPoints()` instead. |
| `PLAYER_MONEY` | — | Money gained/lost. Compare `GetMoney()` across fires to determine amount. |
| `PLAYER_UPDATE_RESTING` | — | Resting state (inn/major town). |
| `PLAYER_AURAS_CHANGED` | arg1-9 all nil | Buff/debuff applied or removed from player. Druid form changes (multiple fires per change). Eating/drinking triggers this. |
| `PLAYER_PVP_KILLS_CHANGED` | — | Slayer another player. |
| `PLAYER_PVP_RANK_CHANGED` | — | PvP rank changed. |
| `PLAYER_PVPLEVEL_CHANGED` | — | PvP level changed. |
| `PLAYER_GUILD_UPDATE` | — | Player gkicked, gquit, etc. |
| `PLAYER_TRADE_MONEY` | — | Trades money. |
| `PLAYER_QUITING` | — | Player hits quit button. |
| `PLAYER_PET_CHANGED` | — | Player's pet changes. |
| `PLAYER_SKINNED` | — | Player skinned. |
| `PLAYER_CAMPING` | — | Player is camping. |
| `PLAYTIME_CHANGED` | — | Playtime state changed. |
| `TIME_PLAYED_MSG` | arg1=total time, arg2=current level time | Client received time played message. |

### Unit Events

| Event | arg1 | Notes |
|-------|------|-------|
| `UNIT_HEALTH` | unitId ("player", "target", "mouseover", "party1..4", "partypet1..4") | **Called TWICE for player**. Most important unit event. |
| `UNIT_MANA` | unitId | Mana change (usage or regen). Called once (unlike UNIT_HEALTH which fires twice for player). Also on unit click. |
| `UNIT_ENERGY` | unitId ("player") | Energy affected. |
| `UNIT_RAGE` | unitId ("player") | Rage affected. |
| `UNIT_FOCUS` | — | Focus change. Hunter uses mana now, but pet energy still triggers this. |
| `UNIT_MAXHEALTH` | — | Max health changed. |
| `UNIT_MAXMANA` | — | Max mana changed. |
| `UNIT_MAXENERGY` | — | Max energy changed. |
| `UNIT_MAXRAGE` | — | Max rage changed. |
| `UNIT_MAXFOCUS` | — | Max focus changed. |
| `UNIT_LEVEL` | unitId | Unit level submitted (clicking unit, party member joins). |
| `UNIT_NAME_UPDATE` | unitId | Unit name changes. |
| `UNIT_MODEL_CHANGED` | unitId | 3D model changes. |
| `UNIT_PORTRAIT_UPDATE` | unitId | Portrait changes. |
| `UNIT_INVENTORY_CHANGED` | unitId | Equip/unequip item. Also when new item takes new slot, or stack split. NOT on move within inventory or bank transfer. NOT on merge stacks. |
| `UNIT_FLAGS` | — | Unit flags changed. Entering combat. |
| `UNIT_DYNAMIC_FLAGS` | — | Dynamic flags changed. |
| `UNIT_DISPLAYPOWER` | unit name | Mana type changed. |
| `UNIT_ATTACK` | — | Unit attack affected. |
| `UNIT_DAMAGE` | — | Melee damage changes. Fires multiple times (e.g., weapon change). |
| `UNIT_RANGEDDAMAGE` | — | Ranged damage changes. |
| `UNIT_ATTACK_POWER` | — | Attack power changes. |
| `UNIT_RANGED_ATTACK_POWER` | — | Ranged attack power changes. |
| `UNIT_ATTACK_SPEED` | — | Attack speed listed or affected. |
| `UNIT_DEFENSE` | — | Defense affected. |
| `UNIT_RESISTANCES` | — | Resistances changed. |
| `UNIT_FACTION` | — | Target's faction announced. |
| `UNIT_CLASSIFICATION_CHANGED` | — | Unit classification changed. |
| `UNIT_HAPPINESS` | — | Pet happiness (not studied). |
| `UNIT_LOYALTY` | — | Pet loyalty. |
| `UNIT_QUEST_LOG_CHANGED` | — | Unit quest log changed. |
| `UNIT_PET` | unitId | Unit's pet changes. |
| `UNIT_PET_EXPERIENCE` | — | Pet experience. |
| `UNIT_PET_TRAINING_POINTS` | — | Pet training points. |
| `UNIT_COMBO_POINTS` | — | Combo points. |
| `UNIT_STATS` | — | Stats passed to player. |
| `UNIT_AURASTATE` | — | Short buffs (30s Paladin seals?). Same as UNIT_AURA but unclear distinction. Needs more testing. |

### Unit Combat & Aura

| Event | arg1 | Notes |
|-------|------|-------|
| `UNIT_COMBAT` | arg1=unitId, arg2=event (HEAL/DAMAGE/DODGE/BLOCK/WOUND/MISS/PARRY/RESIST), arg3=critical (CRITICAL/GLANCING/CRUSHING), arg4=amount, arg5=schoolMask (0=physical, 1=holy, 2=fire, 3=nature, 4=frost, 5=shadow, 6=arcane) | NPC/player combat and damage. |
| `UNIT_AURA` | unitId | Buff/debuff/item bonus gained or faded from any entity. **Also fires when you change targets!** |
| `SPELLCAST_FAILED` | — | Spell failed. |
| `SPELLCAST_STOP` | — | Spell cast stops. Called twice for channeled spells (start + completion). |
| `SPELLCAST_START` | arg1=spell name, arg2=duration ms (e.g., 1500 for 1.5s cast) | Spell with casting time begins. No SPELLCAST_START for instant spells (they get STOP instead). |
| `SPELLCAST_INTERRUPTED` | — | Spellcast interrupted. |
| `SPELLCAST_DELAYED` | arg1=disruption time | Spellcast duration increased. |
| `SPELLCAST_CHANNEL_START` | arg1=duration ms, arg2=spell name | Began channeling. May not work on 1.2.1. |
| `SPELLCAST_CHANNEL_STOP` | — | Channel stopped. |
| `SPELLCAST_CHANNEL_UPDATE` | arg1=remaining duration ms | Channel updated. |
| `CURRENT_SPELL_CAST_CHANGED` | — | Currently casting spell changed. |
| `UNIT_SPELLMISS` | arg1=unit name, arg2=action (RESISTED/DODGED/PARRIED/BLOCKED) | Spell missed. |
| `COMBAT_TEXT_UPDATE` | arg1=combatTextType ("DAMAGE"/"SPELL_DAMAGE"/"DAMAGE_CRIT"...), arg2=amount | Floating combat text. Watched entity via CombatTextSetActiveUnit(). |

### Spell & Cooldown Events

| Event | arg1 | Notes |
|-------|------|-------|
| `SPELL_UPDATE_USABLE` | — | Spell becomes usable/unusable. Fires on combat entry, death, potion/stealth change. |
| `SPELL_UPDATE_COOLDOWN` | string(GetTime()) or "LeftButton"/"RightButton" | Spell cooldown starts. Does NOT fire when cooldown expires. Keybind triggers return time string. |
| `SPELLS_CHANGED` | nil/number/"LeftButton" | Learning spellbook content (nil), opening spellbook (tab number, LeftButton for browsing), weapon change (nil). Also fires at regular intervals for no apparent reason. |
| `LEARNED_SPELL_IN_TAB` | tab number | New spell/ability added to spellbook. |
| `START_AUTOREPEAT_SPELL` | — | Autorepeat spell begins. |
| `STOP_AUTOREPEAT_SPELL` | — | Autorepeat spell stops. |
| `ACTIONBAR_UPDATE_STATE` | "LeftButton"/"RightButton"/nil | Actionbar state changes (cooldown and disabling). |
| `ACTIONBAR_UPDATE_COOLDOWN` | "leftButton" on start, nil on stop/zone entry | Cooldown starts/stops on actionbar/inventory. Also fires on zone entry. |
| `ACTIONBAR_UPDATE_USABLE` | — | Actionbar/inventory becomes usable (potion, stealth, rage/mana/energy). Range does not affect. |
| `ACTIONBAR_SLOT_CHANGED` | slot number | Any actionbar slot contents change. Also fires when button dimmed state changes (buff expiration, channel end). |
| `ACTIONBAR_PAGE_CHANGED` | "LeftButton"/"RightButton" | Actionbar page changed (pageup/pagedown). |
| `ACTIONBAR_SHOWGRID` | "LeftButton"/"RightButton" | Actionbar numbers appear (drag spell to bar). |
| `UPDATE_BONUS_ACTIONBAR` | — | Bonus actionbar update. |
| `UPDATE_SHAPESHIFT_FORMS` | — | Available shapeshift forms changed (skill gain). |

### Chat Message Events

#### General Chat Channels

| Event | arg1 | Notes |
|-------|------|-------|
| `CHAT_MSG_SAY` | arg1=message, arg2=author, arg3=language, arg4=channel with number, arg7=channel number, arg9=channel name without number | Say channel. |
| `CHAT_MSG_YELL` | arg1=message, arg2=author, arg3=language | Yell channel. |
| `CHAT_MSG_WHISPER` | arg1=text, arg2=sender, arg6=AFK/DND flag | Whisper received. Rest of args nil (arg7/arg8 = 0). |
| `CHAT_MSG_WHISPER_INFORM` | arg1=text, arg2=recipient, arg3=language | Whisper sent inform. |
| `CHAT_MSG_GUILD` | arg1=message, arg2=author, arg3=language | Guild channel. |
| `CHAT_MSG_OFFICER` | arg1=message, arg2=author, arg3=language | Guild officer channel. |
| `CHAT_MSG_PARTY` | arg1=message, arg2=author, arg3=language | Party channel. |
| `CHAT_MSG_RAID` | — | Raid chat. |
| `CHAT_MSG_RAID_LEADER` | — | Raid leader chat. |
| `CHAT_MSG_RAID_WARNING` | — | Raid warning (from raid leader). |
| `CHAT_MSG_EMOTE` | arg1=message, arg2=author | Custom emote (/e, /emote, send chat with emote flag). |
| `CHAT_MSG_TEXT_EMOTE` | arg1=emote message, arg2=person | Emotes with emote token (/dance, /healme, etc.). |
| `CHAT_MSG_CHANNEL` | arg1=message, arg2=author, arg3=language, arg4=channel (e.g. "5. General - Stormwind City"), arg5=target, arg6=AFK/DND/GM flag, arg7=zone ID, arg8=channel number, arg9=channel name without zone | Channel message received. Zone is always current zone. |
| `CHAT_MSG_CHANNEL_JOIN` | arg1="" (empty), arg2=player name, arg3="" (empty), arg4=channel with number, arg8=channel number, arg9=channel name without number | Someone joins a channel you're in. |

#### System & UI Messages

| Event | arg1 | Notes |
|-------|------|-------|
| `CHAT_MSG_SYSTEM` | text | Yellow system messages. Formats from Blizzard's GlobalStrings.lua (e.g., ERR_LEARN_RECIPE_S, MARKED_AFK_MESSAGE). **Timing**: fires BEFORE related state changes (quest log updates). |
| `SYSMSG` | arg1=message, arg2-4=RGB color | System message. |
| `UI_ERROR_MESSAGE` | message | Red error messages top-center ("Your inventory is full."). |
| `UI_INFO_MESSAGE` | message | Yellow info messages top-center ("No fish are hooked.") |

#### Combat Chat Messages

| Event | arg1 | Notes |
|-------|------|-------|
| `CHAT_MSG_COMBAT_SELF_HITS` | localized chat message | You hit a creature. Also self-damage (falling, drowning, campfire). |
| `CHAT_MSG_COMBAT_SELF_MISSES` | chat message | You miss a creature. |
| `CHAT_MSG_COMBAT_CREATURE_VS_SELF_HITS` | chat message | Creature hits you. |
| `CHAT_MSG_COMBAT_CREATURE_VS_SELF_MISSES` | chat message | Creature misses you. |
| `CHAT_MSG_COMBAT_CREATURE_VS_PARTY_HITS` | chat message | Creature hits party member. |
| `CHAT_MSG_COMBAT_CREATURE_VS_PARTY_MISSES` | chat message | Creature misses party member. |
| `CHAT_MSG_COMBAT_CREATURE_VS_CREATURE_HITS` | chat message | Creature hits another creature. |
| `CHAT_MSG_COMBAT_CREATURE_VS_CREATURE_MISSES` | chat message | Creature misses another creature. |
| `CHAT_MSG_COMBAT_HOSTILE_DEATH` | text ("Snowshoe Rabbit dies.") | Any hostile (NPC or player) dies near you. |
| `CHAT_MSG_COMBAT_XP_GAIN` | text ("Rockjaw Invader dies, you gain 44 experience.") | XP from kills or quest completion. Does NOT fire if no XP gained. |
| `CHAT_MSG_COMBAT_HONOR_GAIN` | format: "%s dies, honorable kill Rank: %s (Estimated Honor Points: %d)" | Successful honorable PvP kill. |
| `CHAT_MSG_SPELL_SELF_DAMAGE` | battle log string ("Fireball hits Enemy for 42 damage") | You cast a damage-dealing spell. Exact same as battle log. |
| `CHAT_MSG_SPELL_SELF_BUFF` | combat text ("Your Heal heals you for 50") | You cast a beneficial spell. |
| `CHAT_MSG_SPELL_FAILED_LOCALPLAYER` | full combat chat + reason | Spell cast failures ("You fail to cast Heal: Interrupted", "Not enough mana"). |

#### Spell Aura & Periodic Effects

| Event | arg1 | Notes |
|-------|------|-------|
| `CHAT_MSG_SPELL_AURA_GONE_SELF` | text ("Prowl fades from you.") | Buff/debuff wears off self (Prowl, MotW, Cat Form, Disarm). |
| `CHAT_MSG_SPELL_AURA_GONE_OTHER` | text ("Thorns fades from Someguy.") | Buff/debuff wears off mob/NPC/other player. |
| `CHAT_MSG_SPELL_PERIODIC_SELF_BUFFS` | "You gain $foo" | Buff cast on self (external buff untested). Also fires for each tick of HoT spells ("You gain 10 health from Rejuvenation"). |
| `CHAT_MSG_SPELL_PERIODIC_SELF_DAMAGE` | debuff text ("You are Disarmed.") | You are debuffed. Also poison/disease: "You suffer 3 damage from Scorpid's Poison". Also Gnomish Death Ray channel. |
| `CHAT_MSG_SPELL_DAMAGESHIELDS_ON_SELF` | — | Damage shield reflects (Thorns). |

#### Creature Spell Chat

| Event | arg1 | Notes |
|-------|------|-------|
| `CHAT_MSG_SPELL_CREATURE_VS_SELF_DAMAGE` | combat text + results | Mob harmful spell on you (hit/resist/dodge). "Mob's Poison hits you for 10." |
| `CHAT_MSG_SPELL_CREATURE_VS_CREATURE_DAMAGE` | combat text | Creature damage spell on non-party raid member. Pet damaged by creature. "Ragnaros' Wrath of Ragnaros hits PlayerName for 1000." |
| `CHAT_MSG_SPELL_CREATURE_VS_CREATURE_BUFF` | combat text | Mob beneficial spell begin + complete. "Mob begins to cast Heal." |
| `CHAT_MSG_SPELL_PERIODIC_CREATURE_BUFFS` | combat text | Mob gains insta-cast beneficial effect. "Mob gains Defensive Stance." |
| `CHAT_MSG_SPELL_PERIODIC_CREATURE_DAMAGE` | — | Creature periodic damage on you. "Highland Strider suffers 8 Fire damage from your Fireball." |
| `CHAT_MSG_SPELL_CREATURE_VS_PARTY_DAMAGE` | — | Creature spell on non-party raid member. |
| `CHAT_MSG_SPELL_CREATURE_VS_PARTY_BUFF` | — | Creature beneficial spell on party. |

#### Friendly/Hostile Player Spell Chat

| Event | arg1 | Notes |
|-------|------|-------|
| `CHAT_MSG_SPELL_FRIENDLYPLAYER_BUFF` | combat text | Non-hostile player begins casting/skill use. "Someguy casts Reinforced Armor +40 on Someguys's Pants." |
| `CHAT_MSG_SPELL_FRIENDLYPLAYER_DAMAGE` | — | Friendly player damage spell. |
| `CHAT_MSG_SPELL_HOSTILEPLAYER_BUFF` | — | Hostile player buff. |
| `CHAT_MSG_SPELL_HOSTILEPLAYER_DAMAGE` | — | Hostile player damage. |
| `CHAT_MSG_SPELL_PERIODIC_FRIENDLYPLAYER_BUFFS` | combat text | Non-hostile player gains buff. "Someguy gains Arcane Intellect." |
| `CHAT_MSG_SPELL_PERIODIC_FRIENDLYPLAYER_DAMAGE` | — | Friendly player periodic damage. |
| `CHAT_MSG_SPELL_PERIODIC_HOSTILEPLAYER_BUFFS` | — | Hostile player heals self/ally. "Priest's Flash Heal critically heals you for 2342". |
| `CHAT_MSG_SPELL_PERIODIC_HOSTILEPLAYER_DAMAGE` | — | Hostile player periodic damage. |
| `CHAT_MSG_SPELL_PARTY_BUFF` | — | Party buff. |
| `CHAT_MSG_SPELL_PARTY_DAMAGE` | — | Party damage. |
| `CHAT_MSG_SPELL_AURA_GONE_PARTY` | — | Aura worn off party member. |
| `CHAT_MSG_SPELL_AURA_GONE_OTHER` | — | Aura worn off other units. |

#### Pet & Special Spell Chat

| Event | arg1 | Notes |
|-------|------|-------|
| `CHAT_MSG_SPELL_PET_BUFF` | — | Pet buff. |
| `CHAT_MSG_SPELL_PET_DAMAGE` | — | Pet damage. |
| `CHAT_MSG_SPELL_ITEM_ENCHANTMENTS` | — | Item enchantments. |
| `CHAT_MSG_SPELL_TRADESKILLS` | — | Tradeskills. |

#### Other Chat Events

| Event | arg1 | Notes |
|-------|------|-------|
| `CHAT_MSG_AFK` | arg1=AFK message, arg2=author | AFK auto-response received. |
| `CHAT_MSG_DND` | arg1=DND message, arg2=author | Do-Not-Disturb auto-response received. |
| `CHAT_MSG_SKILL` | skill message from GlobalStrings.lua | Skill messages: "You have gained the Blacksmithing skill.", "Your skill in Cooking has increased to 221." |
| `CHAT_MSG_LOOT` | loot message | Unit loots an item. |
| `CHAT_MSG_MONEY` | — | Money chat. |
| `CHAT_MSG_MONSTER_SAY` | — | Monster say. |
| `CHAT_MSG_MONSTER_YELL` | text of message | Monster yell. |
| `CHAT_MSG_MONSTER_WHISPER` | — | Monster whisper. |
| `CHAT_MSG_MONSTER_EMOTE` | — | Monster emote. |
| `CHAT_MSG_BATTLEGROUND` | — | Battleground chat. |
| `CHAT_MSG_BATTLEGROUND_LEADER` | — | Battleground leader chat. |
| `CHAT_MSG_BG_SYSTEM_ALLIANCE` | battleground message | Alliance BG events: "The Alliance has taken the Blacksmith!" |
| `CHAT_MSG_BG_SYSTEM_HORDE` | battleground message | Horde BG events: "The Horde has taken the Blacksmith!" |
| `CHAT_MSG_BG_SYSTEM_NEUTRAL` | — | Non-faction BG events (battle start announcement). |
| `CHAT_MSG_COMBAT_LOG` | — | Combat log. |
| `CHAT_MSG_COMBAT_ERROR` | — | Combat error. |
| `CHAT_MSG_COMBAT_FACTION_CHANGE` | — | Faction change in combat. |
| `CHAT_MSG_COMBAT_FRIENDLYPLAYER_HITS` | — | Friendly player hits. |
| `CHAT_MSG_COMBAT_FRIENDLYPLAYER_MISSES` | — | Friendly player misses. |
| `CHAT_MSG_COMBAT_FRIENDLY_DEATH` | — | Friendly death. |
| `CHAT_MSG_COMBAT_PARTY_HITS` | — | Party member hits. |
| `CHAT_MSG_COMBAT_PARTY_MISSES` | — | Party member misses. |
| `CHAT_MSG_COMBAT_PET_HITS` | — | Pet hits. |
| `CHAT_MSG_COMBAT_PET_MISSES` | — | Pet misses. |
| `CHAT_MSG_FILTERED` | — | Filtered message. |
| `CHAT_MSG_IGNORED` | — | Ignored channel. |
| `CHAT_MSG_ADDON` | — | Addon message (SendAddonMessage). |
| `CHAT_MSG_CHANNEL_LEAVE` | — | Channel leave. |
| `CHAT_MSG_CHANNEL_LIST` | — | Channel list. |
| `CHAT_MSG_CHANNEL_NOTICE` | — | Channel join/leave/throttle. See more-api-info.md for details. |
| `CHAT_MSG_CHANNEL_NOTICE_USER` | — | User kicked/joined channel notice. |

### Bag & Inventory Events

| Event | arg1 | Notes |
|-------|------|-------|
| `BAG_UPDATE` | bagID (default player bag = 0) | Bag inventory changed. |
| `BAG_OPEN` | container ID | Bag-like object opened (NOT player containers — removable items only). |
| `BAG_CLOSED` | container ID | Bag closed. |
| `BAG_UPDATE_COOLDOWN` | container ID | Cooldown update call sent to bag. |
| `ITEM_LOCK_CHANGED` | — | Container/inventory item lock status changed (usually from Pickup functions). |
| `ITEM_PUSH` | arg1=stack size, arg2=icon path | Item pushed onto inventory stack (crafting or pickup). |
| `UNIT_INVENTORY_CHANGED` | unitId | Equip/unequip. New slot allocation, stack split triggers it. NOT on move within inventory/bank, NOT on merge stacks. |

### Bank Events

| Event | arg1 | Notes |
|-------|------|-------|
| `BANKFRAME_OPENED` | — | Bank window opened. |
| `BANKFRAME_CLOSED` | — | Bank window closed. |
| `PLAYERBANKSLOTS_CHANGED` | — | One of 24 bank slots changed. Does NOT fire for bank bag changes. |
| `PLAYERBANKBAGSLOTS_CHANGED` | — | Bag slot in bank added/removed (NOT bag content changes). |

### Merchant & Auction Events

| Event | arg1 | Notes |
|-------|------|-------|
| `MERCHANT_SHOW` | — | Merchant frame shown. |
| `MERCHANT_UPDATE` | — | Merchant inventory updated. |
| `MERCHANT_CLOSED` | — | Merchant frame closed (called twice). |
| `AUCTION_HOUSE_SHOW` | — | Auction house opened. |
| `AUCTION_HOUSE_CLOSED` | — | Auction house closed. |
| `AUCTION_ITEM_LIST_UPDATE` | — | Auction item list updated. |
| `AUCTION_BIDDER_LIST_UPDATE` | — | Bidder list updated. |
| `AUCTION_OWNED_LIST_UPDATE` | — | Owned auction list updated. |

### Loot Events

| Event | arg1 | Notes |
|-------|------|-------|
| `LOOT_OPENED` | — | Corpse is looted. |
| `LOOT_CLOSED` | — | Player stopped looting. Fires **BEFORE** final CHAT_MSG_LOOT event. |
| `LOOT_SLOT_CLEARED` | slot number | Loot removed from corpse. |
| `LOOT_BIND_CONFIRM` | — | Attempt to take bind-on-pickup loot. |
| `START_LOOT_ROLL` | arg1=rollID, arg2=roll time | Group loot item being rolled on. |
| `CANCEL_LOOT_ROLL` | — | Cancel a loot roll. |
| `CONFIRM_LOOT_ROLL` | — | Confirm a loot roll. |

### Trade Events

| Event | arg1 | Notes |
|-------|------|-------|
| `TRADE_SHOW` | — | Trade window appears (after request accepted). |
| `TRADE_REQUEST` | player name | Another player wishes to trade. |
| `TRADE_REQUEST_CANCEL` | — | Trade attempt cancelled. |
| `TRADE_ACCEPT_UPDATE` | arg1=player agreed (1/0), arg2=target agreed (1/0) | Both accept button states changed. |
| `TRADE_MONEY_CHANGED` | — | Trade window money value changed. |
| `TRADE_PLAYER_ITEM_CHANGED` | item | Player's trade item changed. |
| `TRADE_TARGET_ITEM_CHANGED` | item | Target's trade item altered. |
| `TRADE_REPLACE_ENCHANT` | arg1=enchantment, arg2=item name | Confirm enchantment replacement in trade. |
| `TRADE_CLOSED` | — | Trade window closed. |
| `TRADE_UPDATE` | — | Trade window changed. |
| `TRADE_SKILL_SHOW` | — | Tradeskill window opened. |
| `TRADE_SKILL_CLOSE` | — | Tradeskill window closed. |
| `TRADE_SKILL_UPDATE` | — | Tradeskill updated (after SHOW, after crafting, filter/tree changes). Fires immediately after TRADE_SKILL_SHOW. |
| `UPDATE_TRADESKILL_RECAST` | — | Tradeskill recast update. |

### Quest Events

| Event | arg1 | Notes |
|-------|------|-------|
| `QUEST_LOG_UPDATE` | — | **Fires very frequently**: first quest view in session, zone change across instance boundary, pick up non-grey item, quest activity (kill mob). |
| `QUEST_GREETING` | — | Quest offered by NPC. |
| `QUEST_DETAIL` | — | Detailed view of quest given. |
| `QUEST_PROGRESS` | — | Viewing quest status. |
| `QUEST_COMPLETE` | — | "Continue" button on quest info page (before "Complete Quest" button). |
| `QUEST_FINISHED` | — | Quest frame changes (Detail→Progress→Reward) or closed. |
| `QUEST_WATCH_UPDATE` | — | Quest tracking/watch list updated. |
| `QUEST_ITEM_UPDATE` | — | Quest items updated. |
| `QUEST_ACCEPT_CONFIRM` | arg1=npc name?, arg2=quest name? | Player needs to confirm quest acceptance. |

### Mail Events

| Event | arg1 | Notes |
|-------|------|-------|
| `MAIL_SHOW` | — | Mailbox opened. |
| `MAIL_CLOSED` | — | Mailbox closed. |
| `MAIL_INBOX_UPDATE` | — | Opened inbox changed (list loaded after open, mail new→read). |
| `MAIL_SEND_SUCCESS` | — | Mail successfully sent. Also called when mailbox opened? (possible bug) |
| `MAIL_SEND_INFO_UPDATE` | — | Item dragged to/from Send Item box in outgoing mail. |
| `MAIL_FAILED` | — | Mail failed. |
| `SEND_MAIL_MONEY_CHANGED` | — | Send mail money changed. |
| `SEND_MAIL_COD_CHANGED` | — | Send mail COD changed. |
| `CLOSE_INBOX_ITEM` | — | Close inbox item. |

### Guild & Social Events

| Event | arg1 | Notes |
|-------|------|-------|
| `GUILD_INVITE_REQUEST` | arg1=inviter, arg2=guild name | Invited to join a guild. |
| `GUILD_INVITE_CANCEL` | — | Guild invitation declined. |
| `GUILD_ROSTER_UPDATE` | — | Guild info cache updated after `GuildRoster()`. |
| `GUILD_MOTD` | — | Guild MOTD changed. |
| `GUILD_REGISTRAR_SHOW` | — | Guild registrar frame shown. |
| `GUILD_REGISTRAR_CLOSED` | — | Guild registrar closed. |
| `FRIENDLIST_UPDATE` | — | Login, open friends window (x2), switch tabs (x2), add/remove friend, friend online/offline. |
| `IGNORELIST_UPDATE` | — | Player added/removed from ignore list. Fires twice for each change. |
| `RESURRECT_REQUEST` | player name | Another player resurrects you. |

### Party & Raid Events

| Event | arg1 | Notes |
|-------|------|-------|
| `PARTY_INVITE_REQUEST` | team leader name | Player invites you to party. |
| `PARTY_INVITE_CANCEL` | — | You decline a party invite. |
| `PARTY_MEMBERS_CHANGED` | — | Party changes. Fires 4x when inviting 4th member (returns 0,1,2,3 from GetNumPartyMembers()). Also fires on raid moves and loot method change (2x). Someone rejecting invite in group also fires. |
| `PARTY_LEADER_CHANGED` | — | Leadership changed. **Known to be buggy.** |
| `PARTY_LOOT_METHOD_CHANGED` | — | Party loot method changed. |
| `PARTY_MEMBER_DISABLE` | player name | Party member offline or dead. |
| `PARTY_MEMBER_ENABLE` | player name | Party member connected again. |
| `RAID_ROSTER_UPDATE` | — | Raid formed/disbanded, players join/leave, looting rules changed (even if not in raid). |
| `RAID_TARGET_UPDATE` | — | Raid target icons updated. |
| `OPEN_MASTER_LOOT_LIST` | — | Master loot list opened. |
| `UPDATE_MASTER_LOOT_LIST` | — | Master loot list updated. |
| `READY_CHECK` | — | Ready check. |

### Pet Events

| Event | arg1 | Notes |
|-------|------|-------|
| `PET_BAR_UPDATE` | — | Pet bar updated/re-render needed. |
| `PET_BAR_SHOWGRID` | — | Pet bar displayed. |
| `PET_BAR_HIDEGRID` | — | Pet bar hidden (dismiss/death). |
| `PET_BAR_UPDATE_COOLDOWN` | — | Pet spell cooldown starts. Does NOT fire when cooldown ends. |
| `PET_ATTACK_START` | — | Pet begins attacking. |
| `PET_ATTACK_STOP` | — | Pet ceases attack. |
| `PET_DISMISS_START` | — | Pet dismissal begins. |
| `PET_STABLE_SHOW` | — | Pet stable opened. |
| `PET_STABLE_CLOSED` | — | Pet stable closed. |
| `PET_STABLE_UPDATE` | — | Pet stable updated. |
| `PET_STABLE_UPDATE_PAPERDOLL` | — | Pet stable paperdoll updated. |
| `PET_UI_CLOSE` | — | Pet UI closed. |
| `PET_UI_UPDATE` | — | Pet UI updated. |
| `LOCALPLAYER_PET_RENAMED` | — | Player's pet renamed. |

### Zone & Map Events

| Event | arg1 | Notes |
|-------|------|-------|
| `ZONE_CHANGED` | — | Player enters new zone (smallest named subdivision). Fires when minimap text changes. |
| `ZONE_CHANGED_INDOORS` | — | New zone within a city. |
| `ZONE_CHANGED_NEW_AREA` | — | Truly new zone AND area (Duskwood → Stranglethorn Vale). **New set of channels.** Mutually exclusive with ZONE_CHANGED. |
| `MINIMAP_ZONE_CHANGED` | — | Minimap zone text changed. |
| `WORLD_MAP_UPDATE` | — | World map should update. In battlegrounds, fires only on zone change (not within a zone). |
| `CLOSE_WORLD_MAP` | — | World map hidden. |
| `WORLD_MAP_NAME_UPDATE` | — | World map name updated. |
| `UPDATE_INSTANCE_INFO` | — | Raid info data available (RequestRaidInfo). |
| `MINIMAP_UPDATE_ZOOM` | — | Minimap scaling changed (outdoor ↔ indoor). Compare minimapZoom/minimapInsideZoom CVars with GetZoom(). Does NOT relate to +/- zoom buttons. |
| `MINIMAP_PING` | arg1=unitId, arg2=x, arg3=y | Minimap ping created. |

### Instance & Dungeon Events

| Event | arg1 | Notes |
|-------|------|-------|
| `INSTANCE_BOOT_START` | — | Countdown to boot player from instance starts. |
| `INSTANCE_BOOT_STOP` | — | Boot countdown stops. |
| `CORPSE_IN_RANGE` | — | Player in range of body. |
| `CORPSE_OUT_OF_RANGE` | — | Player out of range of body. |
| `CORPSE_IN_INSTANCE` | — | Corpse in instance. |
| `MEETINGSTONE_CHANGED` | — | Dungeon finder/meetingstone changed (?). |
| `TABARD_CANSAVE_CHANGED` | — | Tabard save state possible. |
| `TABARD_SAVE_PENDING` | — | Tabard save pending. |
| `CLOSE_TABARD_FRAME` | — | Guild dress frame closed. |
| `OPEN_TABARD_FRAME` | — | Guild dress frame opened. |

### Battleground & World States

| Event | arg1 | Notes |
|-------|------|-------|
| `UPDATE_BATTLEFIELD_STATUS` | — | Queue join, instance change, enter/leave instance. |
| `UPDATE_BATTLEFIELD_SCORE` | — | Warsong Gulch flag status (picked up, dropped, etc.). |
| `UPDATE_WORLD_STATES` | — | Battlefield state changes (flag capture). Occasionally in outdoor world too. |
| `BATTLEFIELDS_SHOW` | — | Battlefields frame shown. |
| `BATTLEFIELDS_CLOSED` | — | Battlefields closed. |
| `ZONE_UNDER_ATTACK` | — | Zone under attack. May not fire for WorldDefense (comes via CHAT_MSG_CHANNEL instead). |

### Duel Events

| Event | arg1 | Notes |
|-------|------|-------|
| `DUEL_REQUESTED` | opponent name | Challenged to a duel. |
| `DUEL_INBOUNDS` | — | Player still in duel bounds. |
| `DUEL_OUTOFBOUNDS` | — | Player leaves duel bounds. |
| `DUEL_FINISHED` | — | Duel finished. |

### Taxi & Transportation

| Event | arg1 | Notes |
|-------|------|-------|
| `TAXIMAP_OPENED` | — | Taxi viewer opened. |
| `TAXIMAP_CLOSED` | — | Taxi frame closed. |
| `AUTOFOLLOW_BEGIN` | unit being followed | Auto-follow started. May not be target (portrait right-click or /follow command). |
| `AUTOFOLLOW_END` | — | Auto-follow stopped. |

### Crafting & Trade Skill Windows

| Event | arg1 | Notes |
|-------|------|-------|
| `CRAFT_SHOW` | mouse button used to open | Crafting skill window opens (Enchanting, etc.). |
| `CRAFT_CLOSE` | mouse button used to close | Crafting skill window closes. |
| `CRAFT_UPDATE` | — | Crafting event updating. |

### Trainer Events

| Event | arg1 | Notes |
|-------|------|-------|
| `TRAINER_SHOW` | — | Trainer frame shown. |
| `TRAINER_CLOSED` | — | Trainer closed. |
| `TRAINER_UPDATE` | — | Trainer needs update. |

### Gossip & NPC Events

| Event | arg1 | Notes |
|-------|------|-------|
| `GOSSIP_SHOW` | — | Talk to NPC (quest dialogue and vending boxes do NOT trigger). |
| `GOSSIP_CLOSED` | nil if out of range, otherwise mouse button | Close NPC talk window (called twice). |
| `GOSSIP_ENTER_CODE` | — | Gossip enter code. |

### Item & Text Events

| Event | arg1 | Notes |
|-------|------|-------|
| `ITEM_TEXT_BEGIN` | — | Item text begins displaying. |
| `ITEM_TEXT_READY` | — | Item text can continue/scroll. |
| `ITEM_TEXT_CLOSED` | — | Item text viewing complete. |
| `ITEM_TEXT_TRANSLATION` | — | Item being translated. |
| `DELETE_ITEM_CONFIRM` | item name | Player attempts to destroy an item. |
| `EQUIP_BIND_CONFIRM` | — | Attempt to equip bind-on-equip loot. |
| `AUTOEQUIP_BIND_CONFIRM` | — | Game attempts to autobind bind-on-equip items. |

### Confirm Dialog Events

| Event | arg1 | Notes |
|-------|------|-------|
| `CONFIRM_SUMMON` | — | Confirm summon. |
| `CONFIRM_TALENT_WIPE` | — | Confirm talent wipe. |
| `CONFIRM_PET_UNLEARN` | — | Confirm pet unlearn. |
| `CONFIRM_XP_LOSS` | — | Confirm XP loss for body recovery. |
| `CONFIRM_BINDER` | — | Confirm binder. |
| `REPLACE_ENCHANT` | arg1=enchantment name, arg2=item name | Confirm enchantment replacement. |
| `BIND_ENCHANT` | — | Enchanting unbound item. |
| `PETITION_SHOW` | — | Petition shown. |
| `PETITION_CLOSED` | — | Petition closed. |

### Spell Cast Detail Events (Advanced)

| Event | arg1 | Notes |
|-------|------|-------|
| `SPELLCAST_CHANNEL_START` | arg1=duration ms, arg2=spell name | Began channeling. May not work on 1.2.1. |
| `SPELLCAST_CHANNEL_STOP` | — | Channel stopped. |
| `SPELLCAST_CHANNEL_UPDATE` | arg1=remaining duration ms | Channel updated. |
| `SPELLCAST_DELAYED` | arg1=disruption time | Spellcast duration increased. |
| `SPELLCAST_START` | arg1=spell name, arg2=duration ms | Spell with cast time begins. No instant spell variant (they get STOP). |
| `SPELLCAST_STOP` | — | Spell cast stops. Called twice for channeled spells. |

### Mirror Timer Events

| Event | arg1 | Notes |
|-------|------|-------|
| `MIRROR_TIMER_START` | arg1=timer, arg2=value, arg3=maxvalue, arg4=scale, arg5=paused, arg6=label | Some timer starts (hold breath, etc.). |
| `MIRROR_TIMER_PAUSE` | pause duration | Timer paused. |
| `MIRROR_TIMER_STOP` | — | Timer stopped. |

### Screen & Display Events

| Event | arg1 | Notes |
|-------|------|-------|
| `DISPLAY_SIZE_CHANGED` | — | Window resize / resolution change. |
| `SCREENSHOT_SUCCEEDED` | — | Screenshot successfully taken. |
| `SCREENSHOT_FAILED` | — | Screenshot failed. |
| `CLEAR_TOOLTIP` | — | Tooltip needs to be wiped. |
| `SHOW_COMPARE_TOOLTIP` | — | Compare tooltip shown. |

### Memory Events

| Event | arg1 | Notes |
|-------|------|-------|
| `MEMORY_EXHAUSTED` | current memory limit (MB) | All UI memory exhausted. |
| `MEMORY_RECOVERED` | — | WoW recovered from OOM error. |

### System & Configuration Events

| Event | arg1 | Notes |
|-------|------|-------|
| `ADDON_LOADED` | addonName ("MyAwesomeAddon") | Fired after each addon loaded (initial load or LoadAddOn()). Fires after Saved Variables loaded from disk. |
| `VARIABLES_LOADED` | — | CVars, keybindings, Blizzard variables loaded into memory. During loading phase. |
| `UPDATE_BINDINGS` | — | Keybindings changed. After SaveBindings() completion. |
| `UPDATE_MACROS` | — | Macro content/name/icon changed. |
| `CVAR_UPDATE` | arg1=cvarname, arg2=value | CVar changed. |
| `LANGUAGE_LIST_CHANGED` | — | Language list changed. |
| `EXECUTE_CHAT_LINE` | chat line | Chat line needs processing. |
| `UPDATE_CHAT_COLOR` | arg1=chatType (CHANNEL9 etc.), arg2-4=R/G/B | Chat color update. |
| `UPDATE_CHAT_WINDOWS` | — | Chat settings available on load / reason to update chat windows. |
| `SYSMSG` | arg1=message, arg2-4=RGB | System message. |
| `CURSOR_UPDATE` | — | Player single-clicks terrain. Excludes doodads, NPCs, other PCs. |
| `UPDATE_MOUSEOVER_UNIT` | — | Mouseover unitId changed. Does NOT fire when UnitExists("mouseover") becomes nil or on unitframe hover. |

### Petition & Character Events

| Event | arg1 | Notes |
|-------|------|-------|
| `SELECT_FIRST_CHARACTER` | — | Select first character. |
| `SELECT_LAST_CHARACTER` | — | Select last character. |
| `UPDATE_SELECTED_CHARACTER` | — | Selected character updated. |
| `CHARACTER_LIST_UPDATE` | — | Character list updated. |
| `CHARACTER_POINTS_CHANGED` | — | Character points changed. |
| `INSPECT_HONOR_UPDATE` | — | Honor update on inspect. |

### Tooltip Events

| Event | arg1 | Notes |
|-------|------|-------|
| `TOOLTIP_ANCHOR_DEFAULT` | tooltip name | Tooltip anchor should reset. (Was removed in 1700, use OnTooltipAdd_Money) |
| `TOOLTIP_ADD_MONEY` | arg1=tooltip name, arg2=money amount | Tooltip has money added. **Removed in version 1700.** |

### Other Events

| Event | arg1 | Notes |
|-------|------|-------|
| `GMSURVEY_DISPLAY` | — | GM survey displayed. |
| `GM_PLAYER_INFO` | — | GM player info. |
| `SUGGEST_REALM` | — | Suggest realm. |
| `WHO_LIST_UPDATE` | — | SendWho() result received. Use SetWhoToUI() to manipulate. |
| `NEW_AUCTION_UPDATE` | — | New auction update. |
| `LOTTERY_SHOW` | — | Lottery shown. |
| `LOTTERY_ITEM_UPDATE` | — | Lottery item updated. |
| `MINIGAME_UPDATE` | — | Minigame update. |
| `START_MINIGAME` | — | Start minigame. |
| `CLOSE_INBOX_ITEM` | — | Close inbox item. |
| `BILLING_NAG_DIALOG` / `IGR_BILLING_NAG_DIALOG` | — | Billing nag dialog (legacy). |

---

## Key Implementation Notes for Development

### Initialization Order (Critical)
```
Frame OnLoad → register events
    ↓
ADDON_LOADED (after SavedVars loaded from disk)
    ↓
VARIABLES_LOADED (CVars, keybindings, Blizzard vars)
    ↓
PLAYER_LOGIN (before PLAYER_ENTERING_WORLD, NOT on instance transition)
    ↓
PLAYER_ENTERING_WORLD (login, /reloadUI, zone change, graveyard respawn)
```

### Critical Timing Gotchas
- `CHAT_MSG_SYSTEM` fires **before** related state changes (quest log not yet updated)
- `LOOT_CLOSED` fires **BEFORE** final CHAT_MSG_LOOT event
- `MERCHANT_CLOSED` fires **twice**
- `PARTY_MEMBERS_CHANGED` fires 4x when inviting 4th member (GetNumPartyMembers() returns 0,1,2,3)
- `FRIENDLIST_UPDATE` fires twice on window open and tab switch
- `IGNORELIST_UPDATE` fires twice per add/remove
- `PLAYER_ENTER_COMBAT`/`LEAVE_COMBAT` = melee autoattack ONLY; use `PLAYER_REGEN_DISABLED`/`ENABLED` for broader combat detection
- `UNIT_AURA` fires when you **change targets**, not just on aura changes

### Combat Event Distinctions
| Pair | Scope |
|------|-------|
| `PLAYER_ENTER_COMBAT` / `LEAVE_COMBAT` | Melee autoattack only |
| `PLAYER_REGEN_DISABLED` / `ENABLED` | Broader — aggro + PvP actions |
| `UNIT_FLAGS` | Also fires on combat entry (unclear full scope) |

### Chat Message Filtering Patterns
- **System messages**: `CHAT_MSG_SYSTEM` (yellow), `SYSMSG`
- **Channel events**: `CHAT_MSG_CHANNEL_NOTICE`, `CHAT_MSG_CHANNEL_JOIN`
- **Combat log**: `CHAT_MSG_COMBAT_*`, `CHAT_MSG_SPELL_*`
- **UI errors**: `UI_ERROR_MESSAGE` (red), `UI_INFO_MESSAGE` (yellow)
- **Direct chat**: `CHAT_MSG_SAY/YELL/WHISPER/GUILD/PARTY/RAID/EMOTE`

### Addon Initialization Best Practices
1. Create frame with `OnLoad` → register events
2. Use `ADDON_LOADED` for addon-specific setup (after SavedVars loaded)
3. Use `VARIABLES_LOADED` for CVar-dependent initialization
4. Use `PLAYER_LOGIN` for final init (everything loaded, NOT on instance enter)
5. Use `PLAYER_ENTERING_WORLD` for zone-specific setup

### Battleground Events
- `CHAT_MSG_BG_SYSTEM_ALLIANCE/HORDE/NEUTRAL` — faction-specific and neutral BG messages
- `UPDATE_BATTLEFIELD_STATUS` — queue/instance transitions
- `UPDATE_BATTLEFIELD_SCORE` — Warsong Gulch flag events
- `UPDATE_WORLD_STATES` — battlefield state changes

### Quest Event Frequency
`QUEST_LOG_UPDATE` fires very frequently — on first quest view, zone boundary crossing, item pickup, and quest activity. Do not use for heavy computation; debounce or cache results.

### Unit ID Values
Valid unitId strings: `"player"`, `"target"`, `"mouseover"`, `"pet"`, `"party1"`–`"party4"`, `"partypet1"`–`"partypet4"`, `"raid1"`–`"raid40"`, `"boss1"`–`"boss5"`, `"focus"`, and any unit name string.

### Damage School Mask
| Value | School |
|-------|--------|
| 0 | Physical |
| 1 | Holy |
| 2 | Fire |
| 3 | Nature |
| 4 | Frost |
| 5 | Shadow |
| 6 | Arcane |

### Channel ID Reference
| Zone Channel ID | Channel |
|-----------------|---------|
| 1 | General |
| 2 | Trade |
| 22 | LocalDefense |
