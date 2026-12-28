@echo off
REM ===========================================================================
REM  CPS LAPTOP SETUP - START HERE
REM ===========================================================================
REM  This is the only file anyone needs to open.
REM
REM  WRITTEN FOR WAREHOUSE STAFF, NOT TECHNICIANS.
REM  If you are editing this, please keep it that way:
REM    - no jargon. "software", not "installers". "set up", not "deploy".
REM      Nobody outside this folder knows what a sub-hire or an answer file is.
REM    - every option says how long it takes and whether it needs internet.
REM    - anything destructive explains what it will do BEFORE asking.
REM    - if something goes wrong, say what to do about it, not just what broke.
REM ===========================================================================

setlocal EnableExtensions EnableDelayedExpansion
title CPS Laptop Setup
cd /d "%~dp0"

REM  %~dp0 does NOT resolve to the script folder inside a "call :label"
REM  subroutine - %0 is the label there. Capture it once, up front.
set "ROOT=%~dp0"

REM --- Finish a self-update ---------------------------------------------------
REM  The updater cannot overwrite this file while it is running: cmd.exe reads
REM  a batch file from disk a line at a time, so replacing it mid-run makes it
REM  execute half of one line and half of another. The updater leaves the new
REM  menu next to this one as "CPS MENU.cmd.new" and it is swapped in here.
REM
REM  This whole IF block is read into memory before any of it runs, which is
REM  what makes replacing the file from inside it safe. Starting the new menu
REM  without "call" hands over to it for good - nothing after this line of the
REM  old file is ever read. The second "exist" test stops an endless restart
REM  if the move failed (a write-protected stick, say).
if exist "%ROOT%CPS MENU.cmd.new" (
  move /y "%ROOT%CPS MENU.cmd.new" "%ROOT%CPS MENU.cmd" >nul 2>&1
  if not exist "%ROOT%CPS MENU.cmd.new" "%ROOT%CPS MENU.cmd" %*
)

REM  A consistent colour scheme, so it looks the same on every machine.
REM  Deliberately NOT resizing with "mode con" - that also shrinks the
REM  scrollback buffer, and the messages below tell people to scroll up when
REM  something fails. Windows Terminal ignores it anyway.
color 0F

REM --- Keep the machinery out of sight --------------------------------------
REM  System\ holds every script. Re-applied on every run because the hidden
REM  attribute does not always survive a copy to a freshly formatted USB stick.
if exist "%~dp0System" attrib +h "%~dp0System" >nul 2>&1
if exist "%~dp0Deploy-CPS.ps1" attrib +h "%~dp0Deploy-CPS.ps1" >nul 2>&1

REM --- Is the machinery actually here? ---------------------------------------
if not exist "%~dp0System\Deploy-CPS.ps1" goto missing

REM --- Are we running as administrator? -------------------------------------
REM  fsutil rather than "net session" - net session reports a false negative
REM  when the Server service is stopped, even for a genuine administrator.
set "ISADMIN=0"
fsutil dirty query %SystemDrive% >nul 2>&1
if not errorlevel 1 set "ISADMIN=1"

REM --- Which version of the scripts is this? ---------------------------------
set "KITVER=unknown"
if exist "%ROOT%System\VERSION" set /p KITVER=<"%ROOT%System\VERSION"

REM --- How much software is on this USB stick? ------------------------------
call :countsoftware

REM --- First time on this stick? ----------------------------------------------
REM  The admin password and the GitHub token are kept out of the scripts (which
REM  live on GitHub) and saved per stick in System\CPS-Local.ps1. Copies of a
REM  stick carry that file with them, so this only appears on a brand new one.
if not exist "%ROOT%System\CPS-Local.ps1" (
  if exist "%ROOT%System\Setup-CPSStick.ps1" (
    cls
    powershell.exe -ExecutionPolicy Bypass -NoProfile -STA -File "%ROOT%System\Setup-CPSStick.ps1" -FirstRun
  )
)

REM --- The stick's own scripts during Windows Setup ----------------------------
REM  The answer file has to call System\Add-CPSWifi.ps1 for Windows Setup to
REM  join this stick's own Wi-Fi networks, and System\Install-CPSEarlyApps.ps1
REM  to install VLC before the first sign-in. An answer file copied in from
REM  anywhere else does not, so add the calls whenever one is missing. findstr
REM  is instant, so PowerShell only starts when there is something to do.
set "CPS_HOOKS_OK=1"
if exist "%~d0\autounattend.xml" (
  findstr /c:"Add-CPSWifi" "%~d0\autounattend.xml" >nul 2>&1 || set "CPS_HOOKS_OK="
  findstr /c:"Install-CPSEarlyApps" "%~d0\autounattend.xml" >nul 2>&1 || set "CPS_HOOKS_OK="
  findstr /c:"Install-CPSSetupDrivers" "%~d0\autounattend.xml" >nul 2>&1 || set "CPS_HOOKS_OK="
)
if not defined CPS_HOOKS_OK if exist "%ROOT%System\Repair-CPSAnswerFile.ps1" (
  powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%ROOT%System\Repair-CPSAnswerFile.ps1"
)
set "CPS_HOOKS_OK="

REM --- Back from a self-update that replaced this menu? ------------------------
REM  Option 3 updates the scripts and then downloads the software. If the update
REM  replaced the menu, the new menu is started with this flag so the download
REM  carries on without asking again.
if /i "%~1"=="--continue-refresh" goto refresh_run


REM ===========================================================================
:menu
cls
echo.
echo   ==========================================================
echo                       CPS LAPTOP SETUP
echo   ==========================================================
echo.
echo     Working from:  %CD%
echo     Scripts:       version !KITVER!
if !SWCOUNT! LSS 5 (
  echo     Software:      NONE FOUND  ^<-- see the note at the bottom
) else (
  echo     Software:      !SWCOUNT! files ready to install
)
if "%ISADMIN%"=="1" (
  echo     Permissions:   Full ^(running as administrator^)
) else (
  echo     Permissions:   Windows will ask before making changes
)
echo.
echo   ----------------------------------------------------------
echo     WORKING ON A LAPTOP
echo   ----------------------------------------------------------
echo.
echo     1   Set a laptop up for a show
echo         Puts the CPS software and settings on it.
echo         About 20 minutes. You choose what goes on.
echo.
echo     2   Clean a laptop before it goes back
echo         Takes the CPS accounts and settings off again.
echo         COPY ANY RECORDINGS OFF FIRST.
echo.
echo     R   Reset a CPS laptop for the next job
echo         Clears the last job's files and recordings and puts
echo         the CPS settings back. Stays signed in to Office,
echo         Dropbox and Chrome. A few minutes.
echo.
echo     D   Check the drivers on an HP or Lenovo laptop
echo         Finds missing or out of date drivers, then asks
echo         before installing them. Fixes sound that only works
echo         after opening the Sound settings. Needs internet.
echo.
echo   ----------------------------------------------------------
echo     UPDATING AND CHECKING THIS USB STICK   ^(office job^)
echo   ----------------------------------------------------------
echo.
echo     3   UPDATE this stick - get the latest everything
echo         Gets the newest CPS scripts, then downloads any
echo         software that has changed. Needs internet.
echo         A few minutes normally, up to an hour if the
echo         stick is empty.
echo.
echo     4   Check this stick is ready to use
echo     5   Check this internet connection works
echo     8   Update just the CPS scripts  ^(under a minute^)
echo     9   Make a NEW stick from this one
echo         Windows, scripts, settings and software, start to
echo         finish. Plug in a 32 GB or bigger stick first.
echo.
echo   ----------------------------------------------------------
echo.
echo     6   Change settings  ^(passwords, Wi-Fi^)
echo     7   Read the instructions
echo.
echo     0   Close this window
echo.
if !SWCOUNT! LSS 5 (
  echo   ----------------------------------------------------------
  echo     NOTE: there is no software on this stick yet, so option 1
  echo     would install almost nothing. Run the UPDATE ^(option 3^)
  echo     first, or find the stick that has the software on it.
  echo   ----------------------------------------------------------
  echo.
)

REM  "choice" takes a single keypress. No typing, no Enter, and no way to
REM  crash the script by entering a stray quote - which "set /p" allowed.
choice /c 123456780R9D /n /m "     What would you like to do?  "

REM  choice returns 255 on an internal error and 0 on Ctrl+C. Neither should
REM  be read as "the user picked option 0" and silently close the window.
if errorlevel 255 goto menu
if errorlevel 12 goto drivers
if errorlevel 11 goto newstick
if errorlevel 10 goto reset
if errorlevel 9 goto end
if errorlevel 8 goto updatescripts
if errorlevel 7 goto guide
if errorlevel 6 goto settings
if errorlevel 5 goto checknet
if errorlevel 4 goto checkusb
if errorlevel 3 goto refresh
if errorlevel 2 goto handback
if errorlevel 1 goto setup
goto menu


REM ===========================================================================
:setup
cls
echo.
echo   ==========================================================
echo     SET A LAPTOP UP FOR A SHOW
echo   ==========================================================
echo.
if !SWCOUNT! LSS 5 (
  echo     STOP - there is no software on this stick.
  echo.
  echo     Only !SWCOUNT! files were found, so this would install
  echo     almost nothing and the laptop would not be ready.
  echo.
  echo     Either:
  echo       - use the USB stick that has the software on it, or
  echo       - go back and choose option 3 to download it.
  echo.
  pause
  goto menu
)
echo     A window will open listing everything that can go on
echo     this laptop - software on the left, settings on the
echo     right.
echo.
echo     Tick what this job needs and press Start.
echo     If you are not sure, leave the ticks as they are.
echo.
echo     It takes about 20 minutes. You can leave it running.
echo.
if "%ISADMIN%"=="0" (
  echo     Windows will ask for permission first. Choose Yes.
  echo.
)
echo   ----------------------------------------------------------
pause
cls
powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%~dp0System\Deploy-CPS.ps1" -Mode SubHire
if errorlevel 1 (
  echo.
  echo   ----------------------------------------------------------
  echo     THAT DID NOT FINISH PROPERLY
  echo   ----------------------------------------------------------
  echo.
  echo     Scroll up to see which part failed.
  echo     There is also a full log at:  C:\CPS\Logs
  echo.
  echo     Do not send this laptop out until it is sorted.
  echo.
  pause
)
goto menu


REM ===========================================================================
:handback
cls
echo.
echo   ==========================================================
echo     CLEAN A LAPTOP BEFORE IT GOES BACK
echo   ==========================================================
echo.
echo     This removes from this laptop:
echo.
echo       - the CPS and Client user accounts
echo       - the CPS wallpaper and lock screen
echo       - the CPS power and update settings
echo       - the CPS Wi-Fi networks and their passwords
echo.
echo     Installed software is left alone unless you say
echo     otherwise when it asks.
echo.
echo   ----------------------------------------------------------
echo     BEFORE YOU CARRY ON
echo   ----------------------------------------------------------
echo.
echo     Copy any recordings off this laptop first. They are in:
echo.
echo         C:\CPS\Recordings
echo.
echo     Once this has run they are gone for good.
echo.
if "%ISADMIN%"=="0" (
  echo     Windows will ask for permission first. Choose Yes.
  echo.
)
echo   ----------------------------------------------------------
echo.
REM  Test for EXACTLY 1 rather than "errorlevel 2 means no".
REM  choice returns 0 if the user presses Ctrl+C, and "if errorlevel 2" is
REM  false for 0 - so a Ctrl+C here would have fallen straight through and
REM  run the clean-up anyway. This guard protects the recordings, so it has
REM  to fail closed: anything that is not a clear Yes cancels.
choice /c YN /n /m "     Have you copied the recordings off?  (Y/N)  "
set "ANSWER=%errorlevel%"
if not "%ANSWER%"=="1" (
  echo.
  echo     No problem - nothing has been changed.
  echo     Copy them off first, then come back to this option.
  echo.
  pause
  goto menu
)
cls
powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%~dp0System\Handback-CPS.ps1"
if errorlevel 1 (
  echo.
  echo   ----------------------------------------------------------
  echo     THAT DID NOT FINISH PROPERLY
  echo   ----------------------------------------------------------
  echo.
  echo     Scroll up to see which part failed.
  echo.
  echo     Do NOT send this laptop back yet - some CPS settings or
  echo     files may still be on it.
  echo.
  pause
)
goto menu


REM ===========================================================================
:drivers
cls
echo.
echo   ==========================================================
echo     CHECK THE DRIVERS ON AN HP OR LENOVO LAPTOP
echo   ==========================================================
echo.
echo     Asks HP or Lenovo which drivers this exact laptop should
echo     have, and shows anything missing or out of date. Nothing is
echo     installed until you say yes.
echo.
echo     Needs internet. The check takes a minute or two;
echo     installing takes 5-20 minutes and may need a restart.
echo.
echo     Not for use while the laptop is running a show.
echo.
if "%ISADMIN%"=="0" (
  echo     Windows will ask for permission first. Choose Yes.
  echo.
)
echo   ----------------------------------------------------------
pause
cls
if not exist "%ROOT%System\Check-CPSDrivers.ps1" (
  echo     The driver check is missing. Run option 8 to update the
  echo     scripts, or tell Harry.
  pause
  goto menu
)
powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%ROOT%System\Check-CPSDrivers.ps1"
if errorlevel 1 (
  echo.
  echo   ----------------------------------------------------------
  echo     THAT DID NOT FINISH PROPERLY
  echo   ----------------------------------------------------------
  echo.
  echo     Scroll up for the red or yellow lines.
  echo     The log is in C:\CPS\Logs  ^(Drivers_ followed by the date^)
  echo.
)
pause
goto menu


REM ===========================================================================
:reset
cls
echo.
echo   ==========================================================
echo     RESET A CPS LAPTOP FOR THE NEXT JOB
echo   ==========================================================
echo.
echo     For a CPS laptop back from a job. In the CPS and Client
echo     accounts this deletes everything in:
echo.
echo       - Desktop ^(shortcuts are kept^), Documents, Downloads,
echo         Pictures, Videos and Music
echo       - C:\CPS\Recordings  ^(it asks first^)
echo       - the recycle bin and the recent files lists
echo.
echo     Then it puts the CPS wallpaper, power settings, OBS
echo     setup, Wi-Fi networks and folders back.
echo.
echo     It does NOT sign out of Office, Dropbox or Chrome, and
echo     never touches Dropbox or OneDrive folders.
echo.
echo     For a HIRE laptop going back, use option 2 instead.
echo.
if "%ISADMIN%"=="0" (
  echo     Windows will ask for permission first. Choose Yes.
  echo.
)
echo   ----------------------------------------------------------
echo.
REM  Exact match, fail closed - see the clean-up section below.
choice /c YN /n /m "     Reset this laptop now?  (Y/N)  "
set "ANSWER=%errorlevel%"
if not "%ANSWER%"=="1" goto menu
cls
if not exist "%ROOT%System\Reset-CPSLaptop.ps1" (
  echo     The reset program is missing. Run option 8 to update the
  echo     scripts, or tell Harry.
  pause
  goto menu
)
powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%ROOT%System\Reset-CPSLaptop.ps1"
if errorlevel 1 (
  echo.
  echo   ----------------------------------------------------------
  echo     SOME OF THAT DID NOT WORK
  echo   ----------------------------------------------------------
  echo.
  echo     Scroll up for the red lines. The log is in C:\CPS\Logs
  echo.
)
pause
goto menu


REM ===========================================================================
:refresh
cls
echo.
echo   ==========================================================
echo     UPDATE THIS STICK - GET THE LATEST SOFTWARE
echo   ==========================================================
echo.
echo     Do this in the office, with this USB stick plugged in
echo     and a decent internet connection.
echo.
echo     How long it takes:
echo       First time      up to an hour  ^(about 6 GB^)
echo       After that      a few minutes
echo.
echo     It first checks GitHub for newer CPS scripts, then only
echo     downloads software that has actually changed, so running
echo     it again is cheap.
echo.
echo     You are working from:
echo         %CD%
echo.
if !SWCOUNT! LSS 5 (
  echo   ----------------------------------------------------------
  echo     There is no software here yet, so this will download
  echo     everything - about 6 GB.
  echo.
  echo     If you expected the software to already be here, you
  echo     are probably in a copy of the folder rather than on
  echo     the USB stick itself. Check the path above.
  echo   ----------------------------------------------------------
  echo.
)
REM  Exact match again - see the note in the clean-up section above.
choice /c YN /n /m "     Start downloading?  (Y/N)  "
set "ANSWER=%errorlevel%"
if not "%ANSWER%"=="1" goto menu
cls
call :updatekit
REM  If the update replaced this menu, hand over to the new one now and let it
REM  carry on with the download. See "Finish a self-update" at the top.
if exist "%ROOT%CPS MENU.cmd.new" (
  move /y "%ROOT%CPS MENU.cmd.new" "%ROOT%CPS MENU.cmd" >nul 2>&1
  if not exist "%ROOT%CPS MENU.cmd.new" "%ROOT%CPS MENU.cmd" --continue-refresh
)

:refresh_run
powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%ROOT%System\Refresh-Installers.ps1"
REM  Keep the result BEFORE recounting. "call :countsoftware" resets the
REM  errorlevel, so testing it afterwards never saw a failed download.
set "REFRESHRESULT=%errorlevel%"
REM Recount, so the figure on the menu reflects what just happened.
call :countsoftware
if not "%REFRESHRESULT%"=="0" (
  echo.
  echo   ----------------------------------------------------------
  echo     SOME DOWNLOADS FAILED
  echo   ----------------------------------------------------------
  echo.
  echo     Scroll up to see which ones. Everything else downloaded
  echo     fine, and anything that failed has kept the version it
  echo     already had.
  echo.
  echo     If several failed, try option 5 to check this internet
  echo     connection.
  echo.
  pause
)
goto menu


REM ===========================================================================
:checkusb
cls
echo.
echo   ==========================================================
echo     CHECK THIS STICK IS READY TO USE
echo   ==========================================================
echo.
echo     Looks for anything that would stop this stick building
echo     a laptop. Takes a few seconds and changes nothing.
echo.
echo   ----------------------------------------------------------
pause
cls
powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%~dp0System\Test-CPSUSB.ps1"
goto menu


REM ===========================================================================
:checknet
cls
echo.
echo   ==========================================================
echo     CHECK THIS INTERNET CONNECTION WORKS
echo   ==========================================================
echo.
echo     Tests whether this network can reach the places the
echo     software is downloaded from. Useful if option 3 fails.
echo.
echo     Changes nothing. Takes under a minute.
echo.
echo   ----------------------------------------------------------
pause
cls
powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%~dp0System\Test-CPSNetwork.ps1"
goto menu


REM ===========================================================================
REM  Settings live in System\CPS-Local.ps1, which belongs to this stick and is
REM  never replaced by an update. CPS-Config.ps1 holds the defaults and IS
REM  replaced by every update, so nobody is sent to edit it any more.
:settings
cls
if not exist "%ROOT%System\Setup-CPSStick.ps1" (
  echo.
  echo     The settings program is missing from this stick.
  echo     Run option 8 to update the scripts, or tell Harry.
  echo.
  pause
  goto menu
)
powershell.exe -ExecutionPolicy Bypass -NoProfile -STA -File "%ROOT%System\Setup-CPSStick.ps1"
goto menu


REM ===========================================================================
:updatescripts
cls
echo.
echo   ==========================================================
echo     UPDATE JUST THE CPS SCRIPTS
echo   ==========================================================
echo.
echo     Checks GitHub for a newer version of the menu and
echo     scripts and installs it. The software on the stick is
echo     not touched. Needs internet. Under a minute.
echo.
echo   ----------------------------------------------------------
pause
cls
call :updatekit
pause
REM  If the menu itself changed, restart into the new one.
if exist "%ROOT%CPS MENU.cmd.new" (
  move /y "%ROOT%CPS MENU.cmd.new" "%ROOT%CPS MENU.cmd" >nul 2>&1
  if not exist "%ROOT%CPS MENU.cmd.new" "%ROOT%CPS MENU.cmd"
)
goto menu


REM ===========================================================================
:newstick
cls
echo.
echo   ==========================================================
echo     MAKE A NEW STICK FROM THIS ONE
echo   ==========================================================
echo.
echo     Sets up another USB stick from start to finish:
echo       - the Windows 11 installer ^(from an ISO on this PC,
echo         or downloaded from Microsoft^)
echo       - the latest CPS scripts
echo       - this stick's settings and answer file
echo       - the software, copied from this stick, then updated
echo       - the check ^(option 4^)
echo.
echo     You choose the new stick from a list, and nothing is
echo     wiped until you type ERASE. A stick that already has
echo     Windows on it can keep it.
echo.
echo     Needs a 32 GB or bigger stick and internet. Windows
echo     will ask for administrator permission.
echo.
echo   ----------------------------------------------------------
choice /c YN /n /m "     Carry on?  (Y/N)  "
if not "%errorlevel%"=="1" goto menu
if not exist "%ROOT%System\New-CPSStick.ps1" (
  echo.
  echo     This stick's scripts are too old for this. Run option 8
  echo     first, then try again.
  echo.
  pause
  goto menu
)
powershell.exe -ExecutionPolicy Bypass -NoProfile -STA -File "%ROOT%System\New-CPSStick.ps1"
goto menu


REM ===========================================================================
:guide
cls
echo.
echo   Opening the instructions in Notepad.
echo.
timeout /t 2 >nul
if not exist "%ROOT%README.md" (
  echo     The instructions file is missing from this stick.
  echo.
  pause
  goto menu
)
start "" notepad.exe "%ROOT%README.md"
goto menu


REM ===========================================================================
:missing
cls
color 0C
echo.
echo   ==========================================================
echo     SOMETHING IS MISSING
echo   ==========================================================
echo.
echo     The System folder is not here, so nothing can run.
echo.
echo     It should be at:
echo         %~dp0System\
echo.
echo   ----------------------------------------------------------
echo     THE USUAL CAUSE
echo   ----------------------------------------------------------
echo.
echo     That folder is hidden. If this folder was copied with
echo     hidden items switched off in File Explorer, the System
echo     folder was quietly left behind.
echo.
echo     To fix it:
echo.
echo       1. Open File Explorer
echo       2. Click View, then Show, then tick Hidden items
echo       3. Copy the whole CPS Unattended folder again
echo.
echo   ----------------------------------------------------------
echo.
pause
color 07
exit /b 1


REM ===========================================================================
REM  Fetch the latest scripts from GitHub. Never fatal: if it cannot update,
REM  it says why and the stick carries on with the scripts it already has.
REM ===========================================================================
:updatekit
if not exist "%ROOT%System\Update-CPSKit.ps1" goto :eof
powershell.exe -ExecutionPolicy Bypass -NoProfile -File "%ROOT%System\Update-CPSKit.ps1"
if errorlevel 1 (
  echo     Carrying on with the scripts already on this stick.
  echo.
  timeout /t 5 >nul
)
REM  The version shown on the menu may have changed.
if exist "%ROOT%System\VERSION" set /p KITVER=<"%ROOT%System\VERSION"
goto :eof


REM ===========================================================================
REM  Count the files under Software\. Called at startup and again after a
REM  download, so the figure on the menu is always current.
REM ===========================================================================
:countsoftware
set "SWCOUNT=0"
if exist "%ROOT%Software\" (
  for /f %%A in ('dir /b /s /a-d "%ROOT%Software" 2^>nul ^| find /c /v ""') do set "SWCOUNT=%%A"
)
goto :eof


REM ===========================================================================
:end
color 07
endlocal
exit /b 0
