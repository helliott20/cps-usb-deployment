@echo off
REM ===========================================================================
REM  CPS - LAUNCHER
REM ===========================================================================
REM  Copy this file to the ROOT of the USB stick, alongside sources\ and
REM  autounattend.xml. It just opens the menu inside the CPS Unattended folder.
REM
REM  Why a .cmd and not a .lnk shortcut:
REM  A Windows shortcut stores an absolute path like E:\CPS Unattended\...
REM  USB sticks get a different drive letter on almost every machine they are
REM  plugged into, so the shortcut breaks the first time it matters. %~dp0 is
REM  "the folder this file is in", whatever letter that turns out to be, so
REM  this works everywhere.
REM ===========================================================================

setlocal EnableExtensions

set "MENU=%~dp0CPS Unattended\CPS MENU.cmd"

if exist "%MENU%" (
  start "" "%MENU%"
  exit /b 0
)

REM Not in the usual place - try the two other layouts the kit supports.
if exist "%~dp0CPS\CPS MENU.cmd" (
  start "" "%~dp0CPS\CPS MENU.cmd"
  exit /b 0
)
if exist "%~dp0CPS MENU.cmd" (
  start "" "%~dp0CPS MENU.cmd"
  exit /b 0
)

cls
echo.
echo   ================================================
echo    CANNOT FIND THE CPS MENU
echo   ================================================
echo.
echo    Looked for:
echo      %MENU%
echo.
echo    Expected layout on the USB stick:
echo.
echo      (root)
echo        autounattend.xml
echo        Start CPS.cmd          ^<- this file
echo        sources\
echo        CPS Unattended\
echo          CPS MENU.cmd
echo.
echo    If the CPS Unattended folder is there but this
echo    still fails, it was probably copied without its
echo    hidden System folder. In File Explorer turn on
echo    View ^> Show ^> Hidden items and copy it again.
echo.
pause
exit /b 1
