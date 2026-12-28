<#
    Handback-CPS.ps1
    ----------------
    Run this on a sub-hire laptop before it goes back to the hire company.

    It undoes the CPS-specific changes: accounts, branding, recordings, power
    settings and firewall rules. By default it does NOT uninstall software -
    most hire companies do not mind, and uninstalling a dozen apps takes far
    longer than it is worth on a get-out.

    USAGE
    -----
    Right-click Run-Handback.cmd and choose Run as administrator, or:

        .\Handback-CPS.ps1                  Standard clean-up
        .\Handback-CPS.ps1 -RemoveSoftware  Also uninstall everything CPS put on
        .\Handback-CPS.ps1 -KeepRecordings  Leave C:\CPS\Recordings alone
        .\Handback-CPS.ps1 -WhatIf          Show what it would do, change nothing

    IMPORTANT
    ---------
    Copy anything you want off C:\CPS\Recordings BEFORE running this. The script
    will warn you and make you confirm if it finds recordings there, but do not
    rely on that.
#>

[CmdletBinding()]
param(
    [switch] $RemoveSoftware,
    [switch] $KeepRecordings,
    [switch] $WhatIf
)

$ErrorActionPreference = 'Continue'

$here = Split-Path -Parent $PSCommandPath
$script:CPSConfigCache = & ( Join-Path $here 'CPS-Config.ps1' )
. ( Join-Path $here 'CPS-AppCatalog.ps1' )
. ( Join-Path $here 'CPS-Tasks.ps1' )


# --- Must be admin ---------------------------------------------------------
$id = [System.Security.Principal.WindowsIdentity]::GetCurrent()
$pr = New-Object System.Security.Principal.WindowsPrincipal( $id )
if ( -not $pr.IsInRole( [System.Security.Principal.WindowsBuiltInRole]::Administrator ) ) {
    # Ask for elevation rather than just refusing. Launched from the menu, the
    # old behaviour was a red line in a window that closed itself - which looks
    # exactly like a crash to whoever is standing there.
    Write-Host 'This needs to run as administrator. Asking for elevation...' -ForegroundColor 'Yellow'
    try {
        $argList = @(
            '-ExecutionPolicy', 'Bypass',
            '-NoProfile',
            '-File', "`"$PSCommandPath`""
        )
        if ( $RemoveSoftware ) { $argList += '-RemoveSoftware' }
        if ( $KeepRecordings ) { $argList += '-KeepRecordings' }
        if ( $WhatIf )         { $argList += '-WhatIf' }

        # -Wait, for the same reason as Deploy-CPS: without it the menu returns
        # to "press any key" while the clean-up is still running in another
        # window, which reads as finished when it is not.
        $child = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb 'RunAs' -PassThru
        $child.WaitForExit()
        exit $child.ExitCode
    } catch {
        Write-Host ''
        Write-Host '   PERMISSION WAS REFUSED' -ForegroundColor 'Red'
        Write-Host ''
        Write-Host '   Nothing has been changed on this laptop.' -ForegroundColor 'Yellow'
        Write-Host '   Try again and choose Yes when Windows asks.' -ForegroundColor 'Yellow'
        Write-Host ''
        Start-Sleep -Seconds 20
        exit 1
    }
}

Initialize-CPSLog -LogDir $env:TEMP

Write-Host ''
Write-Host '  ================================================' -ForegroundColor 'Yellow'
Write-Host '   CPS HANDBACK' -ForegroundColor 'Yellow'
Write-Host '   Removing CPS configuration from this laptop' -ForegroundColor 'Yellow'
Write-Host "   $env:COMPUTERNAME" -ForegroundColor 'Yellow'
Write-Host '  ================================================' -ForegroundColor 'Yellow'
Write-Host ''

if ( $WhatIf ) {
    Write-Host '   DRY RUN - nothing will actually be changed.' -ForegroundColor 'Cyan'
    Write-Host ''
}


# ===========================================================================
# WARN ABOUT RECORDINGS FIRST
# ===========================================================================

$recDir = $script:CPSConfigCache.RecordingsDir
if ( -not $KeepRecordings -and ( Test-Path -LiteralPath $recDir ) ) {
    $recFiles = @( Get-ChildItem -LiteralPath $recDir -File -Recurse -ErrorAction SilentlyContinue )
    if ( $recFiles.Count -gt 0 ) {
        $bytes = ( $recFiles | Measure-Object -Property 'Length' -Sum ).Sum
        $size  = '{0:N2} GB' -f ( $bytes / 1GB )

        Write-Host '   ***********************************************' -ForegroundColor 'Red'
        Write-Host "   THERE ARE STILL $( $recFiles.Count ) RECORDINGS ON THIS MACHINE" -ForegroundColor 'Red'
        Write-Host "   $recDir  ($size)" -ForegroundColor 'Red'
        Write-Host '   ***********************************************' -ForegroundColor 'Red'
        Write-Host ''
        Write-Host '   Newest files:' -ForegroundColor 'Yellow'
        $recFiles | Sort-Object -Property 'LastWriteTime' -Descending | Select-Object -First 5 | ForEach-Object {
            Write-Host ( '     {0}   {1}' -f $_.LastWriteTime.ToString( 'yyyy-MM-dd HH:mm' ), $_.Name ) -ForegroundColor 'Gray'
        }
        Write-Host ''
        Write-Host '   Copy these off NOW if you need them. They are about to be deleted.' -ForegroundColor 'Red'
        Write-Host ''

        if ( -not $WhatIf ) {
            $answer = Read-Host '   Type DELETE to confirm, or anything else to keep them'
            if ( $answer -ne 'DELETE' ) {
                $KeepRecordings = $true
                Write-Host '   Keeping the recordings.' -ForegroundColor 'Green'
                Write-Host ''
            }
        }
    }
}


# ===========================================================================
# 1. SOFTWARE (optional)
# ===========================================================================

if ( $RemoveSoftware ) {
    Write-Host ''
    Write-CPSLog '== Uninstalling software ==' -Level 'INFO'

    $catalog = Get-CPSAppCatalog

    # Build a lookup of what is installed, from the uninstall registry keys.
    $uninstallRoots = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $installed = @()
    foreach ( $root in $uninstallRoots ) {
        $installed += Get-ItemProperty -Path $root -ErrorAction SilentlyContinue |
                      Where-Object { $_.DisplayName }
    }

    # Match catalogue entries to installed products by name.
    $matchNames = @{
        'Chrome'         = 'Google Chrome'
        'Zoom'           = 'Zoom'
        'Dropbox'        = 'Dropbox'
        'AcrobatReader'  = 'Adobe Acrobat'
        'Audacity'       = 'Audacity'
        'OBS'            = 'OBS Studio'
        'Slido'          = 'Slido'
        'DanteController' = 'Dante Controller'
        'SennheiserWSM'  = 'Wireless Systems Manager'
        'ArrayCalc'      = 'ArrayCalc'
        'R1'             = 'R1'
        # Focusrite Control 2, and the Focusrite driver if it has an entry of
        # its own. Its driver packages are taken out of the driver store
        # further down.
        'FocusriteControl' = 'Focusrite'
    }

    foreach ( $key in $matchNames.Keys ) {
        $pattern = $matchNames[ $key ]
        $hits = $installed | Where-Object { $_.DisplayName -like "*$pattern*" }

        if ( -not $hits ) {
            Write-CPSLog "$pattern is not installed" -Level 'SKIP'
            continue
        }

        foreach ( $hit in $hits ) {
            if ( $WhatIf ) {
                Write-CPSLog "WOULD UNINSTALL $( $hit.DisplayName )" -Level 'INFO'
                continue
            }
            # The list was read before anything was uninstalled. One product's
            # uninstaller can take another entry with it (an app removing the
            # driver it installed), and that entry's uninstaller is gone too.
            if ( -not ( Test-Path -LiteralPath $hit.PSPath ) ) {
                Write-CPSLog "$( $hit.DisplayName ) went with an earlier uninstall" -Level 'OK'
                continue
            }
            try {
                if ( $hit.PSChildName -match '^\{[0-9A-Fa-f-]+\}$' ) {
                    # A proper MSI product code - clean uninstall.
                    #
                    # -Wait has no timeout. An uninstaller that puts up a prompt
                    # blocks this forever, on a laptop that is going back to the
                    # hire company tomorrow morning. Wait with a limit instead.
                    $p = Start-Process -FilePath 'msiexec.exe' `
                                       -ArgumentList "/x $( $hit.PSChildName ) /qn /norestart" `
                                       -PassThru -NoNewWindow -ErrorAction 'Stop'

                    if ( -not $p.WaitForExit( 15 * 60 * 1000 ) ) {
                        try { $p.Kill() } catch { }
                        Write-CPSLog "$( $hit.DisplayName ) uninstall was still running after 15 minutes - stopped it. Remove it from Settings by hand." -Level 'WARN'
                    } elseif ( $p.ExitCode -in @( 0, 3010, 1605 ) ) {
                        Write-CPSLog "Uninstalled $( $hit.DisplayName )" -Level 'OK'
                    } else {
                        Write-CPSLog "$( $hit.DisplayName ) uninstall returned $( $p.ExitCode )" -Level 'WARN'
                    }
                } elseif ( $hit.QuietUninstallString ) {
                    # QuietUninstallString is typically:
                    #     "C:\Program Files\App\uninstall.exe" /S
                    #
                    # Passing that whole string to cmd /c as ONE argument means
                    # cmd receives /c "\"C:\Program Files\...\" /S" and its
                    # quote-stripping rules mangle the path. Split it into the
                    # executable and its arguments and run it directly, with a
                    # timeout for the same reason as above.
                    $u    = $hit.QuietUninstallString.Trim()
                    $uExe = $null
                    $uArg = ''

                    if ( $u.StartsWith( '"' ) ) {
                        $close = $u.IndexOf( '"', 1 )
                        if ( $close -gt 1 ) {
                            $uExe = $u.Substring( 1, $close - 1 )
                            $uArg = $u.Substring( $close + 1 ).Trim()
                        }
                    } else {
                        # Unquoted. Split at .exe so a path with spaces survives.
                        $m = [regex]::Match( $u, '^(.*?\.exe)\s*(.*)$', 'IgnoreCase' )
                        if ( $m.Success ) {
                            $uExe = $m.Groups[1].Value
                            $uArg = $m.Groups[2].Value.Trim()
                        }
                    }

                    if ( -not $uExe -or -not ( Test-Path -LiteralPath $uExe ) ) {
                        Write-CPSLog "$( $hit.DisplayName ) - could not make sense of its uninstall command, remove it from Settings by hand" -Level 'WARN'
                        Write-CPSLog "  the command was: $u" -Level 'INFO'
                    } else {
                        # Inno Setup uninstallers (unins000.exe) register
                        # "/SILENT", which still shows any message box, such
                        # as one about a file it could not remove, and then
                        # waits. Add the switches that answer those.
                        if ( ( Split-Path -Leaf $uExe ) -match '^unins\d{3}\.exe$' ) {
                            if ( $uArg -notmatch '(?i)/SUPPRESSMSGBOXES' ) { $uArg = ( $uArg + ' /SUPPRESSMSGBOXES' ).Trim() }
                            if ( $uArg -notmatch '(?i)/NORESTART' )        { $uArg = ( $uArg + ' /NORESTART' ).Trim() }
                        }
                        $splat = @{ FilePath = $uExe; PassThru = $true; NoNewWindow = $true; ErrorAction = 'Stop' }
                        if ( $uArg ) { $splat.ArgumentList = $uArg }
                        $p = Start-Process @splat

                        if ( -not $p.WaitForExit( 15 * 60 * 1000 ) ) {
                            try { $p.Kill() } catch { }
                            Write-CPSLog "$( $hit.DisplayName ) uninstall was still running after 15 minutes - stopped it. Remove it from Settings by hand." -Level 'WARN'
                        } elseif ( $p.ExitCode -in @( 0, 3010, 1605 ) ) {
                            Write-CPSLog "Uninstalled $( $hit.DisplayName )" -Level 'OK'
                        } else {
                            # The old code logged OK unconditionally here, so a
                            # failed uninstall looked identical to a clean one.
                            Write-CPSLog "$( $hit.DisplayName ) uninstall returned $( $p.ExitCode ) - check whether it actually went" -Level 'WARN'
                        }
                    }
                } else {
                    Write-CPSLog "$( $hit.DisplayName ) has no silent uninstall - remove it from Settings by hand" -Level 'WARN'
                }
            } catch {
                Write-CPSLog "Could not uninstall $( $hit.DisplayName ) - $( $_.Exception.Message )" -Level 'WARN'
            }
        }
    }

    # Apps with no installer (Install type 'portable') have no uninstall
    # entry to find above: they are a folder in Program Files and a Start
    # menu shortcut, so take those away directly.
    foreach ( $app in @( $catalog | Where-Object { $_.Install.Type -eq 'portable' } ) ) {
        try {
            if ( Remove-CPSPortableApp -Folder $app.Install.Folder -ShortcutName $app.Install.Shortcut ) {
                Write-CPSLog "Removed $( $app.Name )" -Level 'OK'
            } else {
                Write-CPSLog "$( $app.Name ) is not installed" -Level 'SKIP'
            }
        } catch {
            Write-CPSLog "Could not remove $( $app.Name ) - $( $_.Exception.Message )" -Level 'WARN'
        }
    }

    # Drivers an app brought with it (Focusrite's audio driver). Whether or
    # not the app's uninstaller took them out of the driver store, nothing
    # of theirs is left behind: a device that used one falls back to
    # Windows' own driver.
    foreach ( $app in @( $catalog | Where-Object { $_.DriverProvider } ) ) {
        try {
            $null = Remove-CPSDriverPackages -Provider $app.DriverProvider -WhatIf:$WhatIf
        } catch {
            Write-CPSLog "Could not remove the drivers $( $app.Name ) installed - $( $_.Exception.Message )" -Level 'WARN'
        }
    }

    Write-CPSLog 'NOTE: the Dante Discovery and Dante Control and Monitoring services are shared by all Dante software and are deliberately left alone.' -Level 'INFO'
}


# ===========================================================================
# 2. ACCOUNTS
# ===========================================================================

Write-Host ''
Write-CPSLog '== Removing CPS accounts ==' -Level 'INFO'

$accounts = @( $script:CPSConfigCache.AdminAccountName, $script:CPSConfigCache.ClientAccountName )
$me = $env:USERNAME

foreach ( $acct in $accounts ) {
    if ( [string]::IsNullOrWhiteSpace( $acct ) ) { continue }

    $user = Get-LocalUser -Name $acct -ErrorAction SilentlyContinue
    if ( -not $user ) {
        Write-CPSLog "Account '$acct' does not exist" -Level 'SKIP'
        continue
    }

    # Never delete the account we are currently logged in as - that leaves the
    # machine in a mess and the script half-finished.
    if ( $acct -eq $me ) {
        Write-CPSLog "You are logged in as '$acct' - it cannot delete itself. Log in as another admin and re-run, or delete it from Settings afterwards." -Level 'WARN'
        continue
    }

    if ( $WhatIf ) {
        Write-CPSLog "WOULD DELETE account '$acct' and its profile" -Level 'INFO'
        continue
    }

    try {
        # Remove the profile folder first, then the account.
        # Note: NOT called $profile - that is a PowerShell automatic variable
        # holding the path to the profile script, and shadowing it causes
        # confusing behaviour further down.
        $userProfile = Get-CimInstance -ClassName 'Win32_UserProfile' -ErrorAction SilentlyContinue |
                       Where-Object { $_.LocalPath -like "*\$acct" }
        if ( $userProfile ) {
            $profilePath = $userProfile.LocalPath

            # This used to be SilentlyContinue followed by an unconditional
            # "Removed the user profile" - so a profile that could not be
            # deleted (the usual cause is a file still open, or the account
            # being signed in elsewhere) was reported as gone.
            #
            # That matters more than most logging sins: the profile folder on a
            # show laptop holds recordings, client presentations, browser
            # history and saved credentials, and this machine is about to be
            # handed to somebody else. Check it actually went, and say so
            # loudly if it did not.
            Remove-CimInstance -InputObject $userProfile -ErrorAction SilentlyContinue

            if ( $profilePath -and ( Test-Path -LiteralPath $profilePath ) ) {
                Write-CPSLog "COULD NOT REMOVE the profile folder for '$acct'" -Level 'FAIL'
                Write-CPSLog "  $profilePath is still on this machine and may contain client files, recordings and saved logins" -Level 'WARN'
                Write-CPSLog "  sign out of every other account, restart, and run this again - or delete the folder by hand before the laptop goes back" -Level 'WARN'
            } else {
                Write-CPSLog "Removed the user profile for '$acct'" -Level 'OK'
            }
        }

        Remove-LocalUser -Name $acct -ErrorAction 'Stop'
        Write-CPSLog "Deleted account '$acct'" -Level 'OK'
    } catch {
        Write-CPSLog "Could not delete '$acct' - $( $_.Exception.Message )" -Level 'WARN'
    }
}

# Turn auto-logon back off, in case it was ever set.
if ( -not $WhatIf ) {
    try {
        $winlogon = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
        Set-ItemProperty -LiteralPath $winlogon -Name 'AutoAdminLogon' -Value '0' -Force -ErrorAction SilentlyContinue
        foreach ( $v in @( 'DefaultUserName', 'DefaultPassword', 'AutoLogonCount' ) ) {
            Remove-ItemProperty -LiteralPath $winlogon -Name $v -Force -ErrorAction SilentlyContinue
        }
        Write-CPSLog 'Auto-logon disabled' -Level 'OK'
    } catch { }
}


# ===========================================================================
# 3. BRANDING
# ===========================================================================

Write-Host ''
Write-CPSLog '== Removing CPS branding ==' -Level 'INFO'

if ( -not $WhatIf ) {
    try {
        $csp = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\PersonalizationCSP'
        if ( Test-Path -LiteralPath $csp ) {
            Remove-Item -LiteralPath $csp -Recurse -Force -ErrorAction SilentlyContinue
            Write-CPSLog 'Lock screen image reset to the Windows default' -Level 'OK'
        } else {
            Write-CPSLog 'No custom lock screen was set' -Level 'SKIP'
        }
    } catch {
        Write-CPSLog "Could not reset the lock screen - $( $_.Exception.Message )" -Level 'WARN'
    }

    try {
        Set-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop' -Name 'WallPaper' -Value '' -Force -ErrorAction SilentlyContinue
        # The argument must be ONE quoted token. Written unquoted as
        # "user32.dll, UpdatePerUserSystemParameters", PowerShell splits it on
        # the space into two arguments, rundll32 does not recognise that, the
        # wallpaper never refreshes, and rundll32 can throw a modal error box
        # that hangs the handback.
        $null = & rundll32.exe 'user32.dll,UpdatePerUserSystemParameters'
        Write-CPSLog 'Desktop wallpaper cleared' -Level 'OK'
    } catch { }
} else {
    Write-CPSLog 'WOULD remove the CPS wallpaper and lock screen' -Level 'INFO'
}


# ===========================================================================
# 4. POWER SETTINGS
# ===========================================================================

Write-Host ''
Write-CPSLog '== Restoring power settings ==' -Level 'INFO'

if ( $WhatIf ) {
    Write-CPSLog 'WOULD restore the default balanced power scheme' -Level 'INFO'
} else {
    try {
        # Back to Balanced, and restore that scheme's shipped defaults.
        $balanced = '381b4222-f694-41f0-9685-ff5bb260df2e'
        $null = & powercfg.exe /setactive $balanced 2>&1
        $null = & powercfg.exe /restoredefaultschemes 2>&1
        Write-CPSLog 'Power scheme reset to Windows defaults' -Level 'OK'
    } catch {
        Write-CPSLog 'Could not reset the power scheme' -Level 'WARN'
    }

    try {
        $null = & powercfg.exe /hibernate on 2>&1
        Write-CPSLog 'Hibernation re-enabled' -Level 'OK'
    } catch { }

    try {
        Set-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' `
                         -Name 'HiberbootEnabled' -Type 'DWord' -Value 1 -Force -ErrorAction SilentlyContinue
        Write-CPSLog 'Fast startup re-enabled' -Level 'OK'
    } catch { }

    try {
        Set-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop' -Name 'ScreenSaveActive'  -Value '1'   -Force -ErrorAction SilentlyContinue
        Set-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop' -Name 'ScreenSaveTimeOut' -Value '900' -Force -ErrorAction SilentlyContinue
        Write-CPSLog 'Screen saver re-enabled' -Level 'OK'
    } catch { }
}


# ===========================================================================
# 5. WINDOWS UPDATE POLICY
# ===========================================================================

Write-Host ''
Write-CPSLog '== Restoring Windows Update behaviour ==' -Level 'INFO'

if ( $WhatIf ) {
    Write-CPSLog 'WOULD remove the CPS Windows Update policies' -Level 'INFO'
} else {
    try {
        $wuPath = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
        if ( Test-Path -LiteralPath $wuPath ) {
            Remove-Item -LiteralPath $wuPath -Recurse -Force -ErrorAction SilentlyContinue
            Write-CPSLog 'Windows Update policies removed - updates behave normally again' -Level 'OK'
        } else {
            Write-CPSLog 'No CPS Windows Update policies found' -Level 'SKIP'
        }
        # The fast-drivers method holds driver updates back during a build and
        # lets them go at the end; this is for a build that was cut short.
        if ( ( Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\CPS' -Name 'DriverUpdatesHeld' -ErrorAction SilentlyContinue ) ) {
            Set-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DriverSearching' -Name 'SearchOrderConfig' -Type 'DWord' -Value 1 -Force -ErrorAction SilentlyContinue
            Remove-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\CPS' -Name 'DriverUpdatesHeld' -Force -ErrorAction SilentlyContinue
            Unregister-ScheduledTask -TaskName 'CPS - driver updates back on' -Confirm:$false -ErrorAction SilentlyContinue
        }
    } catch {
        Write-CPSLog "Could not remove the update policies - $( $_.Exception.Message )" -Level 'WARN'
    }
}


# ===========================================================================
# 6. AI, COPILOT AND DEBLOAT POLICIES
# ===========================================================================
#
#   This machine is going back to somebody else. Without this section it goes
#   back with Recall and Copilot POLICY-LOCKED off - not switched off, locked,
#   greyed out in Settings with "managed by your organisation" and no obvious
#   way for the owner to find out why. The Default-profile edits are worse:
#   they are baked into C:\Users\Default\NTUSER.DAT, so every account the hire
#   company creates afterwards silently inherits them.
#
#   Mirrors the REGISTRY POLICIES written by Disable-CPSAIFeatures,
#   Block-CPSBloatReturning, Set-CPSUserBloatSettings,
#   Set-CPSDefaultHiveSettings and Set-CPSTaskbarMainDisplayOnly in
#   CPS-Tasks.ps1. If you add a policy there, undo it here.
#
#   THREE places get written, so three get cleaned:
#     HKLM                        - machine-wide policy
#     HKCU                        - whoever is running this. Note that is not
#                                   necessarily whoever ran the deploy
#     C:\Users\Default\NTUSER.DAT - inherited by every account created later
#
#   NOT undone here, and reported instead: the appx removals done by
#   Remove-CPSBloat, and the Recall optional feature. Both are logged so the
#   next person knows, rather than being quietly reversed.
# ===========================================================================

Write-Host ''
Write-CPSLog '== Removing AI, Copilot and debloat policies ==' -Level 'INFO'

# Whole keys that only ever exist because CPS created them.
$cpsPolicyKeys = @(
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI'
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot'
    'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'
    'HKCU:\Software\Policies\Microsoft\Windows\WindowsAI'
    'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot'
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Paint'
)

# Individual values inside keys that Windows or another product may also use -
# so the value goes, not the key.
$cpsPolicyValues = @(
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer';       Name = 'HideRecommendedSection' }
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer';       Name = 'HideRecentlyAddedApps' }
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh';                    Name = 'AllowNewsAndInterests' }
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'; Name = 'AllowCortana' }
    @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge';                   Name = 'HubsSidebarEnabled' }
)

# Per-user values. Applied to BOTH the current user and the Default profile,
# because Set-CPSUserBloatSettings is called once for each. MMTaskbarEnabled
# is Set-CPSTaskbarMainDisplayOnly's (taskbar on the main display only);
# removing it gives the owner Windows' default back.
$cpsUserValues = @(
    @{ Sub = 'Software\Policies\Microsoft\Windows\Explorer'; Names = @( 'DisableSearchBoxSuggestions', 'HideRecommendedSection' ) }
    @{ Sub = 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Names = @( 'Start_IrisRecommendations', 'ShowCopilotButton', 'TaskbarDa', 'MMTaskbarEnabled' ) }
    @{ Sub = 'Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement'; Names = @( 'ScoobeSystemSettingEnabled' ) }
    @{ Sub = 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; Names = @(
        'SilentInstalledAppsEnabled', 'PreInstalledAppsEnabled', 'OemPreInstalledAppsEnabled',
        'PreInstalledAppsEverEnabled', 'ContentDeliveryAllowed', 'FeatureManagementEnabled',
        'SoftLandingEnabled', 'SystemPaneSuggestionsEnabled', 'RotatingLockScreenOverlayEnabled',
        'SubscribedContent-310093Enabled', 'SubscribedContent-314559Enabled',
        'SubscribedContent-338388Enabled', 'SubscribedContent-338389Enabled',
        'SubscribedContent-338393Enabled', 'SubscribedContent-353694Enabled',
        'SubscribedContent-353696Enabled', 'SubscribedContent-353698Enabled' ) }
)

function Remove-CPSUserPolicySet {
    <#
        Strips the per-user CPS settings out of one hive.

        -HiveRoot is either 'HKCU:' for the logged-on user, or a
        'Registry::HKLM\<mount>' path for a loaded Default profile hive.

        Returns the number of values actually removed, so the caller can log
        something truthful rather than assuming it worked.
    #>
    param( [Parameter( Mandatory = $true )] [string] $HiveRoot )

    $removed = 0
    foreach ( $hv in $cpsUserValues ) {
        # String concatenation, not Join-Path: matches how CPS-Tasks.ps1 builds
        # the same paths, and behaves identically for both hive root forms.
        $p = "$HiveRoot\$( $hv.Sub )"
        if ( -not ( Test-Path -LiteralPath $p ) ) { continue }

        foreach ( $n in $hv.Names ) {
            try {
                $existing = Get-ItemProperty -LiteralPath $p -Name $n -ErrorAction SilentlyContinue
                if ( $existing ) {
                    Remove-ItemProperty -LiteralPath $p -Name $n -Force -ErrorAction 'Stop'
                    $removed++
                }
            } catch {
                Write-CPSLog "Could not remove $p\$n - $( $_.Exception.Message )" -Level 'WARN'
            }
        }

        try {
            $item = Get-Item -LiteralPath $p -ErrorAction SilentlyContinue
            if ( $item -and $item.ValueCount -eq 0 -and $item.SubKeyCount -eq 0 ) {
                Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
            }
        } catch { }
    }
    return $removed
}

if ( $WhatIf ) {
    foreach ( $k in $cpsPolicyKeys ) {
        if ( Test-Path -LiteralPath $k ) { Write-CPSLog "WOULD REMOVE policy key $k" -Level 'INFO' }
    }
    foreach ( $v in $cpsPolicyValues ) {
        if ( Test-Path -LiteralPath $v.Path ) {
            $e = Get-ItemProperty -LiteralPath $v.Path -Name $v.Name -ErrorAction SilentlyContinue
            if ( $e ) { Write-CPSLog "WOULD REMOVE policy value $( $v.Path )\$( $v.Name )" -Level 'INFO' }
        }
    }
    Write-CPSLog "WOULD revert the CPS per-user settings for $env:USERNAME" -Level 'INFO'
    if ( Test-Path -LiteralPath 'C:\Users\Default\NTUSER.DAT' ) {
        Write-CPSLog 'WOULD revert the CPS settings baked into the Default user profile' -Level 'INFO'
    } else {
        Write-CPSLog 'No Default user hive on this machine - nothing to revert there' -Level 'SKIP'
    }
    Write-CPSLog 'WOULD LEAVE WSAIFabricSvc, the Recall feature and the removed Store apps as they are' -Level 'INFO'
} else {

    # -ErrorAction Stop, NOT SilentlyContinue. SilentlyContinue would suppress
    # the error AND stop the catch firing, so a denied delete would still be
    # counted and logged as a success. On a script whose whole job is "this
    # machine goes back clean", a log that cannot report failure is worse than
    # no log at all.
    $removedKeys = 0
    foreach ( $k in $cpsPolicyKeys ) {
        try {
            if ( Test-Path -LiteralPath $k ) {
                Remove-Item -LiteralPath $k -Recurse -Force -ErrorAction 'Stop'
                $removedKeys++
            }
        } catch {
            Write-CPSLog "Could not remove $k - $( $_.Exception.Message )" -Level 'WARN'
        }
    }
    if ( $removedKeys -gt 0 ) {
        Write-CPSLog "Recall and Copilot policies removed ($removedKeys keys) - both are user-controllable again" -Level 'OK'
    } else {
        Write-CPSLog 'No CPS AI policies found' -Level 'SKIP'
    }

    $removedValues = 0
    foreach ( $v in $cpsPolicyValues ) {
        try {
            if ( Test-Path -LiteralPath $v.Path ) {
                $existing = Get-ItemProperty -LiteralPath $v.Path -Name $v.Name -ErrorAction SilentlyContinue
                if ( $existing ) {
                    Remove-ItemProperty -LiteralPath $v.Path -Name $v.Name -Force -ErrorAction 'Stop'
                    $removedValues++
                }
                # If that emptied the key completely, take the key too - but
                # only if it has no values AND no subkeys left.
                $item = Get-Item -LiteralPath $v.Path -ErrorAction SilentlyContinue
                if ( $item -and $item.ValueCount -eq 0 -and $item.SubKeyCount -eq 0 ) {
                    Remove-Item -LiteralPath $v.Path -Force -ErrorAction SilentlyContinue
                }
            }
        } catch {
            Write-CPSLog "Could not remove $( $v.Path )\$( $v.Name ) - $( $_.Exception.Message )" -Level 'WARN'
        }
    }
    if ( $removedValues -gt 0 ) {
        Write-CPSLog "Start menu, Widgets, Search and Edge sidebar policies removed ($removedValues values)" -Level 'OK'
    } else {
        Write-CPSLog 'No CPS debloat policies found' -Level 'SKIP'
    }

    # --- The account this is being run from ---------------------------------
    # Set-CPSUserBloatSettings is called with -HiveRoot 'HKCU:' during deploy.
    # On a sub-hire that is frequently the hire company's own admin account,
    # which section 2 does NOT delete - so without this, the person who gets
    # the laptop back keeps a policy-locked Start menu and search box.
    # This only cleans the hive of whoever is running HANDBACK. Deploy wrote to
    # the hive of whoever ran DEPLOY. Usually the same person, but not always -
    # so the account is named in the log rather than claiming a clean sweep.
    $removedUser = Remove-CPSUserPolicySet -HiveRoot 'HKCU:'
    if ( $removedUser -gt 0 ) {
        Write-CPSLog "Per-user CPS settings removed for $env:USERNAME ($removedUser values)" -Level 'OK'
    } else {
        Write-CPSLog "No per-user CPS settings found for $env:USERNAME" -Level 'SKIP'
    }
    Write-CPSLog 'If the deploy was run from a different account, log into that one and run this again' -Level 'INFO'

    # --- Default apps -------------------------------------------------------
    # The deploy imports an OEM associations XML (CPS-DefaultApps.xml: Chrome,
    # Photos, VLC) for any account created afterwards. That file sits in
    # C:\Windows\System32 and would otherwise keep pushing CPS's choices onto
    # every new account the hire company makes, long after the laptop has
    # gone back.
    #
    # The import REPLACED Windows' own list there rather than adding to it, so
    # simply removing ours would leave new accounts with no default at all for
    # pictures and the like. The deploy keeps Windows' own list first
    # (Save-CPSWindowsDefaultApps); put that back if it is there, and only
    # remove the file when there is nothing to put back.
    #
    # Accounts that already exist are unaffected either way - Windows will not
    # let a script change a signed-in user's default browser, which is the same
    # restriction that made this awkward to set in the first place.
    try {
        $oem    = Join-Path $env:SystemRoot 'System32\OEMDefaultAssociations.xml'
        $before = $script:CPSWindowsDefaultAppsBackup
        $dismArgs = $null
        $what     = ''
        if ( $before -and ( Test-Path -LiteralPath $before ) ) {
            $dismArgs = @( '/online', "/import-defaultappassociations:`"$before`"" )
            $what     = 'Windows'' own default apps put back for new accounts'
        } elseif ( Test-Path -LiteralPath $oem ) {
            $dismArgs = @( '/online', '/remove-defaultappassociations' )
            $what     = 'Default app associations removed - new accounts get the Windows defaults again, not Chrome'
        }
        if ( $dismArgs ) {
            $proc = Start-Process -FilePath 'dism.exe' -ArgumentList $dismArgs `
                                  -PassThru -WindowStyle 'Hidden' -ErrorAction 'Stop'
            $null = $proc.Handle   # without this, .ExitCode is empty once DISM has exited
            if ( -not $proc.WaitForExit( 5 * 60 * 1000 ) ) {
                try { $proc.Kill() } catch { }
                Write-CPSLog 'DISM took longer than 5 minutes resetting the default app associations - CPS''s defaults may still be forced on new accounts' -Level 'WARN'
            } elseif ( $proc.ExitCode -eq 0 ) {
                Write-CPSLog $what -Level 'OK'
                if ( $before -and ( Test-Path -LiteralPath $before ) ) { Remove-Item -LiteralPath $before -Force -ErrorAction 'SilentlyContinue' }
            } else {
                Write-CPSLog "DISM returned $( $proc.ExitCode ) resetting default app associations - CPS's defaults may still be forced on new accounts" -Level 'WARN'
            }
        } else {
            Write-CPSLog 'No OEM default app associations set on this machine' -Level 'SKIP'
        }
    } catch {
        Write-CPSLog "Could not reset the default app associations - $( $_.Exception.Message )" -Level 'WARN'
    }

    # The deploy also tells Chrome never to ask to be the default
    # (Set-CPSChromeDefaultCheckOff). Hand Chrome its own behaviour back.
    try {
        $chromePol = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
        if ( $null -ne ( Get-ItemProperty -LiteralPath $chromePol -Name 'DefaultBrowserSettingEnabled' -ErrorAction 'SilentlyContinue' ) ) {
            Remove-ItemProperty -LiteralPath $chromePol -Name 'DefaultBrowserSettingEnabled' -Force -ErrorAction 'Stop'
            Write-CPSLog 'Chrome policy DefaultBrowserSettingEnabled removed - Chrome may offer to be the default again' -Level 'OK'
            if ( @( Get-Item -LiteralPath $chromePol ).Property.Count -eq 0 -and
                 @( Get-ChildItem -LiteralPath $chromePol -ErrorAction 'SilentlyContinue' ).Count -eq 0 ) {
                Remove-Item -LiteralPath $chromePol -Force -ErrorAction 'SilentlyContinue'
            }
        }
    } catch {
        Write-CPSLog "Could not remove the Chrome default browser policy - $( $_.Exception.Message )" -Level 'WARN'
    }

    # --- Two things this section does NOT undo ------------------------------
    # Both are reported rather than reversed, because reversing them is a
    # bigger and riskier change than the one being undone.
    #
    #   Recall - Disable-CPSAIFeatures removes it as a Windows optional feature
    #   on Copilot+ hardware. Nothing distinguishes "CPS removed it" from "this
    #   machine shipped without it", so the state is reported, not judged.
    try {
        $recall = Get-WindowsOptionalFeature -Online -FeatureName 'Recall' -ErrorAction SilentlyContinue
        if ( $recall ) {
            Write-CPSLog "Recall optional feature is '$( $recall.State )' - handback does not change it. Add or remove it from Settings > Optional Features." -Level 'SKIP'
        }
    } catch { }

    #   Store apps - Remove-CPSBloat uninstalls consumer apps AND de-provisions
    #   them, so new accounts do not get them back either. Reinstalling the
    #   right set blind is not sensible, so it is flagged instead.
    Write-CPSLog 'Consumer Store apps (Xbox, Clipchamp, Solitaire, News, Weather and similar) were removed and de-provisioned by the deploy and have NOT been restored - they can be reinstalled from the Microsoft Store' -Level 'WARN'

    # --- The AI fabric service: deliberately LEFT ALONE ---------------------
    # Disable-CPSAIFeatures sets WSAIFabricSvc\Start to 3 (Manual), not 4
    # (Disabled). Manual is benign - the service still starts on demand, it
    # shows nothing in Settings, and it locks nothing out. Microsoft do not
    # document the shipped default for this service and it differs between
    # Copilot+ hardware and ordinary machines, so writing a guessed value here
    # would be a bigger change than the one being undone. Reported, not reset.
    try {
        $svc = 'HKLM:\SYSTEM\CurrentControlSet\Services\WSAIFabricSvc'
        if ( Test-Path -LiteralPath $svc ) {
            $start = ( Get-ItemProperty -LiteralPath $svc -Name 'Start' -ErrorAction SilentlyContinue ).Start
            if ( $null -eq $start ) {
                Write-CPSLog 'WSAIFabricSvc has no Start value - not changed by handback' -Level 'SKIP'
            } elseif ( $start -eq 3 ) {
                Write-CPSLog 'WSAIFabricSvc left on Manual start (harmless, starts on demand)' -Level 'SKIP'
            } else {
                Write-CPSLog "WSAIFabricSvc start type is $start - not changed by handback" -Level 'SKIP'
            }
        }
    } catch { }

    # --- The Default profile ------------------------------------------------
    # This is the one that outlives the handback. Same load/unload discipline
    # as Set-CPSDefaultHiveSettings: check the load actually worked, and always
    # unload in a finally, or C:\Users\Default\NTUSER.DAT is left mounted and
    # locked and the Default profile can end up broken.
    $hiveFile   = 'C:\Users\Default\NTUSER.DAT'
    $mountPoint = 'HKLM\CPSHandback'

    if ( -not ( Test-Path -LiteralPath $hiveFile ) ) {
        Write-CPSLog 'No Default user hive found - nothing to revert there' -Level 'SKIP'
    } else {
        $loaded = $false
        try {
            $null = & reg.exe load $mountPoint $hiveFile 2>&1
            if ( $LASTEXITCODE -ne 0 -and ( Test-Path -LiteralPath "Registry::$mountPoint" ) ) {
                # The mount already exists, so a previous run died between load
                # and unload. Only in that case is it safe to unload and retry -
                # unloading unconditionally could detach someone else's hive.
                $null = & reg.exe unload $mountPoint 2>&1
                Start-Sleep -Seconds 2
                $null = & reg.exe load $mountPoint $hiveFile 2>&1
            }

            if ( $LASTEXITCODE -ne 0 ) {
                Write-CPSLog 'Could not load the Default user hive - CPS settings may remain for new accounts' -Level 'WARN'
            } else {
                $loaded   = $true
                $hiveRoot = "Registry::$mountPoint"

                # Policy keys CPS created wholesale. -ErrorAction Stop for the
                # same reason as the HKLM pass above: this is the block whose
                # effects outlive the handback, so a silent failure here is the
                # least acceptable of the lot.
                $hiveKeys = 0
                $hiveFail = 0
                foreach ( $sub in @(
                    'Software\Policies\Microsoft\Windows\WindowsAI'
                    'Software\Policies\Microsoft\Windows\WindowsCopilot'
                ) ) {
                    $p = "$hiveRoot\$sub"
                    if ( Test-Path -LiteralPath $p ) {
                        try {
                            Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction 'Stop'
                            $hiveKeys++
                        } catch {
                            $hiveFail++
                            Write-CPSLog "Could not remove $sub from the Default profile - $( $_.Exception.Message )" -Level 'WARN'
                        }
                    }
                }

                # Everything Set-CPSUserBloatSettings wrote, using the same
                # table applied to the current user above.
                $removedHive = Remove-CPSUserPolicySet -HiveRoot $hiveRoot

                if ( $hiveFail -gt 0 ) {
                    Write-CPSLog 'Default profile only PARTLY reverted - new accounts may still inherit some CPS settings' -Level 'WARN'
                } elseif ( ( $hiveKeys + $removedHive ) -gt 0 ) {
                    Write-CPSLog "Default profile reverted ($( $hiveKeys + $removedHive ) items) - new accounts no longer inherit CPS settings" -Level 'OK'
                } else {
                    Write-CPSLog 'Default profile had no CPS settings to remove' -Level 'SKIP'
                }
            }
        } catch {
            Write-CPSLog "Problem reverting the Default user hive - $( $_.Exception.Message )" -Level 'WARN'
        } finally {
            if ( $loaded ) {
                # Release the handle before unloading, or the hive stays mounted.
                [gc]::Collect()
                [gc]::WaitForPendingFinalizers()
                Start-Sleep -Seconds 2
                $null = & reg.exe unload $mountPoint 2>&1
                if ( $LASTEXITCODE -ne 0 ) {
                    Start-Sleep -Seconds 3
                    $null = & reg.exe unload $mountPoint 2>&1
                    if ( $LASTEXITCODE -ne 0 ) {
                        Write-CPSLog 'The Default user hive is still mounted at HKLM\CPSHandback - restart before creating new accounts' -Level 'WARN'
                    }
                }
            }
        }
    }
}


# ===========================================================================
# 7. FIREWALL RULES
# ===========================================================================

Write-Host ''
Write-CPSLog '== Removing CPS firewall rules ==' -Level 'INFO'

try {
    $rules = Get-NetFirewallRule -DisplayName 'CPS - *' -ErrorAction SilentlyContinue
    if ( $rules ) {
        foreach ( $r in $rules ) {
            if ( $WhatIf ) {
                Write-CPSLog "WOULD REMOVE firewall rule $( $r.DisplayName )" -Level 'INFO'
            } else {
                # -Stop, not SilentlyContinue: the catch below turns a failure
                # into a WARN instead of logging a removal that did not happen.
                try {
                    Remove-NetFirewallRule -Name $r.Name -ErrorAction 'Stop'
                    Write-CPSLog "Removed firewall rule $( $r.DisplayName )" -Level 'OK'
                } catch {
                    Write-CPSLog "Could not remove firewall rule $( $r.DisplayName ) - $( $_.Exception.Message )" -Level 'WARN'
                }
            }
        }
    } else {
        Write-CPSLog 'No CPS firewall rules found' -Level 'SKIP'
    }
} catch {
    Write-CPSLog 'Could not remove the firewall rules' -Level 'WARN'
}


# ===========================================================================
# 7b. WI-FI
# ===========================================================================
# Before the files: C:\CPS holds the list of networks the build added.

Write-Host ''
Write-CPSLog '== Removing saved CPS Wi-Fi networks ==' -Level 'INFO'
try {
    Remove-CPSWifiNetworks -WhatIf:$WhatIf
} catch {
    Write-CPSLog "Could not check the saved Wi-Fi networks: $( $_.Exception.Message )" -Level 'WARN'
}


# ===========================================================================
# 8. FILES
# ===========================================================================

Write-Host ''
Write-CPSLog '== Removing CPS files ==' -Level 'INFO'

$root = $script:CPSConfigCache.CPSDataRoot

if ( -not ( Test-Path -LiteralPath $root ) ) {
    Write-CPSLog "$root does not exist" -Level 'SKIP'
} elseif ( $WhatIf ) {
    Write-CPSLog "WOULD DELETE $root" -Level 'INFO'
} else {
    try {
        if ( $KeepRecordings -and ( Test-Path -LiteralPath $recDir ) ) {
            # Delete everything under C:\CPS except the recordings folder.
            Get-ChildItem -LiteralPath $root -Force -ErrorAction SilentlyContinue |
                Where-Object { $_.FullName -ne $recDir } |
                ForEach-Object { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction SilentlyContinue }
            Write-CPSLog "Removed CPS files, kept $recDir" -Level 'OK'
            Write-Host ''
            Write-Host "   REMEMBER: the recordings are still at $recDir" -ForegroundColor 'Yellow'
            Write-Host '   Copy them off before this laptop leaves.' -ForegroundColor 'Yellow'
        } else {
            Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
            Write-CPSLog "Deleted $root" -Level 'OK'
        }
    } catch {
        Write-CPSLog "Could not fully remove $root - $( $_.Exception.Message )" -Level 'WARN'
    }
}

# --- OBS settings from every profile ---
if ( -not $WhatIf ) {
    $obsRemoved = 0
    Get-ChildItem -LiteralPath 'C:\Users' -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        $obs = Join-Path $_.FullName 'AppData\Roaming\obs-studio'
        $cpsProfile = Join-Path $obs 'basic\profiles\CPS'
        if ( Test-Path -LiteralPath $cpsProfile ) {
            Remove-Item -LiteralPath $cpsProfile -Recurse -Force -ErrorAction SilentlyContinue
            $obsRemoved++
        }
        $cpsScene = Join-Path $obs 'basic\scenes\CPS.json'
        if ( Test-Path -LiteralPath $cpsScene ) {
            Remove-Item -LiteralPath $cpsScene -Force -ErrorAction SilentlyContinue
        }
    }
    if ( $obsRemoved -gt 0 ) {
        Write-CPSLog "Removed the CPS OBS profile from $obsRemoved user profile(s)" -Level 'OK'
    } else {
        Write-CPSLog 'No CPS OBS profiles found' -Level 'SKIP'
    }
}

# ===========================================================================
# DONE
# ===========================================================================

Write-Host ''
Write-Host '  ================================================' -ForegroundColor 'Green'
Write-Host '   HANDBACK COMPLETE' -ForegroundColor 'Green'
Write-Host '  ================================================' -ForegroundColor 'Green'
Write-Host ''
Write-Host '   Check before the laptop leaves:' -ForegroundColor 'White'
Write-Host '     - Any recordings you need are copied off' -ForegroundColor 'Gray'
Write-Host '     - No CPS Dropbox account still signed in' -ForegroundColor 'Gray'
Write-Host '     - No CPS Microsoft account still signed in to Office' -ForegroundColor 'Gray'
Write-Host '     - Chrome profiles signed out' -ForegroundColor 'Gray'
Write-Host '     - Restart, so the power and update changes take effect' -ForegroundColor 'Gray'
Write-Host ''

if ( -not $RemoveSoftware ) {
    Write-Host '   Software was left installed. Re-run with -RemoveSoftware to uninstall it.' -ForegroundColor 'DarkGray'
    Write-Host ''
}

Read-Host '   Press Enter to close'
