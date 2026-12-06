@echo off
REM ===========================================================================
REM  CPS - MAKE A NEW USB STICK
REM ===========================================================================
REM  Double-click this to set up a new CPS USB stick from start to finish:
REM  the Windows 11 installer, the CPS scripts, the settings and answer file,
REM  the software and the check. It asks for administrator rights.
REM
REM  Works from the root of an existing CPS stick (it copies that stick's
REM  settings and installers to the new one) or from the unzipped release on
REM  any Windows PC.
REM
REM  The work is done by CPS Unattended\System\New-CPSStick.ps1.
REM ===========================================================================

setlocal EnableExtensions

set "SCRIPT=%~dp0CPS Unattended\System\New-CPSStick.ps1"
if not exist "%SCRIPT%" set "SCRIPT=%~dp0System\New-CPSStick.ps1"

if not exist "%SCRIPT%" (
  echo.
  echo   Cannot find New-CPSStick.ps1 next to this file.
  echo.
  echo   Keep this file next to the CPS Unattended folder, and copy that
  echo   folder with View ^> Show ^> Hidden items turned on in File Explorer
  echo   so its hidden System folder comes too.
  echo.
  pause
  exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%SCRIPT%" %*
exit /b %errorlevel%
