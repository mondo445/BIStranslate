// logging.cpp - Logging system for BIStranslate
//
// Two files are written next to the DLL:
//   BIStranslate_dll_debug.log   - DLL-side events (always on, best effort)
//   BIStranslate_lua_debug.log   - Lua-side /bis debug output (via "log" subcommand)
//
// Logging is deliberately non-fatal: if the client sits in a path we cannot
// write to, translation must still work.

#include <windows.h>
#include <string>
#include <fstream>
#include <iostream>
#include <ctime>
#include <iomanip>
#include <sstream>
#include <mutex>

#include "../include/logging.h"
#include "../include/utils.h"

using namespace std;

// Global logging state
static bool g_loggingInitialized = false;
static string g_logFilePath;
static recursive_mutex g_logMutex;

bool InitializeLogging() {
    lock_guard<recursive_mutex> lock(g_logMutex);

    if (g_loggingInitialized) {
        return true;
    }

    try {
        // Get the DLL directory
        string dllPath = GetDllPath();

        // Fallback: if GetDllPath fails (rare), use the process directory,
        // then the temp directory. Never give up on logging silently.
        if (dllPath.empty()) {
            wchar_t exePath[MAX_PATH];
            if (GetModuleFileNameW(NULL, exePath, MAX_PATH) > 0) {
                size_t lastSlash = wstring(exePath).find_last_of(L"\\/");
                if (lastSlash != wstring::npos) {
                    wchar_t dir[MAX_PATH];
                    wmemcpy(dir, exePath, lastSlash);
                    dir[lastSlash] = L'\0';
                    int size = WideCharToMultiByte(CP_UTF8, 0, dir, static_cast<int>(lastSlash), nullptr, 0, nullptr, nullptr);
                    if (size > 0) {
                        string dirUtf8(size, '\0');
                        WideCharToMultiByte(CP_UTF8, 0, dir, static_cast<int>(lastSlash), &dirUtf8[0], size, nullptr, nullptr);
                        g_logFilePath = dirUtf8 + "/BIStranslate_dll_debug.log";
                        g_loggingInitialized = true;
                        return true;
                    }
                }
            }
            char tempPath[MAX_PATH];
            if (GetTempPathA(MAX_PATH, tempPath)) {
                g_logFilePath = string(tempPath) + "BIStranslate_dll_debug.log";
            } else {
                g_logFilePath = "./BIStranslate_dll_debug.log";
            }
            g_loggingInitialized = true;
            return true;
        }

        // Extract directory from DLL path
        size_t lastSlash = dllPath.find_last_of("\\/");
        string dllDir = dllPath.substr(0, lastSlash);

        // Create log file path
        g_logFilePath = dllDir + "/BIStranslate_dll_debug.log";

        // Test if we can write to the log file
        ofstream testFile(g_logFilePath, ios::app);
        if (!testFile.is_open()) {
            return false;
        }

        // Write initialization message
        testFile << "\n" << string(60, '=') << "\n";
        testFile << "BIStranslate v1.12.1-Build1 initialized at " << GetCurrentTimestamp() << "\n";
        testFile << string(60, '=') << "\n";
        testFile.close();

        g_loggingInitialized = true;
        return true;

    } catch (...) {
        return false;
    }
}

bool IsLoggingInitialized() {
    lock_guard<recursive_mutex> lock(g_logMutex);
    return g_loggingInitialized;
}

void CleanupLogging() {
    lock_guard<recursive_mutex> lock(g_logMutex);

    if (!g_loggingInitialized) {
        return;
    }

    try {
        // Write cleanup message
        ofstream logFile(g_logFilePath, ios::app);
        if (logFile.is_open()) {
            logFile << "[" << GetCurrentTimestamp() << "] [INFO] BIStranslate cleanup complete\n";
            logFile << string(60, '=') << "\n\n";
            logFile.close();
        }
    } catch (...) {
        // Ignore errors during cleanup
    }

    g_loggingInitialized = false;
}

void LogToFile(LogLevel level, const string& message) {
    if (!g_loggingInitialized) {
        return;
    }

    lock_guard<recursive_mutex> lock(g_logMutex);

    try {
        ofstream logFile(g_logFilePath, ios::app);
        if (!logFile.is_open()) {
            return;
        }

        // Get level string
        string levelStr;
        switch (level) {
            case LogLevel::Info: levelStr = "INFO"; break;
            case LogLevel::Warning: levelStr = "WARN"; break;
            case LogLevel::Error: levelStr = "ERROR"; break;
            case LogLevel::Debug: levelStr = "DEBUG"; break;
        }

        // Write log entry
        logFile << "[" << GetCurrentTimestamp() << "] [" << levelStr << "] " << message << "\n";
        logFile.close();

    } catch (...) {
        // Ignore logging errors to prevent cascading failures
    }
}

// Separate log file for Lua-side debug messages (BIStranslate_lua_debug.log)
static string g_luaLogFilePath = "";

void InitializeLuaLogFilePath() {
    try {
        string dllPath = GetDllPath();
        if (dllPath.empty()) {
            g_luaLogFilePath = "./BIStranslate_lua_debug.log";
        } else {
            size_t lastSlash = dllPath.find_last_of("\\/");
            string dllDir = dllPath.substr(0, lastSlash);
            g_luaLogFilePath = dllDir + "/BIStranslate_lua_debug.log";
        }
    } catch (...) {
        g_luaLogFilePath = "./BIStranslate_lua_debug.log";
    }
}

void LogLuaMessage(const string& message) {
    if (!g_loggingInitialized) {
        // Nothing useful to do; keep the DLL silent rather than failing.
        return;
    }

    if (g_luaLogFilePath.empty()) {
        InitializeLuaLogFilePath();
    }

    lock_guard<recursive_mutex> lock(g_logMutex);

    try {
        ofstream logFile(g_luaLogFilePath, ios::app);
        if (!logFile.is_open()) {
            LogToFile(LogLevel::Error, "LogLuaMessage: failed to open " + g_luaLogFilePath);
            return;
        }

        logFile << "[" << GetCurrentTimestamp() << "] [LUA] " << message << "\n";
        logFile.close();

    } catch (...) {
        // Ignore logging errors
    }
}

void ClearLuaLogFile() {
    if (!IsLoggingInitialized()) {
        return;
    }

    string path = g_luaLogFilePath;
    if (path.empty()) {
        InitializeLuaLogFilePath();
        path = g_luaLogFilePath;
    }

    try {
        // Truncate the file by opening and closing it (clear contents)
        ofstream file(path, ios::trunc);
        if (file.is_open()) {
            file.close();
            LogToFile(LogLevel::Debug, "ClearLuaLogFile: truncated " + path);
        } else {
            LogToFile(LogLevel::Error, "ClearLuaLogFile: failed to open " + path);
        }
    } catch (...) {
        LogToFile(LogLevel::Error, "ClearLuaLogFile: unknown exception");
    }
}