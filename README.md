# BIStranslate

A World of Warcraft 1.12 (Vanilla) real-time chat translation addon.

![BIStranslate Logo](BIStranslate/bis-original.png)

![WoW 1.12](https://img.shields.io/badge/WoW-1.12-orange)
![Lua](https://img.shields.io/badge/Lua-5.0-blue)
![License](https://img.shields.io/badge/License-MIT-green)

## Overview

BIStranslate translates chat messages in real-time using an AI LLM (OpenAI-compatible providers). It works with both incoming and outgoing chat, supporting multiple languages with auto-detection.

### Components

| Layer | Description |
|-------|-------------|
| **C++ DLL** (`BIStranslate/`) | Injected into WoW, hooks the Lua VM to intercept chat and provide a translation API bridge. Pre-built binary included in the addon folder. |
| **Lua Addon** (`BIStranslate/`) | The WoW addon files loaded by `BIStranslate.toc`. Handles chat frame hooking, UI config, caching, localization, minimap button, and item data. |

## Features

- **Real-time translation** — Incoming and outgoing chat translated via OpenAI-compatible LLMs (default: local Ollama with translategemma)
- **Auto-detection** — Source language detected automatically by the LLM
- **Multi-language support** — zhCN, enUS, koKR, jaJP, ruRU, deDE, frFR, esES, ptBR
- **Configurable channels** — Enable/disable translation per channel (Say, Yell, Whisper, Guild, Party, Raid, etc.)
- **Chat filters** — Control visibility of system messages, addon messages, emotes, NPC speech, quest/enchant names
- **Bilingual split** — Optional split for long messages (>255 bytes) and bilingual suffix display
- **Glossary support** — Pre-translate known gaming terms before LLM (Chinese↔English)
- **Translation cache** — In-memory cache with usage ranking to avoid redundant API calls
- **Item name localization** — Shows item names in the target language via tooltip data
- **Slash commands** — `/bis` commands for on/off, status, debug, log, cache management, testing
- **Config UI** — 3-panel dialog for provider, language, channels, and filters
- **Minimap button** — Quick access to config, configurable position (0–360°)
- **{##} tag system** — Bilingual messages carry language codes for re-translation prevention

## Installation

### DLL (Required for injection)

1. Copy `BIStranslate.dll` to your WoW root directory (alongside `WoW.exe`)
2. Add `BIStranslate.dll` to your `dlls.txt` (managed by [Vanilla-Fixes](https://github.com/hannesmann/vanillafixes))
3. Ensure [UnicodeFont](https://github.com/Daribon/UnicodeFont) is installed — required for most users to support Cyrillic and other non-Latin characters in chat

### Lua Addon

1. Download this repo
2. Extract the `BIStranslate/` folder into your WoW `Interface/Addons/` directory
3. Ensure BIStranslate and UnicodeFont add-ons are enabled at the character selection menu

## Configuration

Open the config UI with `/bis show` or click the minimap button.

Key settings:
- **Provider** — OpenAI-compatible API URL, model name, API key (optional for local providers)
- **Language** — Source and target languages for translation
- **Channels** — Per-channel translation toggle
- **Filters** — Control which message types are translated/shown
- **Bilingual Split** — Split long messages, show original text

## DLL API Bridge

The DLL and Lua addon communicate through the `BIS_DLL("BIS", ...)` detour. Subcommands include:
- `ping`, `version`, `status`, `provider_status`, `last_error` — Diagnostics
- `translate_async`, `poll`, `translate` — Translation operations
- `configure_openai` — Provider configuration
- `log`, `clear_lua_log` — Debug log management

## File Structure

```
BIStranslate/
├── BIS.lua                  — Core: chat hooks, translation pipeline, slash commands
├── BIS_API.lua              — DLL communication layer (Lua API)
├── BIS_Config.lua           — Config UI (3-panel dialog)
├── BIS_Cache.lua            — Translation cache (SavedVariables)
├── BIS_Localization.lua     — Language localization (BISTL)
├── BIS_LocExtension.lua     — Extended localization strings
├── BIS_Minimap.lua          — Minimap button
├── BIS_Minimap.xml          — Minimap button XML
├── BIS_AddonDetect.lua      — Addon presence broadcast
├── BIS_Glossary_ZH_EN.lua   — Chinese→English gaming glossary
├── BIS_Glossary_EN_ZH.lua   — English→Chinese gaming glossary
├── BIStranslate.toc         — Addon manifest
└── bis.tga                  — Minimap icon
```

## Lua 5.0 Notes

WoW 1.12 uses Lua 5.0. Key differences from modern Lua:
- Use `table.getn()` instead of `#` for table length
- Use `unpack()` instead of `table.unpack()`
- Use `string.len()` instead of `#` for string length
- Use `getglobal()`/`setglobal()` for dynamic variable access

## License

This project is available for personal, non-commercial use with World of Warcraft. Redistribution requires attribution.
