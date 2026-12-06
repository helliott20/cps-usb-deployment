@echo off
REM ===========================================================================
REM  CPS - HANDBACK  (prepare a sub-hire laptop to go back)
REM ===========================================================================
REM  Run this before a hired-in laptop leaves.
REM
REM  RIGHT-CLICK THIS FILE AND CHOOSE "RUN AS ADMINISTRATOR".
REM
REM  It removes the CPS accounts, branding, recordings, power settings,
REM  firewall rules and the saved Wi-Fi password.
REM
REM  It does NOT uninstall the software unless you ask it to.
REM
REM  *** COPY ANY RECORDINGS OFF C:\CPS\RECORDINGS FIRST ***
REM ===========================================================================

title CPS Handback

echo.
echo   ============================================
echo    CPS HANDBACK
echo   ============================================
echo.
echo    This removes CPS settings and accounts from
echo    this laptop, ready to return it.
echo.
echo    *** COPY ANY RECORDINGS OFF FIRST ***
echo        C:\CPS\Recordings
echo.

net session >nul 2>&1
if %errorLevel% neq 0 (
    echo   ============================================
    echo    NOT RUNNING AS ADMINISTRATOR
    echo   ============================================
    echo.
    echo    Close this window, then RIGHT-CLICK
    echo    Run-Handback.cmd and choose
    echo    "Run as administrator".
    echo.
    pause
    exit /b 1
)

pause

powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%~dp0Handback-CPS.ps1"

exit /b %errorLevel%
