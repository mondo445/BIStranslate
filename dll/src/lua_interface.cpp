// lua_interface.cpp - Lua interface for BIStranslator
// Handles DLL communication and async translation via BIS_DLL hook.
// OpenAI-compatible provider only; source language auto-detected by LLM.

#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <windows.h>
#include <memory>
#include <string>

#ifdef _MSC_VER
#pragma warning(push, 0)
#endif
#include "json.hpp"
#ifdef _MSC_VER
#pragma warning(pop)
#endif

#ifdef MINHOOK_AVAILABLE
#include "MinHook.h"
#endif

#include "../include/lua_interface.h"
#include "../include/translator_core.h"
#include "../include/logging.h"

using namespace std;
using json = nlohmann::json;

// Lua function pointer types (WoW 1.12 Lua API pointers)
typedef void* (__fastcall* GETCONTEXT)(void);
typedef void (__fastcall* LUA_PUSHSTRING)(void* L, const char* s);
typedef void (__fastcall* LUA_PUSHBOOLEAN)(void* L, int boolean_value);
typedef void (__fastcall* LUA_PUSHNUMBER)(void* L, double n);
typedef void (__fastcall* LUA_PUSHNIL)(void* L);
typedef const char* (__fastcall* LUA_TOSTRING)(void* L, int index);
typedef double (__fastcall* LUA_TONUMBER)(void* L, int index);
typedef int (__fastcall* LUA_TOBOOLEAN)(void* L, int index);
typedef int (__fastcall* LUA_GETTOP)(void* L);
typedef int (__fastcall* LUA_ISNUMBER)(void* L, int index);
typedef int (__fastcall* LUA_ISSTRING)(void* L, int index);

// Memory addresses for WoW 1.12 Lua functions
static auto p_GetContext = reinterpret_cast<GETCONTEXT>(0x7040D0);
static auto p_lua_pushstring = reinterpret_cast<LUA_PUSHSTRING>(0x006F3890);
static auto p_lua_pushboolean = reinterpret_cast<LUA_PUSHBOOLEAN>(0x006F39F0);
static auto p_lua_pushnumber = reinterpret_cast<LUA_PUSHNUMBER>(0x006F3810);
static auto p_lua_pushnil = reinterpret_cast<LUA_PUSHNIL>(0x006F37F0);
static auto p_lua_tostring = reinterpret_cast<LUA_TOSTRING>(0x006F3690);
static auto p_lua_tonumber = reinterpret_cast<LUA_TONUMBER>(0x006F3620);
static auto p_lua_toboolean = reinterpret_cast<LUA_TOBOOLEAN>(0x6F3660);
static auto p_lua_gettop = reinterpret_cast<LUA_GETTOP>(0x006F3070);
static auto p_lua_isnumber = reinterpret_cast<LUA_ISNUMBER>(0x006F34D0);
static auto p_lua_isstring = reinterpret_cast<LUA_ISSTRING>(0x6F3510);

// Hook target - we hook BIS_DLL (WoW's native UnitXP) for IPC
static auto p_BIS_DLL = reinterpret_cast<LUA_CFUNCTION>(0x517350);
static LUA_CFUNCTION p_original_BIS_DLL = nullptr;

// State tracking
static bool g_initialized = false;

static TranslationClient* EnsureTranslator() {
    if (!g_translator) {
        g_translator = make_unique<TranslationClient>();
    }
    return g_translator.get();
}

void* GetLuaContext() {
    void* result = p_GetContext();
    if (!result) {
        LOG_ERROR("Lua context is NULL");
    }
    return result;
}

void lua_pushstring(void* L, const string& str) {
    if (p_lua_pushstring && L) {
        p_lua_pushstring(L, str.c_str());
    }
}

void lua_pushboolean(void* L, bool value) {
    if (p_lua_pushboolean && L) {
        p_lua_pushboolean(L, value ? 1 : 0);
    }
}

void lua_pushnumber(void* L, double value) {
    if (p_lua_pushnumber && L) {
        p_lua_pushnumber(L, value);
    }
}

void lua_pushnil(void* L) {
    if (p_lua_pushnil && L) {
        p_lua_pushnil(L);
    }
}

string lua_tostring(void* L, int index) {
    if (!p_lua_tostring || !L) return "";
    const char* ptr = p_lua_tostring(L, index);
    return ptr ? string(ptr) : "";
}

double lua_tonumber(void* L, int index) {
    if (!p_lua_tonumber || !L) return 0.0;
    return p_lua_tonumber(L, index);
}

bool lua_toboolean(void* L, int index) {
    if (!p_lua_toboolean || !L) return false;
    return p_lua_toboolean(L, index) != 0;
}

int lua_gettop(void* L) {
    if (!p_lua_gettop || !L) return 0;
    return p_lua_gettop(L);
}

bool lua_isnumber(void* L, int index) {
    if (!p_lua_isnumber || !L) return false;
    return p_lua_isnumber(L, index) != 0;
}

bool lua_isstring(void* L, int index) {
    if (!p_lua_isstring || !L) return false;
    return p_lua_isstring(L, index) != 0;
}

static void PushConfigureResult(void* L, bool ok, const string& fallbackError) {
    if (ok) {
        lua_pushstring(L, "ok");
        return;
    }

    string error = fallbackError;
    if (g_translator && !g_translator->GetLastError().empty()) {
        error = g_translator->GetLastError();
    }
    lua_pushstring(L, "error|" + error);
}

// Main BIS command handler
// Commands:
//   BIS_DLL("BIS", "ping") -> "pong"
//   BIS_DLL("BIS", "version") -> version string
//   BIS_DLL("BIS", "configure_openai", endpoint, apiKey, model, temperature) -> "ok" or error
//   BIS_DLL("BIS", "provider_status") -> JSON status string
//   BIS_DLL("BIS", "last_error") -> last provider error
//   BIS_DLL("BIS", "translate_async", requestId, text, targetLang) -> "ok" or error
//   BIS_DLL("BIS", "poll") -> JSON result string or ""
//   BIS_DLL("BIS", "translate", text, targetLang) -> translation or "error|message"
//   BIS_DLL("BIS", "status") -> diagnostic status string
int __fastcall detoured_BIS_DLL(void* L) {
    try {
        LogToFile(LogLevel::Debug, "detoured_BIS_DLL called");

        if (lua_gettop(L) >= 1) {
            string cmd{ lua_tostring(L, 1) };
            LogToFile(LogLevel::Debug, "BIS_DLL cmd=" + cmd + " args=" + to_string(lua_gettop(L)));
            for (int i = 1; i <= lua_gettop(L); i++) {
                string arg{ lua_tostring(L, i) };
                LogToFile(LogLevel::Debug, "  arg[" + to_string(i) + "]='" + arg + "'");
            }

            if (cmd == "BIS") {
                if (lua_gettop(L) < 2) {
                    lua_pushstring(L, "error|no subcommand specified");
                    return 1;
                }

                string subcmd{ lua_tostring(L, 2) };
                LogToFile(LogLevel::Debug, "BIS subcmd=" + subcmd);

                if (subcmd == "ping") {
                    lua_pushstring(L, "pong");
                    return 1;
                }

                if (subcmd == "version") {
                    lua_pushstring(L, "BIStranslator v1.12.1-Build1");
                    return 1;
                }

                if (subcmd == "configure_openai") {
                    if (lua_gettop(L) < 5) {
                        lua_pushstring(L, "error|endpoint, API key, and model required");
                        return 1;
                    }

                    string endpoint{ lua_tostring(L, 3) };
                    string apiKey{ lua_tostring(L, 4) };
                    string model{ lua_tostring(L, 5) };
                    double temperature = 0.0;
                    if (lua_gettop(L) >= 6 && lua_isnumber(L, 6)) {
                        temperature = lua_tonumber(L, 6);
                    } else if (lua_gettop(L) >= 6) {
                        try {
                            temperature = stod(lua_tostring(L, 6));
                        } catch (...) {
                            temperature = 0.0;
                        }
                    }

                    bool ok = EnsureTranslator()->ConfigureOpenAICompatible(endpoint, apiKey, model, temperature);
                    PushConfigureResult(L, ok, "failed to configure OpenAI-compatible provider");
                    return 1;
                }

                if (subcmd == "provider_status") {
                    if (!g_translator) {
                        lua_pushstring(L, "{\"provider\":\"openai\",\"configured\":false,\"ready\":false,\"endpoint\":\"\",\"lastHttpStatus\":0}");
                    } else {
                        lua_pushstring(L, g_translator->GetProviderStatusJson());
                    }
                    return 1;
                }

                if (subcmd == "last_error") {
                    lua_pushstring(L, g_translator ? g_translator->GetLastError() : "");
                    return 1;
                }

                if (subcmd == "status") {
                    string status = "BIS Status: DLL Active, Translator ";
                    status += (g_translator && g_translator->IsInitialized()) ? "Ready" : "Not Ready";
                    if (g_translator) {
                        status += ", Provider: " + g_translator->GetProviderName();
                        status += ", Endpoint: " + g_translator->GetProviderEndpoint();
                        status += ", Pending: " + to_string(g_translator->GetPendingCount());
                        if (g_translator->GetLastHttpStatus() > 0) {
                            status += ", HTTP: " + to_string(g_translator->GetLastHttpStatus());
                        }
                        if (!g_translator->GetLastError().empty()) {
                            status += ", Last error: " + g_translator->GetLastError();
                        }
                    }
                    lua_pushstring(L, status);
                    return 1;
                }

                if (subcmd == "translate_async") {
                    if (lua_gettop(L) < 4) {
                        lua_pushstring(L, "error|requestId and text required");
                        return 1;
                    }

                    string requestId{ lua_tostring(L, 3) };
                    string text{ lua_tostring(L, 4) };

                    // Source language is always auto-detected by the LLM.
                    // Only targetLang is explicitly provided from Lua.
                    string sourceLang = "auto";
                    string targetLang = "en";
                    if (lua_gettop(L) >= 5) {
                        targetLang = lua_tostring(L, 5);
                    }

                    if (!g_translator || !g_translator->IsInitialized()) {
                        lua_pushstring(L, "error|translator not initialized");
                        return 1;
                    }

                    if (text.empty()) {
                        lua_pushstring(L, "error|empty text");
                        return 1;
                    }

                    if (g_translator->TranslateAsync(requestId, text, sourceLang, targetLang)) {
                        lua_pushstring(L, "ok");
                        LOG_DEBUG("Async translation queued: " + requestId + " (auto -> " + targetLang + ")");
                    } else {
                        lua_pushstring(L, "error|failed to queue request");
                    }
                    return 1;
                }

                if (subcmd == "poll") {
                    if (!g_translator) {
                        lua_pushstring(L, "");
                        return 1;
                    }

                    string requestId, translation, error;
                    if (g_translator->PollResult(requestId, translation, error)) {
                        json result;
                        result["id"] = requestId;
                        result["translation"] = translation;
                        result["error"] = error;
                        lua_pushstring(L, result.dump(-1, ' ', false, nlohmann::json::error_handler_t::replace));
                        LOG_DEBUG("Poll returned: " + requestId);
                    } else {
                        lua_pushstring(L, "");
                    }
                    return 1;
                }

                if (subcmd == "log") {
                    // Lua-side debug logging — accepts a message string
                    if (lua_gettop(L) < 3) {
                        LOG_DEBUG("Log subcommand: error - message required");
                        lua_pushstring(L, "error|message required");
                        return 1;
                    }

                    string message{ lua_tostring(L, 3) };
                    LOG_DEBUG("Log subcommand received: '" + message + "'");
                    LogLuaMessage(message);
                    LOG_DEBUG("Log subcommand: wrote to file");
                    lua_pushstring(L, "ok");
                    return 1;
                }

                if (subcmd == "clear_lua_log") {
                    ClearLuaLogFile();
                    LOG_DEBUG("ClearLuaLog subcommand received");
                    lua_pushstring(L, "ok");
                    return 1;
                }

                if (subcmd == "translate") {
                    if (lua_gettop(L) < 3) {
                        lua_pushstring(L, "error|text required");
                        return 1;
                    }

                    string text{ lua_tostring(L, 3) };

                    // Source language is always auto-detected by the LLM.
                    string sourceLang = "auto";
                    string targetLang = "en";
                    if (lua_gettop(L) >= 4) {
                        targetLang = lua_tostring(L, 4);
                    }

                    if (!g_translator || !g_translator->IsInitialized()) {
                        lua_pushstring(L, "error|translator not initialized");
                        return 1;
                    }

                    string result;
                    TranslationResult tr = g_translator->TranslateText(text, result, sourceLang, targetLang);
                    if (tr == TranslationResult::SUCCESS) {
                        lua_pushstring(L, result);
                    } else {
                        lua_pushstring(L, "error|" + (result.empty() ? "translation failed" : result));
                    }
                    return 1;
                }

                lua_pushstring(L, "error|unknown command: " + subcmd);
                return 1;
            }
        }

        if (p_original_BIS_DLL) {
            return p_original_BIS_DLL(L);
        }

        return 0;

    } catch (const exception& e) {
        string error = "BIS Exception: " + string(e.what());
        LOG_ERROR(error);
        lua_pushstring(L, "error|" + string(e.what()));
        return 1;
    } catch (...) {
        LOG_ERROR("BIS Unknown Exception");
        lua_pushstring(L, "error|unknown exception");
        return 1;
    }
}

bool InitializeLuaInterface() {
    if (g_initialized) {
        LOG_WARNING("Lua interface already initialized");
        return true;
    }

    LOG_INFO("Initializing BIS Lua interface...");

#ifdef MINHOOK_AVAILABLE
    if (MH_Initialize() != MH_OK) {
        LOG_ERROR("Failed to initialize MinHook");
        return false;
    }

    if (MH_CreateHook(reinterpret_cast<LPVOID>(p_BIS_DLL),
                      reinterpret_cast<LPVOID>(detoured_BIS_DLL),
                      reinterpret_cast<LPVOID*>(&p_original_BIS_DLL)) != MH_OK) {
        LOG_ERROR("Failed to create hook for BIS_DLL function");
        return false;
    }

    if (MH_EnableHook(reinterpret_cast<LPVOID>(p_BIS_DLL)) != MH_OK) {
        LOG_ERROR("Failed to enable hook for BIS_DLL function");
        return false;
    }

    LOG_INFO("Hook created and enabled at address 0x" + to_string(reinterpret_cast<unsigned long>(p_BIS_DLL)));
#else
    LOG_WARNING("MinHook not available - hooks not installed");
    LOG_WARNING("BIS_DLL not hooked — Lua calls will fall through to original");
#endif

    g_initialized = true;
    LOG_INFO("BIS Lua interface initialization complete");
    return true;
}

void CleanupLuaInterface() {
    if (!g_initialized) {
        return;
    }

    LOG_INFO("Cleaning up BIS Lua interface...");

#ifdef MINHOOK_AVAILABLE
    MH_DisableHook(reinterpret_cast<LPVOID>(p_BIS_DLL));
    MH_RemoveHook(reinterpret_cast<LPVOID>(p_BIS_DLL));
    MH_Uninitialize();
#endif

    g_initialized = false;
    LOG_INFO("BIS Lua interface cleanup complete");
}
