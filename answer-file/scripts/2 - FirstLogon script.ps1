# =============================================================================
#  CPS - FIRST LOGON SCRIPT
# =============================================================================
#  PASTE THIS INTO:  schneegans.de  ->  Scripts  ->  "FirstLogon scripts"
#  SCRIPT TYPE:      ps1
#
#  This is the one that actually installs your software.
#
#  It hunts through every drive on the machine looking for Deploy-CPS.ps1,
#  which will be on the USB stick you just installed Windows from, and runs it.
#
#  Because it searches rather than assuming a drive letter, it does not matter
#  whether the USB comes up as D:, E: or anything else - and it works just the
#  same if you copy the CPS folder onto a second stick or an external drive.
#
#  If it cannot find the USB (someone unplugged it during setup), it says so
#  clearly and leaves a note on the desktop rather than failing silently.
# =============================================================================

$ErrorActionPreference = 'Continue'

& {
    Write-Host ''
    Write-Host '  Looking for the CPS deployment USB...' -ForegroundColor 'Cyan'

    # -------------------------------------------------------------------------
    # Find Deploy-CPS.ps1 on any attached drive.
    #
    # Checked in order:
    #   1. \CPS Unattended\Deploy-CPS.ps1   (the normal layout)
    #   2. \CPS\Deploy-CPS.ps1              (if you shorten the folder name)
    #   3. \Deploy-CPS.ps1                  (scripts at the root of the stick)
    # -------------------------------------------------------------------------
    $deployScript = $null

    $drives = Get-PSDrive -PSProvider 'FileSystem' -ErrorAction 'SilentlyContinue' |
              Where-Object { $_.Root -match '^[A-Z]:\\$' }

    foreach ( $drive in $drives ) {
        $candidates = @(
            ( Join-Path $drive.Root 'CPS Unattended\Deploy-CPS.ps1' )
            ( Join-Path $drive.Root 'CPS\Deploy-CPS.ps1' )
            ( Join-Path $drive.Root 'Deploy-CPS.ps1' )
        )
        foreach ( $candidate in $candidates ) {
            if ( Test-Path -LiteralPath $candidate ) {
                $deployScript = $candidate
                break
            }
        }
        if ( $deployScript ) { break }
    }

    # -------------------------------------------------------------------------
    # Nothing found - leave a clear note rather than failing quietly.
    # -------------------------------------------------------------------------
    if ( -not $deployScript ) {
        Write-Host ''
        Write-Host '  ============================================' -ForegroundColor 'Red'
        Write-Host '   COULD NOT FIND THE CPS DEPLOYMENT USB' -ForegroundColor 'Red'
        Write-Host '  ============================================' -ForegroundColor 'Red'
        Write-Host ''
        Write-Host '   Windows is installed and configured, but no software' -ForegroundColor 'Yellow'
        Write-Host '   has been installed.' -ForegroundColor 'Yellow'
        Write-Host ''
        Write-Host '   Plug the CPS USB stick back in and run:' -ForegroundColor 'White'
        Write-Host '     CPS MENU.cmd  ->  option 1' -ForegroundColor 'Cyan'
        Write-Host ''

        $note = @(
            'CPS DEPLOYMENT DID NOT RUN'
            ''
            'Windows was installed and configured correctly, but the CPS USB'
            'stick could not be found when the machine first started, so no'
            'software was installed.'
            ''
            'TO FIX:'
            '  1. Plug the CPS USB stick in'
            '  2. Open the CPS Unattended folder on it'
            '  3. Double-click CPS MENU.cmd and choose option 1'
            '  4. Tick what you want and press Start'
            ''
            'You can delete this file afterwards.'
        )
        $note | Out-File -FilePath 'C:\Users\Public\Desktop\SOFTWARE NOT INSTALLED - READ ME.txt' `
                         -Encoding 'UTF8' -Force -ErrorAction 'SilentlyContinue'

        Start-Sleep -Seconds 30
        return
    }

    # -------------------------------------------------------------------------
    # Found it. Run the deployment.
    # -------------------------------------------------------------------------
    Write-Host "  Found it: $deployScript" -ForegroundColor 'Green'
    Write-Host ''

    # Note where the USB was, so anything later can find it again.
    ( Split-Path -Parent $deployScript ) |
        Out-File -FilePath 'C:\CPS\deploy-source.txt' -Encoding 'UTF8' -Force -ErrorAction 'SilentlyContinue'

    # -Mode Build tells the script this is a fresh CPS machine, so it uses the
    # full build defaults and obeys the ZeroTouch setting in CPS-Config.ps1.
    & powershell.exe -ExecutionPolicy 'Bypass' -NoProfile -File $deployScript -Mode 'Build'

} *>&1 | Out-String -Width 1KB -Stream >> 'C:\CPS\Logs\CPS-FirstLogon.log'
