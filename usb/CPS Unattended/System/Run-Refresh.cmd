@echo off
REM ===========================================================================
REM  CPS - REFRESH THE INSTALLERS ON THIS USB  (STAGE 1)
REM ===========================================================================
REM  Run this in the office, with internet, every couple of months or before
REM  a big job.
REM
REM  It downloads the current version of every application into Software\,
REM  so the USB can then build a laptop with no internet at all.
REM
REM  Takes 20-40 minutes the first time because of the 4GB Office payload,
REM  and much less after that.
REM ===========================================================================

title CPS Installer Refresh

echo.
echo   ============================================
echo    CPS INSTALLER REFRESH
echo   ============================================
echo.
echo    This downloads the latest version of every
echo    application onto this USB stick.
echo.
echo    Make sure you have a decent internet
echo    connection. This can take 20-40 minutes.
echo.
pause

powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%~dp0Refresh-Installers.ps1"

exit /b %errorLevel%
