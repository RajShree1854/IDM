@echo off
setlocal EnableExtensions
title IDM Clean Update

:: ===========================================================================
::  IDM Clean Update
::  One-click entry point for a new or existing IDM installation.
::
::  * If IDM is missing, it installs a verified official build first.
::  * If IDM is installed but not registered, it runs the full activation.
::  * If IDM is already registered, it goes straight to the About window.
::  * The About window's "Check for Updates" button is replaced, for that
::    window only, with one that opens the full status/update flow.
::
::  No background process. No scheduled task. IDMan.exe is never edited here.
:: ===========================================================================

set "SCRIPT_DIR=%~dp0"
set "ACTIVATOR=%SCRIPT_DIR%IDM_Clean_Activate.ps1"
set "ABOUT=%SCRIPT_DIR%IDM_Clean_About.ps1"

if not exist "%ACTIVATOR%" goto :missing
if not exist "%ABOUT%" goto :missing

set "PSEXE="
for %%P in (powershell.exe) do if not defined PSEXE set "PSEXE=%%~$PATH:P"
if not defined PSEXE goto :nops

echo.
echo   IDM Clean Update
echo   ============================================================
echo.

set "STATUS_FILE=%TEMP%\idm_clean_status_%RANDOM%%RANDOM%.txt"
echo   Checking the current IDM state ...
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%ACTIVATOR%" -Mode status > "%STATUS_FILE%" 2>&1
set "RC=%ERRORLEVEL%"
if exist "%STATUS_FILE%" del /f /q "%STATUS_FILE%" >nul 2>&1

if "%RC%"=="0" (
    echo   IDM is registered and the patch is intact.
    goto :about
)

echo.
echo   IDM is missing, not registered, or the patch is not intact.
echo   Starting the full install / activate check ...
echo.
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%ACTIVATOR%" -Mode activate
set "RC=%ERRORLEVEL%"
if not "%RC%"=="0" goto :failed

echo.
echo   Re-checking the result ...
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%ACTIVATOR%" -Mode status > "%STATUS_FILE%" 2>&1
set "RC=%ERRORLEVEL%"
if exist "%STATUS_FILE%" del /f /q "%STATUS_FILE%" >nul 2>&1
if not "%RC%"=="0" goto :notready

:about
echo   Opening IDM's About window ...
start "" "%PSEXE%" -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%ABOUT%"
if errorlevel 1 (
    echo.
    echo   ERROR: could not start the About helper.
    echo   Run IDM_Clean_About.ps1 directly to see the error.
    echo.
    pause
    exit /b 1
)
exit /b 0

:failed
echo.
echo   ------------------------------------------------------------
echo    Activation did not finish (exit code %RC%).
echo    Read the messages above. Nothing else will be changed.
echo   ------------------------------------------------------------
echo.
pause
exit /b %RC%

:notready
echo.
echo   ------------------------------------------------------------
echo    IDM is still not fully registered.
echo    Nothing else will be changed. Read the messages above,
echo    or run IDM_Clean_Activate.cmd directly for the full log.
echo   ------------------------------------------------------------
echo.
pause
exit /b 1

:missing
echo.
echo   ERROR: the IDM Clean files are missing.
echo   Expected both of these in the same folder as this batch:
echo     IDM_Clean_Activate.ps1
echo     IDM_Clean_About.ps1
echo.
pause
exit /b 1

:nops
echo.
echo   ERROR: Windows PowerShell was not found.
echo   This needs Windows PowerShell 5.1 or newer.
echo.
pause
exit /b 1
