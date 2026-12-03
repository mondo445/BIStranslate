// logging.cpp - Logging system for BIStranslator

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

        // Fallback: if GetDllPath fails (rare), use current working directory
        if (dllPath.empty()) {
            string fallback = GetCurrentTimestamp();
            // Try to get current directory via GetModuleFileNameW of the main app
            wchar_t exePath[MAX_PATH];
            if (GetModuleFileNameW(NULL, exePath, MAX_PATH) > 0) {
                size_t lastSlash = wstring(exePath).find_last_of(L"\\/");
                if (lastSlash != wstring::npos) {
                    wchar_t dir[MAX_PATH];
                    wmemcpy(dir, exePath, lastSlash);
                    dir[lastSlash] = L'\0';
                    int size = WideCharToMultiByte(CP_UTF8, 0, dir, lastSlash, nullptr, 0, nullptr, nullptr);
                    if (size > 0) {
                        string dirUtf8(size, '\0');
                        WideCharToMultiByte(CP_UTF8, 0, dir, lastSlash, &dirUtf8[0], size, nullptr, nullptr);
                        g_logFilePath = dirUtf8 + "/BIS_dll_debug.log";
                        g_loggingInitialized = true;
                        return true;
                    }
                }
            }
            // Ultimate fallback: try to write to temp dir
            char tempPath[MAX_PATH];
            if (GetTempPathA(MAX_PATH, tempPath)) {
                g_logFilePath = string(tempPath) + "BIS_dll_debug.log";
            } else {
                g_logFilePath = "./BIS_dll_debug.log";
            }
            g_loggingInitialized = true;
            return true;
        }

        // Extract directory from DLL path
        size_t lastSlash = dllPath.find_last_of("\\/");
        string dllDir = dllPath.substr(0, lastSlash);

        // Create log file path
        g_logFilePath = dllDir + "/BIS_dll_debug.log";

        // Test if we can write to the log file
        ofstream testFile(g_logFilePath, ios::app);
        if (!testFile.is_open()) {
            return false;
        }

        // Write initialization message
        testFile << "\n" << string(60, '=') << "\n";
        testFile << "BIStranslator v1.12.1-Build1 initialized at " << GetCurrentTimestamp() << "\n";
        testFile << string(60, '=') << "\n";
        testFile.close();

        g_loggingInitialized = true;
        return true;

    } catch (...) {
        return false;
    }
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
            logFile << "[" << GetCurrentTimestamp() << "] [INFO] BIS cleanup complete\n";
            logFile << string(60, '=') << "\n\n";
            logFile.close();
        }
    } catch (...) {
        // Ignore errors during cleanup
    }

    g_loggingInitialized = false;
}

bool IsLoggingInitialized() {
    lock_guard<recursive_mutex> lock(g_logMutex);
    return g_loggingInitialized;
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

// Separate log file for Lua-side debug messages (BIS_translate_debug.log)
static string g_luaLogFilePath = "";

void InitializeLuaLogFilePath() {
    try {
        string dllPath = GetDllPath();
        if (dllPath.empty()) {
            g_luaLogFilePath = "./BIS_translate_debug.log";
        } else {
            size_t lastSlash = dllPath.find_last_of("\\/");
            string dllDir = dllPath.substr(0, lastSlash);
            g_luaLogFilePath = dllDir + "/BIS_translate_debug.log";
        }
    } catch (...) {
        g_luaLogFilePath = "./BIS_translate_debug.log";
    }
}

void LogLuaMessage(const string& message) {
    if (!g_loggingInitialized) {
        LogToFile(LogLevel::Debug, "LogLuaMessage skipped: main logging not initialized");
        return;
    }

    if (g_luaLogFilePath.empty()) {
        InitializeLuaLogFilePath();
    }

    LogToFile(LogLevel::Debug, "LogLuaMessage: path=" + g_luaLogFilePath + " msg=" + message);

    lock_guard<recursive_mutex> lock(g_logMutex);

    try {
        ofstream logFile(g_luaLogFilePath, ios::app);
        if (!logFile.is_open()) {
            LogToFile(LogLevel::Error, "LogLuaMessage: failed to open " + g_luaLogFilePath);
            return;
        }

        logFile << "[" << GetCurrentTimestamp() << "] [LUA-DEBUG] " << message << "\n";
        logFile.close();

        LogToFile(LogLevel::Debug, "LogLuaMessage: successfully wrote to " + g_luaLogFilePath);

    } catch (const exception& e) {
        LogToFile(LogLevel::Error, string("LogLuaMessage exception: ") + e.what());
    } catch (...) {
        LogToFile(LogLevel::Error, "LogLuaMessage: unknown exception");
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
