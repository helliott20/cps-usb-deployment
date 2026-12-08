# =============================================================================
#  CPS - SYSTEM SCRIPT
# =============================================================================
#  PASTE THIS INTO:  schneegans.de  ->  Scripts  ->  "System scripts"
#  SCRIPT TYPE:      ps1
#
#  Runs early, in the system context, before any user account exists.
#
#  Its main job is to make the machine safe if everything else goes wrong:
#  power settings are applied here so that even if the software deployment
#  fails later, you are not left with a laptop that goes to sleep mid-show.
#
#  It also installs Chrome and sets it as the default browser. That looks like
#  it belongs in the deployment script with all the other software, and it
#  would - except that it cannot work there. See the long note in the Chrome
#  section below before moving it.
#
#  Everything else happens in the FirstLogon script.
#
#  NOTHING IN HERE MAY HANG. This runs during Windows Setup, before there is
#  any user or any way to intervene. A blocked process here is a laptop stuck
#  on a "Getting ready" screen forever. Every external call that could
#  conceivably block has a timeout.
# =============================================================================

$ErrorActionPreference = 'Continue'

& {
    # -------------------------------------------------------------------------
    # Never sleep, never blank the screen, never spin down disks.
    # 0 means "never" for all of these.
    # -------------------------------------------------------------------------
    foreach ( $setting in @(
        'monitor-timeout-ac', 'monitor-timeout-dc',
        'standby-timeout-ac', 'standby-timeout-dc',
        'hibernate-timeout-ac', 'hibernate-timeout-dc',
        'disk-timeout-ac', 'disk-timeout-dc'
    ) ) {
        powercfg.exe /change $setting 0
    }

    # -------------------------------------------------------------------------
    # Closing the lid does nothing. On a rack shelf or under a desk this stops
    # someone accidentally killing a running show.
    # -------------------------------------------------------------------------
    $subButtons = '4f971e89-eebd-4455-a8de-9e59040e7347'
    $lidAction  = '5ca83367-6e45-459f-a27b-476b1d01c936'
    powercfg.exe /setacvalueindex SCHEME_CURRENT $subButtons $lidAction 0
    powercfg.exe /setdcvalueindex SCHEME_CURRENT $subButtons $lidAction 0

    # -------------------------------------------------------------------------
    # USB selective suspend off. This is the setting that stops USB audio
    # interfaces and capture cards dropping out during long sessions.
    # -------------------------------------------------------------------------
    $subUsb  = '2a737441-1930-4402-8d77-b2bebba308a3'
    $usbSusp = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
    powercfg.exe /setacvalueindex SCHEME_CURRENT $subUsb $usbSusp 0
    powercfg.exe /setdcvalueindex SCHEME_CURRENT $subUsb $usbSusp 0

    powercfg.exe /setactive SCHEME_CURRENT

    # -------------------------------------------------------------------------
    # Hibernation off. Frees several GB and stops the machine doing anything
    # clever when the battery gets low.
    # -------------------------------------------------------------------------
    powercfg.exe /hibernate off

    # -------------------------------------------------------------------------
    # Fast startup off. Fast startup makes "shut down" a partial hibernate,
    # which leaves AV drivers in an odd state after a restart.
    # -------------------------------------------------------------------------
    reg.exe add "HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power" /v HiberbootEnabled /t REG_DWORD /d 0 /f

    # -------------------------------------------------------------------------
    # Windows Update may download and install, but must never restart on its
    # own. This is the single most valuable setting on a show machine.
    # -------------------------------------------------------------------------
    reg.exe add "HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU" /v NoAutoRebootWithLoggedOnUsers /t REG_DWORD /d 1 /f
    reg.exe add "HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU" /v AUOptions /t REG_DWORD /d 3 /f
    reg.exe add "HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate" /v SetAutoRestartNotificationDisable /t REG_DWORD /d 1 /f

    # -------------------------------------------------------------------------
    # Create the CPS folder structure now, so logs have somewhere to go.
    # -------------------------------------------------------------------------
    foreach ( $folder in @( 'C:\CPS', 'C:\CPS\Recordings', 'C:\CPS\Logs' ) ) {
        New-Item -Path $folder -ItemType 'Directory' -Force -ErrorAction 'SilentlyContinue' | Out-Null
    }

    # Let non-admin accounts (the Client account) write recordings.
    icacls.exe 'C:\CPS' /grant '*S-1-5-32-545:(OI)(CI)M' /T /C

    # -------------------------------------------------------------------------
    # CHROME, AND MAKING IT THE DEFAULT BROWSER
    # -------------------------------------------------------------------------
    # WHY THIS IS HERE AND NOT IN THE DEPLOYMENT SCRIPT
    #
    # Windows will not let you set the default browser by script. Since
    # February 2024 a kernel driver, UCPD.sys, blocks writes to the UserChoice
    # keys for http/https, and the value is validated by a hash containing
    # machine-specific entropy that cannot be precomputed.
    #
    # The single supported route is an OEM default-associations XML, imported
    # with DISM. Windows applies it to a user AT THAT USER'S FIRST LOGON, and
    # only if the target application is ALREADY INSTALLED at that moment -
    # otherwise the ProgId resolves to nothing and the entry is discarded in
    # silence.
    #
    # This script runs in the specialize pass, before either the CPS or the
    # Client profile exists. Installing Chrome here, and importing the XML
    # here, is therefore the ONLY ordering in which BOTH accounts end up with
    # Chrome as their default. Do it at first logon instead and the CPS
    # account - which is already logged in by then - keeps Edge forever.
    #
    # The deployment script installs Chrome too. It detects this copy and
    # skips it, so there is no double install.
    # -------------------------------------------------------------------------

    # Find the CPS folder. Same approach as the FirstLogon script: search every
    # drive rather than assume a letter, because the USB is not always D:.
    #
    # Both the Chrome MSI and the associations XML are located in the same pass.
    # They are found INDEPENDENTLY of each other on purpose: if only one of them
    # turns up, we still want to do whatever half of the job is possible, and we
    # want the log to say which piece was missing.
    $chromeMsi = $null
    $assoc     = $null
    $wifi      = $null

    foreach ( $drive in ( Get-PSDrive -PSProvider 'FileSystem' -ErrorAction 'SilentlyContinue' |
                          Where-Object { $_.Root -match '^[A-Z]:\\$' } ) ) {
        foreach ( $folder in @( 'CPS Unattended', 'CPS', '' ) ) {

            $cpsFolder = Join-Path $drive.Root $folder

            if ( -not $assoc ) {
                $candidate = Join-Path $cpsFolder 'System\CPS-DefaultApps.xml'
                if ( Test-Path -LiteralPath $candidate ) { $assoc = $candidate }
            }

            if ( -not $wifi ) {
                $candidate = Join-Path $cpsFolder 'System\Add-CPSWifi.ps1'
                if ( Test-Path -LiteralPath $candidate ) { $wifi = $candidate }
            }

            if ( -not $chromeMsi ) {
                $sw = Join-Path $cpsFolder 'Software'
                if ( Test-Path -LiteralPath $sw ) {
                    # Look in Installers\ first. Recursing the whole Software
                    # tree means walking the multi-GB Office payload off a USB
                    # stick, which is slow at a point in setup where nothing can
                    # report progress.
                    foreach ( $where in @( ( Join-Path $sw 'Installers' ), $sw ) ) {
                        if ( -not ( Test-Path -LiteralPath $where ) ) { continue }
                        $hit = Get-ChildItem -LiteralPath $where -Filter '*hrome*nterprise*.msi' `
                                             -File -Recurse -ErrorAction 'SilentlyContinue' |
                               Select-Object -First 1
                        if ( $hit ) { $chromeMsi = $hit.FullName; break }
                    }
                }
            }

            if ( $chromeMsi -and $assoc ) { break }
        }
        if ( $chromeMsi -and $assoc ) { break }
    }

    # -------------------------------------------------------------------------
    # THE STICK'S OWN WI-FI NETWORKS
    # -------------------------------------------------------------------------
    # The answer file holds one Wi-Fi network. The rest are in the stick's
    # settings (menu option 6). Adding them here, in the specialize pass,
    # means Windows Setup joins one before its "connect you to a network"
    # screen. The script never hangs and logs to C:\CPS\Logs\CPS-SetupWifi.log.
    if ( -not $wifi ) {
        Write-Host 'Add-CPSWifi.ps1 not found on any drive - only the answer file''s own Wi-Fi network is set up.'
    } else {
        Write-Host "Adding the stick's Wi-Fi networks: $wifi"
        $wproc = Start-Process -FilePath 'powershell.exe' `
                               -ArgumentList @( '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$wifi`"" ) `
                               -PassThru -NoNewWindow -ErrorAction 'SilentlyContinue'
        if ( $wproc -and -not $wproc.WaitForExit( 5 * 60 * 1000 ) ) {
            Write-Host 'Wi-Fi script exceeded 5 minutes - killing it and carrying on.'
            try { $wproc.Kill() } catch { }
        }
    }

    if ( -not $chromeMsi ) {
        Write-Host 'Chrome installer not found on any drive - skipping. The deployment script will install it at first logon, but Edge will remain the default browser.'
    } else {
        Write-Host "Installing Chrome early so it can be made the default: $chromeMsi"

        # Start-Process -Wait has no timeout. If msiexec ever showed a dialog
        # this would block Windows Setup forever, so wait with a hard limit and
        # kill it if it overruns. Ten minutes is many times what this needs.
        #
        # -NoNewWindow matters more than it looks. Without it, Start-Process
        # uses ShellExecute, and there is no shell during the specialize pass -
        # the call can fail, $proc comes back null, and Chrome silently never
        # installs. -NoNewWindow forces CreateProcess instead.
        $proc = Start-Process -FilePath 'msiexec.exe' `
                              -ArgumentList @( '/i', "`"$chromeMsi`"", '/qn', '/norestart' ) `
                              -PassThru -NoNewWindow -ErrorAction 'SilentlyContinue'

        # Touching .Handle straight away is what makes .ExitCode work later.
        # Start-Process -PassThru does not keep the process handle, so once the
        # process has exited .ExitCode comes back empty - the 8 Dec build's log
        # said "exit code " and "DISM returned  - default browser NOT changed"
        # when both had in fact worked.
        if ( $proc ) { $null = $proc.Handle }

        if ( $proc ) {
            if ( $proc.WaitForExit( 10 * 60 * 1000 ) ) {
                Write-Host "Chrome installer finished with exit code $( $proc.ExitCode )"
            } else {
                Write-Host 'Chrome installer exceeded 10 minutes - killing it and carrying on.'
                try { $proc.Kill() } catch { }
            }
        }
    }

    # Import the associations even if Chrome is missing. It costs nothing, and
    # if the deployment script installs Chrome later the file is already in
    # place for any profile created after that (the Client account, typically).
    if ( -not $assoc ) {
        Write-Host 'CPS-DefaultApps.xml not found on any drive - default browser not changed.'
    } else {
        Write-Host "Importing default app associations from $assoc"
        # -NoNewWindow for the same reason as msiexec above.
        $dism = Start-Process -FilePath 'dism.exe' `
                              -ArgumentList @( '/online', "/import-defaultappassociations:`"$assoc`"" ) `
                              -PassThru -NoNewWindow -ErrorAction 'SilentlyContinue'
        if ( $dism ) { $null = $dism.Handle }   # see the Chrome note above
        if ( $dism ) {
            if ( $dism.WaitForExit( 5 * 60 * 1000 ) ) {
                if ( $dism.ExitCode -eq 0 ) {
                    Write-Host 'Chrome set as the default browser for every account created from here on.'
                } else {
                    Write-Host "DISM returned $( $dism.ExitCode ) - default browser NOT changed."
                }
            } else {
                Write-Host 'DISM exceeded 5 minutes - killing it and carrying on.'
                try { $dism.Kill() } catch { }
            }
        }
    }

} *>&1 | Out-String -Width 1KB -Stream >> 'C:\Windows\Setup\Scripts\CPS-System.log'
