// dllmain.cpp - Main DLL entry point for BIStranslate
// Local translation provider bridge for WoW 1.12

#include <windows.h>
#include <string>

#include "../include/lua_interface.h"
#include "../include/translator_core.h"
#include "../include/logging.h"
#include "../include/utils.h"

using namespace std;

// Global module handle
HMODULE g_hModule = nullptr;

// DLL entry point
BOOL APIENTRY DllMain(HMODULE hModule, DWORD ul_reason_for_call, LPVOID lpReserved)
{
    switch (ul_reason_for_call)
    {
    case DLL_PROCESS_ATTACH:
    {
        // Store module handle
        g_hModule = hModule;

        // Initialize logging first. This is best effort on purpose: a client
        // installed under a path we cannot write to must still get translation.
        if (!InitializeLogging()) {
            LOG_ERROR("Failed to initialize logging system - continuing without log file");
        }

        if (IsLoggingInitialized()) {
            LOG_INFO("BIS: DLL_PROCESS_ATTACH");
            LOG_INFO("Initializing BIStranslate library v1.12.1-Build1...");
        }

        // Initialize translation client
        g_translator = std::make_unique<TranslationClient>();
        if (!g_translator) {
            LOG_ERROR("Failed to create translation client");
            MessageBoxW(NULL, L"Failed to initialize translation system.", L"BIStranslate", MB_OK | MB_ICONERROR);
            return FALSE;
        }

        if (g_translator->LoadConfigFromIni()) {
            LOG_INFO("Loaded provider configuration from BIStranslate.ini");
        }

        // Initialize Lua interface
        if (!InitializeLuaInterface()) {
            LOG_ERROR("Failed to initialize Lua interface");
            MessageBoxW(NULL, L"Failed to initialize Lua interface.", L"BIStranslate", MB_OK | MB_ICONERROR);
            return FALSE;
        }

        LOG_INFO("BIStranslate initialization complete");
        break;
    }
    case DLL_PROCESS_DETACH:
    {
        LOG_INFO("BIS: DLL_PROCESS_DETACH");

        // Cleanup in reverse order
        CleanupLuaInterface();

        if (g_translator) {
            g_translator->Cleanup();
            g_translator.reset();
        }

        CleanupLogging();
        break;
    }
    case DLL_THREAD_ATTACH:
    case DLL_THREAD_DETACH:
        break;
    }
    return TRUE;
}