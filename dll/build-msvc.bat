@echo off
REM Direct MSVC build for BIStranslate.dll (no CMake needed).
REM
REM The CMake path in build.bat uses the "Visual Studio 17 2022" generator,
REM which fails with "No CMAKE_C_COMPILER could be found" on machines where
REM the generator cannot probe the toolchain. This script calls cl.exe
REM directly, which is also the fastest way to check that the code compiles.
REM
REM WoW 1.12 is a 32-bit client, so the build MUST be x86 (vcvars32).

setlocal enableextensions
set "SRC_DIR=%~dp0"
set "SRC_DIR=%SRC_DIR:~0,-1%"
set "OUT_DIR="
set "VCVARS="

REM ---- path guards -------------------------------------------------------
REM Every path below is derived from %~dp0. Refuse to build or delete
REM anything unless we can prove we are inside the BIStranslate dll directory.
if not defined SRC_DIR goto :bad_path
if "%SRC_DIR:~1,1%"==":" if "%SRC_DIR:~2%"=="" goto :bad_path
if not exist "%SRC_DIR%\src\translator_core.cpp" goto :bad_path

for %%I in ("%SRC_DIR%\..\dist") do set "OUT_DIR=%%~fI"
if not defined OUT_DIR goto :bad_path
if "%OUT_DIR:~1,1%"==":" if "%OUT_DIR:~2%"=="" goto :bad_path

REM ---- toolchain --------------------------------------------------------
REM ProgramFiles(x86) contains parentheses, which terminate an IF block
REM early, so expand it into a plain variable before using it.
set "PF=%ProgramFiles%"
set "PF86=%ProgramFiles(x86)%"

where cl >nul 2>&1
if not errorlevel 1 goto :have_cl

if defined PF if exist "%PF%\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars32.bat" set "VCVARS=%PF%\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars32.bat"
if not defined VCVARS if defined PF if exist "%PF%\Microsoft Visual Studio\2022\Professional\VC\Auxiliary\Build\vcvars32.bat" set "VCVARS=%PF%\Microsoft Visual Studio\2022\Professional\VC\Auxiliary\Build\vcvars32.bat"
if not defined VCVARS if defined PF if exist "%PF%\Microsoft Visual Studio\2022\Enterprise\VC\Auxiliary\Build\vcvars32.bat" set "VCVARS=%PF%\Microsoft Visual Studio\2022\Enterprise\VC\Auxiliary\Build\vcvars32.bat"
if not defined VCVARS if defined PF86 if exist "%PF86%\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars32.bat" set "VCVARS=%PF86%\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars32.bat"

if not defined VCVARS goto :no_vcvars

call "%VCVARS%" >nul
if errorlevel 1 goto :no_vcvars

:have_cl
if not exist "%OUT_DIR%" mkdir "%OUT_DIR%"
if not exist "%OUT_DIR%" goto :build_failed

pushd "%SRC_DIR%"
echo Building BIStranslate.dll (x86 Release)...

cl /nologo /EHsc /std:c++17 /O2 /DNDEBUG /DMINHOOK_AVAILABLE /I include /I third_party /I src src\dllmain.cpp src\lua_interface.cpp src\translator_core.cpp src\volc_mt.cpp src\logging.cpp src\utils.cpp /link /DLL /DEF:src\BIStranslate.def /OUT:"%OUT_DIR%\BIStranslate.dll" winhttp.lib kernel32.lib user32.lib shell32.lib third_party\MinHook.x86.lib

set "BUILD_EXIT=%ERRORLEVEL%"
popd

REM Clean intermediates. Both targets were validated above (non-empty, not a
REM drive root, and rooted in a directory that actually holds this project).
del /q "%SRC_DIR%\*.obj" >nul 2>&1
del /q "%OUT_DIR%\*.exp" >nul 2>&1
del /q "%OUT_DIR%\*.lib" >nul 2>&1

if not "%BUILD_EXIT%"=="0" goto :build_failed

echo.
echo Build successful: %OUT_DIR%\BIStranslate.dll
echo Install: copy the DLL next to WoW.exe, list it in dlls.txt,
echo          then copy Interface\AddOns\BIStranslate into the client.
endlocal
exit /b 0

:build_failed
echo ERROR: build failed. See the compiler output above.
endlocal
exit /b 1

:no_vcvars
echo ERROR: vcvars32.bat not found. Install Visual Studio 2022 with the C++ workload,
echo        or run this script from a Developer Command Prompt.
endlocal
exit /b 1

:bad_path
echo ERROR: cannot resolve the project directory; run this script from the dll folder.
endlocal
exit /b 1