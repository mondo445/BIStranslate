# CLAUDE.md

BIStranslate is a World of Warcraft 1.12 (Vanilla) real-time chat translation addon. It has two components:

1. **C++ DLL** (`dll/`) — Injected into WoW via `dlls.txt` (managed by Vanilla-Fixes), hooks the Lua VM's `UnitXP` (renamed to `BIS_DLL` in code) using MinHook to intercept Lua calls and provide a translation API bridge.
2. **Lua Addon** (`BIStranslate/`) — The WoW addon files loaded by `BIStranslate.toc`, handling chat frame hooking, UI, caching, localization, minimap button, and item name data.

The addon translates incoming chat from any language (auto-detected by LLM) into a user-selected target language, and outgoing chat into a configurable target. Uses OpenAI-compatible providers only (default: local Ollama with translategemma).

## GitHub

- **Repo**: https://github.com/mondo445/BIStranslate
- **Branch**: `master`
- **Contents**: Only the `BIStranslate/` Lua addon files. The `dll/` source, `references/` docs, and other root files are excluded from the repo but kept in the local workspace.
- **Readme**: `BIStranslate/README.md` — installation, features, architecture overview for end users.

## Architecture Overview

BIStranslate has two layers that communicate via `BIS_DLL("BIS", ...)` detour:

**DLL Layer** (`dll/`) — C++ worker thread handles HTTPS requests to OpenAI-compatible providers, manages translation cache, and exposes a Lua API bridge.
**Lua Layer** (`BIStranslate/`) — WoW addon hooks chat frames, manages UI config, cache, and item data.

Data flow:
```
Chat hook (BIS.lua) → BIS_DLL("BIS", "translate_async") → DLL worker thread → LLM API → callback → display
SendChatMessage hook → BIS_DLL("BIS", "TranslateOutgoing") → DLL worker thread → LLM API → send queue → chat
Settings (BISDB) → Config UI (BIS_Config.lua) → persisted via SavedVariables
```

## Quick Reference — Where to Look

| Need | File(s) | Key lines |
|------|---------|-----------|
| Chat hooking & incoming translation | `BIStranslate/BIS.lua` | ~1066–1450 |
| Outgoing translation | `BIStranslate/BIS.lua` + `BIS_API.lua` | ~1475–1539, ~319–488 |
| DLL API bridge (BIS subcommands) | `dll/src/lua_interface.cpp` | ~159–346 |
| Translation cache | `BIStranslate/BIS_Cache.lua` | ~55–194 |
| Config UI | `BIStranslate/BIS_Config.lua` | ~100–910 (full), ~893–910 (public API) |
| Localization (BISTL) | `BIStranslate/BIS_Localization.lua` + `BIS_LocExtension.lua` | ~56–191 |
| Minimap button | `BIStranslate/BIS_Minimap.lua` / `.xml` | ~7–47 |

| Addon detection | `BIStranslate/BIS_AddonDetect.lua` | ~104–253 |
| Glossary terms | `BIStranslate/BIS_Glossary_ZH_EN.lua`, `BIS_Glossary_EN_ZH.lua` | term → replacement mappings
| Glossary apply | `BIStranslate/BIS.lua` | `ApplyGlossary()` function
| WoW event handling ref docs | `references/wow-event.md` + `references/wow-api.md` | — |

## Key Files

### DLL (C++)

- `dll/src/dllmain.cpp` — Entry point. Initializes logging, TranslationClient, and Lua interface on `DLL_PROCESS_ATTACH`. Loads provider config from `BIS.ini` via `LoadConfigFromIni()`.
- `dll/src/lua_interface.cpp` — Detours WoW's `UnitXP` at memory address `0x517350` (internally renamed to `BIS_DLL`). Handles all `BIS` subcommands: `ping`, `version`, `configure_openai`, `provider_status`, `last_error`, `status`, `translate_async`, `poll`, `translate`, `log` (writes message to `BIS_translate_debug.log`), `clear_lua_log` (truncates `BIS_translate_debug.log`). Uses raw function pointers to WoW's Lua C API (addresses like `0x6F3890` for `lua_pushstring`).
- `dll/include/lua_interface.h` — Function pointer typedefs for the WoW 1.12 Lua VM (Lua 5.0): `LUA_CFUNCTION`, `LUA_PUSHSTRING`, `LUA_TOSTRING`, etc.
- `dll/include/translator_core.h` / `dll/src/translator_core.cpp` — `TranslationClient` class. Manages OpenAI-compatible provider, HTTPS requests via WinHTTP (session-level timeouts: connect 5s, send 5s, receive 15s, total 30s), async request queue with a single worker thread (`Sleep(50)` when idle), and an in-memory cache (max 500 entries, 1-hour expiry via `GetTickCount()`). JSON parsing uses nlohmann/json with `error_handler_t::replace` to handle invalid UTF-8 from the server.
- `dll/src/logging.cpp` / `dll/include/logging.h` — Structured logging to `BIS_dll_debug.log` (DLL directory) and `BIS_translate_debug.log` (Lua-side debug via `BIS_DLL("BIS", "log", ...)`). Thread-safe via `std::recursive_mutex` (allows re-entrancy for nested diagnostic logging). Levels: INFO, WARN, ERROR, DEBUG. Provides `InitializeLogging()`, `CleanupLogging()`, `IsLoggingInitialized()`, `LogToFile()`, `LogLuaMessage()`, and `ClearLuaLogFile()` (truncates the Lua-side log file).
- `dll/src/utils.cpp` / `dll/include/utils.h` — URL parsing, string trim/split, timestamp formatting, DLL path resolution via `GetModuleFileNameW` (wide-char for Cyrillic support), safe `GetProcAddress` with memory protection checks.
- `dll/src/BIS.def` — Module definition file exporting `DllMain`, `detoured_BIS_DLL`.
- `dll/third_party/json.hpp` — nlohmann/json header-only JSON library.
- `dll/third_party/minhook/` — MinHook x86 library (binary `.lib` expected at `MinHook.x86.lib`).

### Lua Addon — Functional Concerns

#### Chat Hooking & Incoming Translation (`BIStranslate/BIS.lua`)
Hooks `AddMessage` on all chat frames, detects channel type via event name, filters system/addon/emote messages, segments text, builds translatable content, calls DLL via `BIS_DLL`, reconstructs hyperlinks, displays translated message.
Key functions:
- `SplitIntoSegmentsIncoming()` — splits text by sentences/clauses for translation
- `BuildTranslatableText()` — extracts translatable segments from hyperlinks + plain text
- `ReconstructMessage()` — restores hyperlinks in translated output
- `HookChatFrames()` / `HookedSendChatMessage()` — installs/removes chat frame hooks
- `GetBitTag()` / `StripTag()` — {##} bilingual tag handling (appends/strips language-coded tags)
- `FindAllHyperlinks()` / `LocalizeHyperlink()` — hyperlink extraction and restoration

#### Outgoing Translation (`BIStranslate/BIS.lua` + `BIStranslate/BIS_API.lua`)
Hooks `SendChatMessage`, translates outgoing chat, manages throttled send queue with two independent split features.
Key functions:
- `SplitIntoSegmentsOutgoing()` — splits outgoing text for translation
- `QueueSend()` — ordered send queue with delay scheduling (`SPLIT_DELAY = 0.5s`)
- `SendBilingual()` — sends messages to chat with optional bilingual split, appends {##} tag
- `BIS_API.Translate()` / `BIS_API.TranslateOutgoing()` — API layer for initiating translations
- `BIS_API.StartPolling()` / `BIS_API.StopPolling()` — demand-based polling control (`POLL_INTERVAL = 0.1s`)
- `BIS_API.GetPendingCount()` / `BIS_API.GetPendingRequests()` — check queued request state

**Bilingual Split Features:**
- `splitLongEnabled` — When true, splits messages into two separate sends when combined length exceeds 255 bytes
- `bilingualSplitEnabled` — When true, appends "//" + original text to outgoing translated messages
- `alwaysShowOriginal` — When true: (a) shows original text locally in chat frame when bi-lingual split is disabled; (b) strips the bilingual suffix (" // ...") in incoming messages when the `{##}` tag matches the receiver's language
- Both features are independent and can be toggled separately
- The `{##}` tag is always appended to outgoing messages for re-translation prevention, regardless of these settings

#### Translation Cache (`BIStranslate/BIS_Cache.lua`)
SavedVariable-backed cache with usage ranking (hits + last-seen day), pruning at login.
Key functions:
- `BIS_CacheGet()` / `BIS_CacheSave()` — cache read/write
- `BIS_RecentList()` — recent-lines buffer for `/bis recent` (RECENT_MAX = 8)
- `BIS_CachePrune()` / `BIS_CacheClear()` — cache maintenance (MAX_ENTRIES = 8000, PRUNE_TO = 6000)
- `BIS_CacheStats()` / `BIS_API.GetSessionCacheStatsFormatted()` — stats reporting

#### Configuration UI (`BIStranslate/BIS_Config.lua`)
3-tab config panel (Provider & Language / Channels / Filters). Unified settings: single enable toggle (`enabled`), separate outgoing toggle (`outgoingEnabled`), unified channel list, two independent split toggles (`splitLongEnabled` and `bilingualSplitEnabled`). Dynamic label resolution via `RegisterLabel()`/`RefreshUILabels()`. Minimap position slider (0–360°) using CT_MasterMod pattern.
Key functions:
- `BIS_ShowConfig()` / `BIS_ToggleConfig()` — open/close config UI (line 896–910)
- `configFrame.RefreshProviderFields()` — update provider UI state

#### Localization (`BIStranslate/BIS_Localization.lua` + `BIStranslate/BIS_LocExtension.lua`)
`BISTL()` dynamic locale resolution based on `BISDB.incomingToLang`, falling back to enUS. Slash command help text localized via `BIS_GetHelpText()` (9 strings per language). Supports zhCN, enUS, koKR, jaJP, ruRU, deDE, frFR, esES, ptBR.
Key functions:
- `BISTL(text)` — main localization helper
- `BIS_GetHelpText()` — localized /bis help

#### Event Handling (`BIStranslate/BIS.lua`)
Handles WoW chat events for all channels (CHAT_MSG_SAY, GUILD, PARTY, RAID, WHISPER, CHANNEL, EMOTE, MONSTER_*). Detects channel type via event name, passes message through translation pipeline.
See `references/wow-event.md` and `references/wow-api.md` for complete event tables, arg details, timing gotchas, and initialization order.

#### Minimap Button (`BIStranslate/BIS_Minimap.lua` / `BIS_Minimap.xml`)
CT_MasterMod pattern. Left-click opens config, right-click toggles frame lock. Position controlled by angle (0–360°) stored in `BIS_CPBPosition`. Default: 285°.
Key functions:
- `BIS_OptionButton_OnClick()` — minimap button click handler
- `BIS_Minimap_SavePosition()` — save angle to SavedVariables

#### Addon Detection (`BIStranslate/BIS_AddonDetect.lua`)
Broadcasts addon presence for bilingual tag awareness. Manages detected list.
Key functions:
- `BIS_AddonDetect_GetList()` — get detected addons
- `BIS_AddonDetect_Start()` / `BIS_AddonDetect_Stop()` — start/stop broadcast
- `BIS_AddonDetect_AddTestEntry()` — add test entry

#### DLL API Bridge (`dll/src/lua_interface.cpp` + `dll/include/lua_interface.h`)
Detours WoW's `UnitXP` at `0x517350` (internally renamed to `BIS_DLL`). Exposes BIS subcommands to Lua: ping, version, configure_openai, provider_status, last_error, status, translate_async, poll, translate. Uses raw function pointers to WoW's Lua C API.
Key functions (C++):
- `detoured_BIS_DLL()` — main command dispatcher (line 159)
- `InitializeLuaInterface()` / `CleanupLuaInterface()` — init/cleanup hooks (lines 348, 384)

#### Translation Core (`dll/src/translator_core.cpp` + `dll/include/translator_core.h`)
`TranslationClient` class. Manages OpenAI-compatible provider, WinHTTP HTTPS requests (session-level timeouts), async request queue with single worker thread (`Sleep(50)` idle), in-memory cache (max 500 entries, 1-hour expiry). JSON parsing uses nlohmann/json with `error_handler_t::replace`.
Key functions:
- `TranslationClient` class methods — provider config, translation, caching

#### DLL Communication Layer (`BIStranslate/BIS_API.lua`)
Lua-side API for communicating with DLL via `BIS_DLL("BIS", ...)`. Async request queue with demand-based polling. Minimal Lua 5.0-compatible JSON parser.
Key functions:
- `BIS_API.CheckDLL()` / `BIS_API.IsAvailable()` — check DLL connectivity (lines 174, 188)
- `BIS_API.GetLastError()` / `BIS_API.GetProviderStatus()` — diagnostics (lines 192, 204)
- `BIS_API.ConfigureOpenAICompatible()` / `BIS_API.HasSavedProviderConfig()` / `BIS_API.ConfigureFromSaved()` — provider config management (lines 235, 258, 263)
- `JsonUnescape()` / `JsonGetRaw()` / `JsonGetString()` / `JsonGetBool()` / `JsonGetNumber()` — JSON parsing helpers (lines 60, 94, 140, 150, 155)

## Working with WoW Events

When implementing or modifying event-based behavior in BIStranslate, **always consult the reference docs** in `references/` first:

- `references\wow-event.md` — Full event catalog (~300+ events) with arg conventions, timing gotchas, combat distinctions, unit IDs, damage school masks, channel IDs.
- `references\wow-api.md` — Chat message event details (all channels), system/UI messages, combat/special spell chat, event handler code examples, initialization order.

**Quick lookup guide:**
| Task | Primary reference |
|------|-------------------|
| Which event fires for a game state change? | `wow-event.md` |
| What args does an event carry? | `wow-api.md` |
| Filtering chat by channel type | `wow-api.md` |
| Combat log / spell chat patterns | `wow-api.md` |
| Initialization order & timing gotchas | Both |

### BIStranslate-Specific Event Handling

BIStranslate hooks several WoW events and chat message types:

- **`CHAT_MSG_SAY`** — Personal channel (incoming translation target)
- **`CHAT_MSG_GUILD`** — Guild channel
- **`CHAT_MSG_PARTY`** — Party channel
- **`CHAT_MSG_RAID`** / **`CHAT_MSG_RAID_LEADER`** / **`CHAT_MSG_RAID_WARNING`** — Raid channels
- **`CHAT_MSG_WHISPER`** — Whisper (private) channel
- **`CHAT_MSG_CHANNEL`** — Custom chat channels
- **`CHAT_MSG_EMOTE`** / **`CHAT_MSG_TEXT_EMOTE`** — Emote messages
- **`CHAT_MSG_MONSTER_SAY`** / **`CHAT_MSG_MONSTER_YELL`** / etc. — Monster speech

All chat message events follow the same pattern: `arg1=message`, `arg2=author`, `arg3=language`. The addon detects channel type via the event name, then passes the message through the translation pipeline.

**Event argument convention (Vanilla Lua 5.0):** No varargs `(...)`. Arguments come from closure: `self` (frame), `event` (event name), `arg1`–`arg9`. Never pass explicit args to the event handler function.

See `references/wow-event.md` and `references/wow-api.md` for complete event tables, arg details, timing gotchas, and initialization order.

## Building the DLL

Requires:
- MSVC (Visual Studio 2019+) with CMake 3.20+
- MinHook x86 library (`dll/third_party/MinHook.x86.lib`) — download from https://github.com/TsudaKageyu/minhook/releases and place at that path

```bash
cd dll
mkdir build && cd build
cmake -G "Visual Studio 17 2022" -A Win32 ..   # or appropriate VS generator
cmake --build . --config Release
```

Output: `BIStranslate.dll` in `build/bin/`. Debug builds produce `BIStranslate_d.dll`.

### Deployment

1. **WoW root directory** — Copy `BIStranslate.dll` to your WoW root directory alongside `WoW.exe` for injection via `dlls.txt` (Vanilla-Fixes).
2. **BIStranslate addon folder** — Also copy a copy to `BIStranslate/` (the WoW addon folder) for easy reference and testing. Build scripts do not automate this copy step; always place a copy in the addon folder after building.

The DLL targets WoW 1.12's Lua VM (Lua 5.0) and is x86-only (WoW 1.12 is 32-bit). It hooks WoW's `UnitXP` at memory address `0x517350` (internally renamed to `BIS_DLL`) using MinHook to intercept Lua API calls.

Compiler settings: C++17, MSVC `/W4 /permissive- /bigobj`, dynamic CRT (`MultiThreadedDLL`). Debug builds get `_d` suffix.

### Testing Lua Code

A standalone Lua 5.0 interpreter is available for testing Lua snippets outside WoW:

```
C:\wow-addon3\lua5\lua50.exe
```

Run it with `lua50.exe script.lua` or pipe input: `echo "print('hello')" | lua50.exe`.

## Common Development Tasks

- **Testing translation**: In-game, use `/bis testlink <text>` or `/bis testitem <text>` for hyperlink testing.
- **Debugging**: `/bis debug` toggles per-translation logging; when enabling, current settings (enabled, outgoingEnabled, outgoingToLang, incomingToLang, glossaryEnabled, splitLongEnabled, bilingualSplitEnabled, channels, filters) are written to `BIS_translate_debug.log`. `/bis log` shows recent entries from BISDebugLog (500-entry ring buffer). `/bis clearlog` clears both the in-memory debug log and the DLL-side `BIS_translate_debug.log` file via `BIS_DLL("BIS", "clear_lua_log")`.
- **Cache management**: `/bis clearcache` clears the translation cache.
- **Provider config**: OpenAI-compatible only. Configure via `/bis show` UI or `BIS.ini` next to the DLL. Default: `http://localhost:11434/v1/chat/completions` with model `translategemma`. Temperature: 0.0.
- **Running tests**: There is no automated test suite. The DLL is tested by loading it into WoW 1.12 and using slash commands.

## Conventions

- Lua code targets Lua 5.0 (WoW 1.12): use `table.getn()` instead of `#`, `unpack()` instead of table unpack, `string.find()` with `true` for literal matches, `pcall()` for error safety, `getglobal()`/`setglobal()` for dynamic access.
- The DLL uses C++17, MSVC static/dynamic CRT toggled in CMakeLists.txt (currently dynamic).
- All DLL→Lua communication goes through the `BIS_DLL` detour — no direct API exposure.
- Error handling: worker thread wraps all work in try/catch to prevent std::terminate → game crash. Lua side uses pcall for all BIS_DLL calls.

## Settings Model

```
enabled = user's master toggle for incoming translation   ← what they want incoming messages translated TO
  │
  ├─→ also synced to outgoingFromLang (migration compat)
  │    └─→ LLM auto-detects source of outgoing messages, translates TO:
  │
  ├─→ determines UI locale via BISTL() dynamic resolution
  │    (incomingToLang → client locale)
  │
  ├─→ used in {##} tag for language-aware re-translation skipping
  │
  └─→ glossaryEnabled (separate toggle) — pre-process known gaming terms before LLM translation (Chinese↔English only)

outgoingEnabled = separate toggle for outgoing translation
outgoingToLang = user's chosen target for their own messages ← what teammates will see
```

Key settings from `defaults` table (BIS.lua line 409):
- `enabled` — incoming translation master toggle (default: true)
- `outgoingEnabled` — outgoing translation toggle (default: true)
- `glossaryEnabled` — pre-translate known gaming terms before LLM (Chinese↔English only, default: true)
- `filters.translateQuestNames` — translate quest link display names via LLM (default: true)
- `filters.translateEnchantNames` — translate enchantment link display names via LLM (default: true)
- `channels` — per-channel enable dict (SAY, YELL, WHISPER, GUILD, PARTY, RAID, BATTLEGROUND, CHANNEL)
- `filters` — per-category filter settings: `SYSTEM`, `MONSTER_NPC_EMOTE`, `PLAYER_EMOTE`, `BATTLEGROUND_MESSAGES`, `COMBAT`, `enableServerItemQuery`, `translateUnknownItemNames`, `translateQuestNames`, `translateEnchantNames`
- `showHiddenAddon` — addon broadcast display toggle (default: false)
- `splitLongEnabled` — split long messages into two separate messages when they exceed 255 bytes (default: true)
- `bilingualSplitEnabled` — append original text with "//" separator to outgoing translations (default: true)
- `alwaysShowOriginal` — show original locally when bi-lingual split disabled + strip bilingual suffix when {##} matches our language (default: false)
- `delayTranslationStart` — if true, start immediately; if false (default), defer to PLAYER_LOGIN

## Key Implementation Details

### Message Flow — Incoming

```
ChatFrame_OnEvent → sets channel/type flags
    ↓
AddMessage hook → {##} tag check → skip if same language
    ↓
Channel filter → system message filter → emote/NPC filter → addon filter
    ↓
Glossary pre-process (if enabled + Chinese↔English pair) → known terms replaced
    ↓
Item cache check (skip server query — crash-safe) → filler-only filter
    ↓
SplitIntoSegments() → BuildTranslatableText() → cache lookup
    ↓
BIS_API.Translate() → BIS_DLL("translate_async") → DLL worker thread
    ↓
Callback → ReconstructMessage() (restore hyperlinks) → BIS_CacheSave → display
```

### Message Flow — Outgoing

```
SendChatMessage hook → channel filter → Glossary pre-process (if enabled + Chinese↔English pair)
    ↓
SplitIntoSegments() → BuildTranslatableText() → BIS_API.TranslateOutgoing()
    ↓
DLL worker thread → callback → ReconstructMessage()
    ↓
SendBilingual() → applies splitLongEnabled and bilingualSplitEnabled settings → combined or split with {##} tag → throttled send queue
```

**Bilingual Split Behavior in SendBilingual:**
- When `bilingualSplitEnabled` is true: appends "//" + original text to translated message
- When `splitLongEnabled` is true: splits messages into two separate sends when combined length exceeds 255 bytes
- When `splitLongEnabled` is false (and `bilingualSplitEnabled` also false): optionally displays original text locally in the chat frame (visible only to sender, not sent to chat) before the translated message — controlled by `alwaysShowOriginal` setting
- `alwaysShowOriginal` also controls incoming translation: when true, strips the bilingual suffix (" // ...") in incoming messages when the `{##}` tag matches the receiver's language; when false, keeps the full bilingual message (tag stripped but both halves visible)
- Both features are independent — can be enabled/disabled separately
- The `{##}` tag is always appended to outgoing messages for re-translation prevention

### {##} Tag Format (aka BTN tag)
Bilingual messages carry ` {##}` (space + `{` + two digits + `}`) where:
- First digit = sender's incoming language code (`incomingToLang`)
- Second digit = sender's outgoing language code (`outgoingToLang`)
Generated by `GetBitTag()` (BIS.lua:47) which looks up both `incomingToLang` and `outgoingToLang` in `LANG_TO_CODE` and returns ` {X#}` format. Stripped by `StripTag()` (BIS.lua:61) which parses the two-digit format and returns `(cleanText, hasTag, senderLangCode, targetLangCode)`.
- 0=en, 1=zh, 2=ko, 3=ja, 4=ru, 5=de, 6=fr, 7=es, 8=pt

Receivers parse the tag via `StripTag()` which returns `(cleanText, hasTag, senderLangCode, targetLangCode)`. When `alwaysShowOriginal` is true: if the sender's incoming or outgoing language matches the receiver's `incomingToLang`, the bilingual suffix (" // ...") is stripped and only the matching half is displayed. When `alwaysShowOriginal` is false: the tag is stripped but the bilingual message is kept intact (both sender's and receiver's language halves are visible). Legacy `{{WT}}` format is also supported (stripped but still translated for backward compatibility).

### Tag-based Re-translation Prevention
The `{##}` tag serves two purposes: (1) preventing re-translation of bilingual outgoing messages between addon users with the same language preference, and (2) preventing re-translation of slash command help text — `GetBitTag()` is called once in the `/bis` fallback handler to append the dynamic tag so chat display strips it but the translation pipeline sees a taggable string.

The `{##}` tag is **conditionally appended** during outgoing translation:
- When `outgoingEnabled` is true and a channel is disabled, `HookedSendChatMessage` appends the tag via `GetBitTag()` so other addon users can recognise the message.
- When a message has hyperlinks only (no translatable text), the tag is appended to the original.
- If `outgoingEnabled` is false (set via `BIS_SetOutgoingEnabled()`), no tag is appended and the original message is sent unchanged.
- If translation is globally disabled (`enabled` = false), incoming messages are not processed but outgoing still respects `outgoingEnabled`.

### Dynamic Localization
`BISTL(text)` resolves the current locale dynamically on each call based on `BISDB.incomingToLang`, falling back to enUS for unsupported languages. The Config.lua uses a `RegisterLabel()` / `RefreshUILabels()` system so all UI labels update when the user changes their incoming language setting.

### Message Filtering
Filter settings are stored in `BISDB.filters` (not separate `translate*` flags):
- **System messages**: `filters.SYSTEM` defaults to `false`. Detected via event flag (ChatFrame_OnEvent) OR by multi-locale content patterns (loot, XP, skill-up, channel open/close). Auto-skipped unless enabled.
- **Addon messages**: `showHiddenAddon` defaults to `false`. Detected via `CHAT_MSG_ADDON` event flag only (no content-pattern matching). Skipped unless enabled.
- **DamageMeters messages**: `showHiddenAddon` controls visibility. Detected by content pattern (`DamageMeters:` or `SYNC_MSG_6_` prefix) in `HookChatFrames`. Never sent to API for translation, regardless of settings. Only shown when `showHiddenAddon` is enabled.
- **Emotes/NPC speech**: `filters.MONSTER_NPC_EMOTE` defaults to `false`. Event-based detection only (`CHAT_MSG_EMOTE`, `CHAT_MSG_MONSTER_*`). Skipped unless enabled. Player emotes are controlled by `filters.PLAYER_EMOTE` (default: true).
- **Quest names**: `filters.translateQuestNames` defaults to `true`. Quest link display names sent to LLM by default.
- **Enchantment names**: `filters.translateEnchantNames` defaults to `true`. Enchantment link display names sent to LLM by default.
- **Glossary**: `glossaryEnabled` defaults to `true`. Known gaming terms pre-translated before LLM by default.
- **Filler-only lines**: No longer filtered by content. Filler messages proceed through the translation pipeline normally.

### Default Settings
- `filters.SYSTEM = false` — System/notification messages hidden by default
- `filters.MONSTER_NPC_EMOTE = false` — Monster/NPC speech hidden by default
- `showHiddenAddon = false` — Add-on messages hidden by default
- `filters.PLAYER_EMOTE = true` — Player emote events shown by default
- `filters.translateQuestNames = true` — Quest link display names translated by default
- `filters.translateEnchantNames = true` — Enchantment link display names translated by default
- `glossaryEnabled = true` — Glossary pre-translation enabled by default

### Unified Settings
Incoming translation uses `enabled` toggle. Outgoing translation uses separate `outgoingEnabled` toggle. Both share the same channel list (`BISDB.channels`) and bilingual split toggle.

## Code Patterns
- **Slash command buttons**: All `/bis` subcommands handled in `BIS.lua` inside `SlashCmdList["BISTRANSLATE"]`. ~12 distinct subcommands (on/enable, off/disable, status, debug, log, clearlog, clearcache, detected/addonlist, testlink, testitem, recent, show/config/options). The fallback `else` block (no args) prints help with 9 command descriptions. Each command reference is appended with a dynamic `{##}` tag via `GetBitTag()`.
- **Hyperlink handling**: `FindAllHyperlinks()` extracts full links including color codes. `LocalizeHyperlink()` replaces display text with English names via `GetItemInfo()`. Items never trigger server queries (crash-safe). Placeholders use `http://ph.bis/N` format, restored via multiple fallback patterns (https, spaced, URL-encoded).
- **Throttled send queue**: `QueueSend()` with `GetTime()` scheduling and order IDs. Split messages get `SPLIT_DELAY = 0.5s` between halves. OnUpdate frame processes due sends every 50ms, sorted by order ID.
- **Item cache polling**: `itemCacheFrame` polls every 50ms for items to become cached. Max 5 retries at 500ms intervals. Timeout triggers immediate processing with whatever is available.

## Lua 5.0 Compatibility Notes

WoW 1.12 runs Lua 5.0 with significant limitations:
- No `#` operator for strings (use `string.len()`)
- No table unpack syntax `{a, b, c}` as function args (use `unpack()`)
- No `pairs()` on empty tables in some edge cases
- No string interpolation (use `..` concatenation)
- No `table.insert` in some builds (but it works in 1.12)
- `GetTime()` returns float seconds since login
- `arg1` global for event handler parameters
- `getglobal()`/`setglobal()` for dynamic variable access
- No coroutines, no `loadstring` sandbox
- String indexing is byte-based (multi-byte UTF-8 requires careful handling)

## SavedVariables

| Variable | Purpose | Default |
|----------|---------|---------|
| `BISDB` | Main settings database | Merged with defaults on load |
| `BISCACHE` | Translation cache entries | `{}` |
| `BISDebugLog` | Debug log ring buffer (500) | `{}` |
| `BISItemNames` | Item name cache (15000 max) | `{}` |
| `BIS_CPBPosition` | Minimap button angle | `285` |

## External References

Two extracted reference docs in `references/` cover WoW 1.12 API and event details for addon development:

- **`references\wow-event.md`** — Complete event catalog (~300+ events) organized by category. Includes arg conventions (Vanilla Lua 5.0: no varargs, closure-based args), critical timing gotchas, combat event distinctions, chat filtering patterns, initialization order, unit ID values, damage school masks, and channel ID references. **Primary source for "which event fires" questions.**

- **`references\wow-api.md`** — Chat message event reference covering all channels (Say, Yell, Whisper, Guild, Officer, Party, Raid, Emote, Text Emote, Channel), system/UI messages, combat/special spell chat patterns, event handler code examples, and glossary of abbreviations. **Primary source for chat filtering, API calls, and WoW UI programming.**

Both files target WoW 1.12.1 (Turtle/Vanilla), Lua 5.0, Interface 11200. Always check these before implementing event handling or message filtering logic.

## Dependencies

- **MinHook** (x86): DLL injection hook library
- **nlohmann/json**: Header-only JSON parser in the DLL
- **WinHTTP API**: HTTPS requests from the DLL
- **WoW 1.12 Lua 5.0 VM**: Runtime environment for addon code

## Installation Notes

The DLL is injected via `dlls.txt` (managed by Vanilla-Fixes). Copy `BIStranslate.dll` to the WoW root directory. The Lua addon installs into `Interface/Addons/BIStranslate/`.

## Maintenance — Keep CLAUDE.md Current

**CLAUDE.md is the single source of truth for this project's architecture and conventions.** After every turn that changes any behavior, file, setting, or workflow, update CLAUDE.md to reflect the change. This ensures future sessions have accurate context. Never leave documentation stale — if a section is outdated, fix it before moving on.

Co-Authored-By: Claude Code <noreply@anthropic.com>