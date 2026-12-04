# BIStranslate Feature Comparison: Old (WoWTranslate) vs New

## Overview

The old version was called **WoWTranslate** and was a single monolithic addon file. The new version is called **BIStranslate** and has been completely restructured into many smaller, focused files with a much more sophisticated feature set.

---

## Added Features

### 1. Battle-level Translation
- **Combat log messages** — Now translates damage, healing, and spell effects in combat (previously only chat channels like Say, Guild, Party were supported).
- **Spell event messages** — Translates periodic buffs/debuffs, trade skill messages, and pet-related chat events.
- **Battleground system messages** — Translates Alliance, Horde, and neutral messages that appear in battlegrounds (e.g., "Alliance claims the dungeon", "Horde takes the tower").
- **AFK and DND chat messages** — Now translates "afk" and "dnd" status messages.

### 2. Addon Detection System
- **Detecting other BIS/BTN users** — The addon can now detect which other players in your group are also running BIStranslate (or a compatible bilingual tag addon).
- **`/bis detected` and `/bis addonlist` slash commands** — List all detected BIS/BTN-enabled players in your group.
- **`/bis detected/addonlist` commands** — Allows you to manually register known addon names that support bilingual communication.

### 3. Advanced Message Splitting
- **Long message splitting** — Automatically splits messages that exceed 255 bytes into two separate sends so they don't get cut off.
- **Bilingual split** — Appends the original untranslated text after the translation using a " // " separator.
- **Always show original** — Shows the original text locally in chat even when bilingual split is off; also intelligently strips only the matching language half of incoming bilingual messages.
- **Three independent toggles** — These features can each be turned on or off separately for maximum control.

### 4. Rich Translation History
- **Recent translations** — Stores your last 8 translations for quick reference.
- **`/bis recent` command** — View your recent translation history.

### 5. Shared Dictionary Feature
- **`BIS_SHARED_DICT` dictionary** — A built-in place to define your own personal word-to-word translations that work alongside the cache.

### 6. Improved Glossary System
- **Separate glossary files** — Chinese-to-English and English-to-Chinese glossaries are now in their own dedicated files, making them easier to maintain.
- **Overlapping term handling** — The glossary now intelligently handles overlapping terms (e.g., "Killed" inside "Killed before") so replacements don't corrupt each other.
- **Case-insensitive matching** — Terms like "afk", "AFK", and "Afk" all match correctly now.
- **Translation truncation fix** — Glossary replacements are properly handled when translations get cut off mid-segment.

### 7. Dynamic Localization
- **Multi-language UI** — The config panel labels update automatically when you change your language. Supports Chinese, English, Korean, Japanese, Russian, German, French, Spanish, and Portuguese.
- **`/bis` help text** — Slash command help is localized in all supported languages.
- **Config UI labels** — All UI labels in the settings panel auto-update with language changes.

### 8. Unified Channel Settings
- **Single channel list** — Incoming and outgoing channel settings now share one unified list instead of two separate ones.
- **Per-category filters** — System messages, monster/NPC speech, player emotes, battleground messages, and combat messages can each be toggled independently.

### 9. Item Name Translation Improvements
- **Unknown item names** — Can optionally translate item names that aren't cached yet via the LLM instead of leaving them untranslated.
- **Server item query filter** — Controls whether to attempt server queries for unknown items (default: off to prevent crashes).
- **Quest name translation** — Translates quest link display names through the LLM (default: on).
- **Enchantment name translation** — Translates enchantment link display names through the LLM (default: on).

### 10. Hyperlink Handling Improvements
- **Double hyperlink fix** — Fixed a bug where hyperlinks were being inserted twice in split messages.
- **Multiple unresolved items** — Fixed a bug where translations of uncached items were mapped incorrectly when multiple item links appeared in the same message.
- **Bilingual tags in `/bis` commands** — Slash commands now carry the bilingual tag so they display correctly to other BIS users.

### 11. DLL-side Improvements
- **Clear log command** — `BIS_DLL("BIS", "clear_lua_log")` truncates the debug log file from Lua.
- **Logging improvements** — Thread-safe structured logging with re-entrant nested diagnostic support.

### 12. Minimap Improvements
- **Angle slider in config** — The minimap button position is now adjustable via a slider in the settings panel (0–360°), instead of requiring manual code edits.
- **Minimap texture renamed** — Changed from `ct.tga` to `bis.tga`.

### 13. Provider Configuration
- **OpenAI-compatible only** — Removed support for Google Cloud Translation API and custom HTTP providers. Now exclusively uses OpenAI-compatible endpoints.
- **Configurable model and temperature** — You can now specify the model name and translation temperature (0.0 for most accurate translations).

---

## Removed Features

### 1. Google Cloud Translation API Support
- **Google Cloud translation** — Removed. No longer possible to use Google Cloud's translation API.
- **Google free tier** — Removed. The free-tier Google translation option is gone.
- **Custom HTTP provider** — Removed. Custom HTTP endpoints with custom request/response templates are no longer supported.

### 2. Name Tooltip Feature
- **Item/Quest name tooltips** — The WoWTranslate_NameTooltip.lua file that showed item and quest names in tooltips when you hover over them has been removed.

### 3. Separate Channel Settings
- **Separate incoming/outgoing channels** — The old system had separate `incomingChannels` and `outgoingChannels` lists. Now both share one unified channel list.

### 4. Prefix Customization
- **Outgoing message prefix** — The old version allowed setting a custom text prefix (e.g., "[Translate]") before outgoing translations. This feature has been removed.

### 5. Monolithic Architecture
- **Single-file design** — The old single large `WoWTranslate.lua` file has been split into many smaller, organized files. This isn't a user-visible feature change but represents a major architectural shift.

---

## Changed Features

### Translation Engine
- **Renamed from WoWTranslate to BIStranslate** — The addon name, DLL interface, and all function names have changed.
- **API renamed** — `WoWTranslate_API` → `BIS_API`; `WoWTranslateDB` → `BISDB`.

### Message Tagging System
- **{##} bilingual tag** — Now carries two language codes (sender's language and target language) instead of a single code. This enables better re-translation prevention between bilingual users.
- **{##} tag behavior** — The receiver's language now determines whether the bilingual suffix should be shown or stripped based on the `alwaysShowOriginal` setting.

### Settings Model
- **Unified settings** — Settings are now grouped under `BISDB.filters` with clearer categories (SYSTEM, MONSTER_NPC_EMOTE, PLAYER_EMOTE, COMBAT, BATTLEGROUND_MESSAGES, etc.) instead of scattered boolean flags.
- **Separate incoming/outgoing toggles** — The old version had one master `enabled` flag. Now `enabled` controls incoming translation and `outgoingEnabled` controls outgoing translation independently.

### Default Settings
- **Glossary now enabled by default** — Changed from `false` to `true`.
- **Quest name translation enabled by default** — Changed from `false` to `true`.
- **Enchantment name translation enabled by default** — Changed from `false` to `true`.

### Cache System
- **Cache pruning** — The new version has automatic cache pruning at login to keep the cache from growing too large (max 8000 entries, prunes to 6000).
- **Recent translations list** — New `BIS_RecentList()` function for tracking recent translations.
- **Usage ranking** — Cache entries are ranked by hit count and last-seen date.

### Config UI
- **Tabbed interface** — The config now has three tabs (Provider & Language, Channels, Filters) instead of a single page.
- **Minimap position slider** — Added a visual slider in the config panel for adjusting the minimap button angle.
- **Dynamic label resolution** — All UI labels update automatically when the language changes.

---

## Summary

The new version is a comprehensive upgrade. It adds battle-level translation (combat log, battlegrounds, spells), addon detection, advanced message splitting, rich translation history, shared dictionaries, multi-language UI, and improved hyperlink/item handling. It removes Google Cloud and custom HTTP providers (OpenAI-compatible only now), the name tooltip feature, and prefix customization. The architecture has been completely restructured from a single monolithic file into a modular, maintainable system.