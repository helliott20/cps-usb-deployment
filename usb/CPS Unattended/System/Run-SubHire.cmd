@echo off
REM ===========================================================================
REM  CPS - SUB-HIRE LAPTOP SETUP
REM ===========================================================================
REM  Use this on a laptop that has come in from an external hire company.
REM
REM  RIGHT-CLICK THIS FILE AND CHOOSE "RUN AS ADMINISTRATOR".
REM
REM  It opens the picker so you can tick exactly what that particular laptop
REM  needs, then installs it and applies the CPS settings.
REM ===========================================================================

title CPS Sub-Hire Setup

echo.
echo   Starting CPS sub-hire setup...
echo.

REM Check we are running elevated. Without this the script gets halfway
REM through and then starts failing in confusing ways.
net session >nul 2>&1
if %errorLevel% neq 0 (
    echo   ============================================
    echo    NOT RUNNING AS ADMINISTRATOR
    echo   ============================================
    echo.
    echo    Close this window, then RIGHT-CLICK
    echo    Run-SubHire.cmd and choose
    echo    "Run as administrator".
    echo.
    pause
    exit /b 1
)

powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%~dp0Deploy-CPS.ps1" -Mode SubHire

exit /b %errorLevel%
