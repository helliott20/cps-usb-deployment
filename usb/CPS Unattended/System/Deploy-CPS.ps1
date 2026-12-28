<#
    Deploy-CPS.ps1
    --------------
    STAGE 2. Installs software and applies settings, working offline from the
    installers cached in Software\.

    HOW YOU WILL ACTUALLY USE IT
    ----------------------------
    Fresh Windows build   Runs on its own at first logon, called by the answer
                          file. Shows the picker with a countdown, unless
                          ZeroTouch is set to $true in CPS-Config.ps1.

    Sub-hire laptop       Open CPS MENU.cmd on the USB and choose option 1.
                          Always shows the picker.

    PARAMETERS
    ----------
    -Mode Build           Fresh CPS machine. Obeys the ZeroTouch setting.
    -Mode SubHire         Incoming hire laptop. Always shows the picker.
    -Unattended           Never show the picker, whatever the config says.
                          Installs everything ticked by default for the mode.
    -Apps chrome,zoom     Install only these (by Key). Implies -Unattended.
    -SkipTweaks           Install software but change no system settings.
    -WhatIf               Show what would happen without doing any of it.
    -NoSelfUpdate         Do not try to update the stick from GitHub first.
                          (A fresh build does try, when it has internet and
                          AutoUpdate is on - see "UPDATE THE STICK FIRST".)
#>

[CmdletBinding()]
param(
    [ValidateSet( 'Build', 'SubHire' )]
    [string] $Mode = 'SubHire',

    [switch] $Unattended,

    [string[]] $Apps,

    [switch] $SkipTweaks,

    [switch] $WhatIf,

    [switch] $NoSelfUpdate
)

$ErrorActionPreference = 'Continue'

# Strict mode is deliberately NOT enabled here. Under strict mode, reading a
# hashtable key that does not exist throws an exception - which would mean that
# removing one line from CPS-Config.ps1 crashes a build halfway through
# installing software. Letting a missing key come back as $null is the safer
# behaviour for a deployment script that has to survive being edited.


# ===========================================================================
# LOAD THE OTHER SCRIPTS
# ===========================================================================

$here = Split-Path -Parent $PSCommandPath

$required = @( 'CPS-Config.ps1', 'CPS-AppCatalog.ps1', 'CPS-Download.ps1', 'CPS-Tasks.ps1' )
foreach ( $file in $required ) {
    $path = Join-Path $here $file
    if ( -not ( Test-Path -LiteralPath $path ) ) {
        Write-Host "FATAL: $file is missing from $here" -ForegroundColor 'Red'
        Write-Host 'All five CPS scripts must sit in the same folder.' -ForegroundColor 'Red'
        Start-Sleep -Seconds 20
        exit 1
    }
}

$script:CPSConfigCache = & ( Join-Path $here 'CPS-Config.ps1' )
. ( Join-Path $here 'CPS-AppCatalog.ps1' )
. ( Join-Path $here 'CPS-Download.ps1' )
. ( Join-Path $here 'CPS-Tasks.ps1' )
# Optional, so a stick part way through an update still builds; without it
# the "HP and Lenovo drivers" box simply reports that the step is unavailable.
if ( Test-Path -LiteralPath ( Join-Path $here 'CPS-Drivers.ps1' ) ) {
    . ( Join-Path $here 'CPS-Drivers.ps1' )
}


# ===========================================================================
# ELEVATION
# ===========================================================================

function Test-CPSAdmin {
    $id = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object System.Security.Principal.WindowsPrincipal( $id )
    return $pr.IsInRole( [System.Security.Principal.WindowsBuiltInRole]::Administrator )
}

if ( -not ( Test-CPSAdmin ) ) {
    Write-Host 'This needs to run as administrator. Asking for elevation...' -ForegroundColor 'Yellow'
    try {
        $argList = @(
            '-ExecutionPolicy', 'Bypass',
            '-NoProfile',
            '-File', "`"$PSCommandPath`"",
            '-Mode', $Mode
        )
        if ( $Unattended ) { $argList += '-Unattended' }
        if ( $SkipTweaks ) { $argList += '-SkipTweaks' }
        if ( $NoSelfUpdate ) { $argList += '-NoSelfUpdate' }

        # -WhatIf and -Apps MUST be forwarded too. Dropping -WhatIf turns a dry
        # run into a real deployment the moment elevation kicks in, which is the
        # single most dangerous thing this script could do. Dropping -Apps turns
        # "install just Chrome" into "install everything".
        if ( $WhatIf ) { $argList += '-WhatIf' }
        if ( $Apps )   { $argList += '-Apps'; $argList += ( $Apps -join ',' ) }

        # -Wait matters more than it looks. Without it this process returns
        # immediately, the menu that launched it prints "press any key", and
        # the real deployment runs in a DIFFERENT window - so whoever is
        # standing there sees a finished-looking prompt while a 20 minute job
        # is still going, and can happily start something else on top of it.
        $child = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb 'RunAs' -PassThru
        $child.WaitForExit()
        exit $child.ExitCode
    } catch {
        Write-Host ''
        Write-Host '   PERMISSION WAS REFUSED' -ForegroundColor 'Red'
        Write-Host ''
        Write-Host '   Nothing has been installed. This needs administrator' -ForegroundColor 'Yellow'
        Write-Host '   rights to put software on the laptop.' -ForegroundColor 'Yellow'
        Write-Host ''
        Write-Host '   Try again and choose Yes when Windows asks.' -ForegroundColor 'Yellow'
        Write-Host ''
        Start-Sleep -Seconds 20
        exit 1
    }
}


Initialize-CPSLog -LogDir $script:CPSConfigCache.LogDir

# Per-app installer logs go in a folder named after this run's log.
$script:CPSAppLogDir = $null
if ( $script:CPSLogFile ) {
    $script:CPSAppLogDir = Join-Path ( Split-Path -Parent $script:CPSLogFile ) `
                                     ( [System.IO.Path]::GetFileNameWithoutExtension( $script:CPSLogFile ) )
}

$kitVersion = 'unknown'
try { $kitVersion = ( Get-Content -LiteralPath ( Join-Path $here 'VERSION' ) -TotalCount 1 -ErrorAction Stop ).Trim() } catch { }
$winVersion = ''
try {
    $os = Get-CimInstance -ClassName 'Win32_OperatingSystem' -ErrorAction Stop
    $winVersion = "$( $os.Caption ) $( $os.Version )"
} catch { }
if ( $script:CPSLogFile ) {
    try {
        @(
            "Mode:      $Mode$( if ( $WhatIf ) { ' (WhatIf - nothing is changed)' } )"
            "Computer:  $env:COMPUTERNAME"
            "Windows:   $winVersion"
            "Kit:       $kitVersion, running from $here"
            "Installer output for each app: $script:CPSAppLogDir"
            ''
        ) | Out-File -FilePath $script:CPSLogFile -Append -Encoding 'UTF8'
    } catch { }
}


# ===========================================================================
# UPDATE THE STICK FIRST
# ===========================================================================
# A fresh build (-Mode Build, started by the answer file) tries to bring the
# stick's scripts up to date from GitHub before it does anything else, so
# the build - and every later build from this stick - uses the latest
# release. It uses Update-CPSKit.ps1, exactly as menu option 8 does, so it
# only replaces the kit's own files: never Software\, never CPS-Local.ps1
# (the passwords), never autounattend.xml.
#
# No internet, GitHub down, or anything goes wrong: it says so and the build
# carries on with the scripts already on the stick. If the scripts changed,
# this script starts the NEW Deploy-CPS.ps1 with the same options and hands
# over to it.
#
# Not for sub-hires: those are started from the menu, where option 8 is one
# key away, and the running menu could not be replaced underneath itself.
function Invoke-CPSBuildSelfUpdate {
    $updater = Join-Path $here 'Update-CPSKit.ps1'
    if ( -not ( Test-Path -LiteralPath $updater ) ) { return $false }
    if ( $script:CPSConfigCache.AutoUpdate -eq $false ) {
        Write-CPSLog 'Stick update skipped (AutoUpdate is off)' -Level 'SKIP'
        return $false
    }

    Write-CPSLog 'Checking GitHub for newer CPS scripts before the build...' -Level 'INFO'
    $online = $false
    try { $online = Test-CPSInternet -TimeoutSeconds 5 } catch { }
    if ( -not $online -and ( Get-Command 'Install-CPSWifiNetworks' -ErrorAction 'SilentlyContinue' ) ) {
        # Windows Setup normally joined a network already. If not, try the
        # stick's networks now (the Wi-Fi step later does no harm repeating it).
        try { Install-CPSWifiNetworks } catch { }
        try { $online = Test-CPSInternet -TimeoutSeconds 5 } catch { }
    }
    if ( -not $online ) {
        Write-CPSLog 'No internet - building with the scripts already on the stick' -Level 'SKIP'
        return $false
    }

    $versionFile = Join-Path $here 'VERSION'
    $commitFile  = Join-Path $here 'COMMIT'
    $before = ( Get-Content -LiteralPath $versionFile -Raw -ErrorAction 'SilentlyContinue' ) + '|' +
              ( Get-Content -LiteralPath $commitFile -Raw -ErrorAction 'SilentlyContinue' )

    # In its own process with a time limit: a stalled download must never hold
    # up a build.
    $proc = Start-Process -FilePath 'powershell.exe' -PassThru -NoNewWindow `
                          -ArgumentList @( '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$updater`"" )
    # Touch .Handle straight away: without it, a process started with
    # -PassThru reports an empty ExitCode once it has finished, and an
    # up-to-date stick was logged as "Stick update failed".
    $null = $proc.Handle
    if ( -not $proc.WaitForExit( 5 * 60 * 1000 ) ) {
        try { $proc.Kill() } catch { }
        Write-CPSLog 'Stick update took over 5 minutes - stopped it, building with the scripts on the stick' -Level 'WARN'
        return $false
    }
    if ( $null -ne $proc.ExitCode -and $proc.ExitCode -ne 0 ) {
        Write-CPSLog 'Stick update failed - building with the scripts already on the stick (option 8 tries again)' -Level 'WARN'
        return $false
    }

    $after = ( Get-Content -LiteralPath $versionFile -Raw -ErrorAction 'SilentlyContinue' ) + '|' +
             ( Get-Content -LiteralPath $commitFile -Raw -ErrorAction 'SilentlyContinue' )
    if ( $after -eq $before ) {
        Write-CPSLog 'The stick''s scripts are already the latest' -Level 'OK'
        return $false
    }

    # No menu is running during a build, so put the new menu in place now.
    $kitDir     = Split-Path -Parent $here
    $pendingCmd = Join-Path $kitDir 'CPS MENU.cmd.new'
    if ( Test-Path -LiteralPath $pendingCmd ) {
        try { Move-Item -LiteralPath $pendingCmd -Destination ( Join-Path $kitDir 'CPS MENU.cmd' ) -Force -ErrorAction 'Stop' } catch { }
    }
    # The new scripts may bring answer-file fixes for the NEXT build.
    $repair = Join-Path $here 'Repair-CPSAnswerFile.ps1'
    if ( Test-Path -LiteralPath $repair ) {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $repair | Out-Null
    }
    Write-CPSLog ( 'Stick updated to {0} - continuing the build with the new scripts' -f ( Get-Content -LiteralPath $versionFile -TotalCount 1 ).Trim() ) -Level 'OK'
    return $true
}

if ( $Mode -eq 'Build' -and -not $NoSelfUpdate -and -not $WhatIf ) {
    $updated = $false
    try { $updated = Invoke-CPSBuildSelfUpdate } catch {
        Write-CPSLog "Stick update check failed: $( $_.Exception.Message ) - carrying on" -Level 'WARN'
    }
    if ( $updated ) {
        $argList = @( '-ExecutionPolicy', 'Bypass', '-NoProfile', '-File', "`"$PSCommandPath`"", '-Mode', $Mode, '-NoSelfUpdate' )
        if ( $Unattended ) { $argList += '-Unattended' }
        if ( $SkipTweaks ) { $argList += '-SkipTweaks' }
        if ( $Apps )       { $argList += '-Apps'; $argList += ( $Apps -join ',' ) }
        $child = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -NoNewWindow -PassThru
        $child.WaitForExit()
        exit $child.ExitCode
    }
}

Write-Host ''
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host '   CPS DEPLOYMENT' -ForegroundColor 'Cyan'
Write-Host "   Mode: $Mode" -ForegroundColor 'Cyan'
Write-Host "   Computer: $env:COMPUTERNAME" -ForegroundColor 'Cyan'
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host ''


# ===========================================================================
# WORK OUT WHAT IS AVAILABLE
# ===========================================================================

$catalog = Get-CPSAppCatalog
$tweaks  = Get-CPSTweakCatalog

# Annotate every app with whether its installer is present and whether the
# app is already on this machine. The picker uses this to show status, and the
# install engine uses it to skip work.
foreach ( $app in $catalog ) {

    if ( $app.Key -eq 'Office' ) {
        $odt = Join-Path $script:OfficeDir 'setup.exe'
        $app.InstallerPath = $( if ( Test-Path -LiteralPath $odt ) { $odt } else { $null } )
    } else {
        $app.InstallerPath = Find-CPSInstaller -App $app
    }

    $app.Staged = [bool] $app.InstallerPath

    try {
        $app.AlreadyInstalled = [bool] ( & $app.Detect )
    } catch {
        $app.AlreadyInstalled = $false
    }
}


# ===========================================================================
# THE PICKER
# ===========================================================================

function Show-CPSPicker {
    <#
        .SYNOPSIS
        Shows the tick-box window and returns what the user chose.

        .OUTPUTS
        Hashtable with AppKeys and TweakKeys, or $null if the user cancelled.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [array] $Catalog,
        [Parameter(Mandatory)] [array] $Tweaks,
        [Parameter(Mandatory)] [string] $Mode,
        [int] $TimeoutSeconds = 0
    )

    Add-Type -AssemblyName 'System.Windows.Forms'
    Add-Type -AssemblyName 'System.Drawing'
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $subHire = ( $Mode -eq 'SubHire' )

    # -----------------------------------------------------------------------
    # Form
    # -----------------------------------------------------------------------
    $form                 = New-Object System.Windows.Forms.Form
    $form.Text            = 'CPS Deployment'
    $form.Size            = New-Object System.Drawing.Size( 940, 700 )
    $form.StartPosition   = 'CenterScreen'
    $form.FormBorderStyle = 'FixedDialog'
    $form.MaximizeBox     = $false
    $form.MinimizeBox     = $false
    $form.TopMost         = $true
    $form.BackColor       = [System.Drawing.Color]::White

    # -----------------------------------------------------------------------
    # Header
    # -----------------------------------------------------------------------
    $header           = New-Object System.Windows.Forms.Label
    $header.Text      = $( if ( $subHire ) { 'Sub-hire laptop setup' } else { 'New CPS machine setup' } )
    $header.Font      = New-Object System.Drawing.Font( 'Segoe UI', 16, [System.Drawing.FontStyle]::Bold )
    $header.Location  = New-Object System.Drawing.Point( 20, 15 )
    $header.Size      = New-Object System.Drawing.Size( 600, 30 )
    $form.Controls.Add( $header )

    $subHeader          = New-Object System.Windows.Forms.Label
    $subHeader.Text     = "$env:COMPUTERNAME   |   Tick what you want, then choose Start."
    $subHeader.Font     = New-Object System.Drawing.Font( 'Segoe UI', 9 )
    $subHeader.ForeColor = [System.Drawing.Color]::DimGray
    $subHeader.Location = New-Object System.Drawing.Point( 22, 47 )
    $subHeader.Size     = New-Object System.Drawing.Size( 700, 20 )
    $form.Controls.Add( $subHeader )

    # -----------------------------------------------------------------------
    # Software list
    # -----------------------------------------------------------------------
    $appBox          = New-Object System.Windows.Forms.GroupBox
    $appBox.Text     = ' Software '
    $appBox.Font     = New-Object System.Drawing.Font( 'Segoe UI', 9, [System.Drawing.FontStyle]::Bold )
    $appBox.Location = New-Object System.Drawing.Point( 20, 75 )
    $appBox.Size     = New-Object System.Drawing.Size( 470, 460 )
    $form.Controls.Add( $appBox )

    $appList              = New-Object System.Windows.Forms.CheckedListBox
    $appList.Location     = New-Object System.Drawing.Point( 12, 25 )
    $appList.Size         = New-Object System.Drawing.Size( 446, 420 )
    $appList.Font         = New-Object System.Drawing.Font( 'Segoe UI', 9, [System.Drawing.FontStyle]::Regular )
    $appList.CheckOnClick = $true
    $appList.BorderStyle  = 'None'
    $appBox.Controls.Add( $appList )

    # Fill it, grouped by category, with a status suffix on each line.
    $appIndexToKey = @{}
    $row = 0
    foreach ( $cat in @( 'Runtime', 'Core', 'AV', 'Audio', 'Office' ) ) {
        $inCat = $Catalog | Where-Object { $_.Category -eq $cat }
        if ( -not $inCat ) { continue }

        foreach ( $app in $inCat ) {
            $status = ''
            if ( $app.AlreadyInstalled ) {
                $status = '   [already installed]'
            } elseif ( -not $app.Staged ) {
                $status = '   [NOT ON USB]'
            }

            $appList.Items.Add( ( $app.Name + $status ) ) | Out-Null
            $appIndexToKey[ $row ] = $app.Key

            # Tick according to the mode's default, but never tick something
            # whose installer is missing - it would only fail later.
            $wantTicked = $( if ( $subHire ) { $app.SubHire } else { $app.Default } )
            if ( $wantTicked -and $app.Staged ) {
                $appList.SetItemChecked( $row, $true )
            }
            $row++
        }
    }

    # -----------------------------------------------------------------------
    # System settings list
    # -----------------------------------------------------------------------
    $tweakBox          = New-Object System.Windows.Forms.GroupBox
    $tweakBox.Text     = ' System settings '
    $tweakBox.Font     = New-Object System.Drawing.Font( 'Segoe UI', 9, [System.Drawing.FontStyle]::Bold )
    $tweakBox.Location = New-Object System.Drawing.Point( 505, 75 )
    $tweakBox.Size     = New-Object System.Drawing.Size( 395, 460 )
    $form.Controls.Add( $tweakBox )

    $tweakList              = New-Object System.Windows.Forms.CheckedListBox
    $tweakList.Location     = New-Object System.Drawing.Point( 12, 25 )
    $tweakList.Size         = New-Object System.Drawing.Size( 371, 420 )
    $tweakList.Font         = New-Object System.Drawing.Font( 'Segoe UI', 9 )
    $tweakList.CheckOnClick = $true
    $tweakList.BorderStyle  = 'None'
    $tweakBox.Controls.Add( $tweakList )

    $tweakIndexToKey = @{}
    $row = 0
    foreach ( $t in $Tweaks ) {
        $tweakList.Items.Add( $t.Name ) | Out-Null
        $tweakIndexToKey[ $row ] = $t.Key
        $wantTicked = $( if ( $subHire ) { $t.SubHire } else { $t.Default } )
        if ( $wantTicked ) { $tweakList.SetItemChecked( $row, $true ) }
        $row++
    }

    # -----------------------------------------------------------------------
    # Explanation panel - shows the Notes for whatever is highlighted
    # -----------------------------------------------------------------------
    $info                = New-Object System.Windows.Forms.Label
    $info.Location       = New-Object System.Drawing.Point( 22, 545 )
    $info.Size           = New-Object System.Drawing.Size( 878, 58 )
    $info.Font           = New-Object System.Drawing.Font( 'Segoe UI', 8.5 )
    $info.ForeColor      = [System.Drawing.Color]::FromArgb( 60, 60, 60 )
    $info.Text           = 'Click an item to see what it does.'
    $form.Controls.Add( $info )

    $appList.Add_SelectedIndexChanged( {
        $i = $appList.SelectedIndex
        if ( $i -ge 0 -and $appIndexToKey.ContainsKey( $i ) ) {
            $a = $Catalog | Where-Object { $_.Key -eq $appIndexToKey[ $i ] } | Select-Object -First 1
            if ( $a ) {
                $txt = $a.Notes
                if ( -not $a.Staged ) {
                    $txt = 'INSTALLER NOT FOUND ON THE USB. ' + $txt
                }
                $info.Text = $txt
            }
        }
    } )

    $tweakList.Add_SelectedIndexChanged( {
        $i = $tweakList.SelectedIndex
        if ( $i -ge 0 -and $tweakIndexToKey.ContainsKey( $i ) ) {
            $t = $Tweaks | Where-Object { $_.Key -eq $tweakIndexToKey[ $i ] } | Select-Object -First 1
            if ( $t ) { $info.Text = $t.Notes }
        }
    } )

    # -----------------------------------------------------------------------
    # Preset buttons
    # -----------------------------------------------------------------------
    function New-PresetButton {
        param( [string] $Text, [int] $X, [scriptblock] $OnClick )
        $b           = New-Object System.Windows.Forms.Button
        $b.Text      = $Text
        $b.Location  = New-Object System.Drawing.Point( $X, 612 )
        $b.Size      = New-Object System.Drawing.Size( 105, 30 )
        $b.Font      = New-Object System.Drawing.Font( 'Segoe UI', 8.5 )
        $b.FlatStyle = 'System'
        $b.Add_Click( $OnClick )
        $form.Controls.Add( $b )
        return $b
    }

    $null = New-PresetButton -Text 'Select all' -X 20 -OnClick {
        for ( $i = 0; $i -lt $appList.Items.Count; $i++ ) {
            $key = $appIndexToKey[ $i ]
            $a   = $Catalog | Where-Object { $_.Key -eq $key } | Select-Object -First 1
            $appList.SetItemChecked( $i, [bool] $a.Staged )
        }
        for ( $i = 0; $i -lt $tweakList.Items.Count; $i++ ) { $tweakList.SetItemChecked( $i, $true ) }
    }

    $null = New-PresetButton -Text 'Select none' -X 130 -OnClick {
        for ( $i = 0; $i -lt $appList.Items.Count; $i++ )   { $appList.SetItemChecked( $i, $false ) }
        for ( $i = 0; $i -lt $tweakList.Items.Count; $i++ ) { $tweakList.SetItemChecked( $i, $false ) }
    }

    $null = New-PresetButton -Text 'Apps only' -X 240 -OnClick {
        for ( $i = 0; $i -lt $appList.Items.Count; $i++ ) {
            $key = $appIndexToKey[ $i ]
            $a   = $Catalog | Where-Object { $_.Key -eq $key } | Select-Object -First 1
            $appList.SetItemChecked( $i, [bool] $a.Staged )
        }
        for ( $i = 0; $i -lt $tweakList.Items.Count; $i++ ) { $tweakList.SetItemChecked( $i, $false ) }
    }

    $null = New-PresetButton -Text 'Settings only' -X 350 -OnClick {
        for ( $i = 0; $i -lt $appList.Items.Count; $i++ ) { $appList.SetItemChecked( $i, $false ) }
        for ( $i = 0; $i -lt $tweakList.Items.Count; $i++ ) { $tweakList.SetItemChecked( $i, $true ) }
    }

    # -----------------------------------------------------------------------
    # Start / Cancel
    # -----------------------------------------------------------------------
    $startBtn           = New-Object System.Windows.Forms.Button
    $startBtn.Text      = 'Start'
    $startBtn.Location  = New-Object System.Drawing.Point( 700, 610 )
    $startBtn.Size      = New-Object System.Drawing.Size( 200, 34 )
    $startBtn.Font      = New-Object System.Drawing.Font( 'Segoe UI', 10, [System.Drawing.FontStyle]::Bold )
    $startBtn.FlatStyle = 'System'
    $startBtn.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $form.Controls.Add( $startBtn )
    $form.AcceptButton = $startBtn

    $cancelBtn           = New-Object System.Windows.Forms.Button
    $cancelBtn.Text      = 'Cancel'
    $cancelBtn.Location  = New-Object System.Drawing.Point( 590, 610 )
    $cancelBtn.Size      = New-Object System.Drawing.Size( 100, 34 )
    $cancelBtn.Font      = New-Object System.Drawing.Font( 'Segoe UI', 9 )
    $cancelBtn.FlatStyle = 'System'
    $cancelBtn.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $form.Controls.Add( $cancelBtn )
    $form.CancelButton = $cancelBtn

    # -----------------------------------------------------------------------
    # Countdown, so an unattended build carries on if nobody is at the laptop
    # -----------------------------------------------------------------------
    if ( $TimeoutSeconds -gt 0 ) {
        $script:remaining = $TimeoutSeconds
        $startBtn.Text = "Start  ($script:remaining)"

        $timer = New-Object System.Windows.Forms.Timer
        $timer.Interval = 1000
        $timer.Add_Tick( {
            $script:remaining--
            if ( $script:remaining -le 0 ) {
                $timer.Stop()
                $form.DialogResult = [System.Windows.Forms.DialogResult]::OK
                $form.Close()
            } else {
                $startBtn.Text = "Start  ($script:remaining)"
            }
        } )

        # Any interaction cancels the countdown - if someone is clearly there,
        # do not start under them mid-click.
        $stopCountdown = {
            if ( $timer.Enabled ) {
                $timer.Stop()
                $startBtn.Text = 'Start'
                $subHeader.Text = "$env:COMPUTERNAME   |   Countdown stopped. Choose Start when you are ready."
            }
        }
        $appList.Add_Click( $stopCountdown )
        $tweakList.Add_Click( $stopCountdown )

        $form.Add_Shown( { $timer.Start() } )
    }

    $form.Add_Shown( { $form.Activate() } )
    $result = $form.ShowDialog()

    if ( $result -ne [System.Windows.Forms.DialogResult]::OK ) {
        return $null
    }

    # -----------------------------------------------------------------------
    # Collect the ticks
    # -----------------------------------------------------------------------
    $chosenApps = @()
    for ( $i = 0; $i -lt $appList.Items.Count; $i++ ) {
        if ( $appList.GetItemChecked( $i ) ) { $chosenApps += $appIndexToKey[ $i ] }
    }

    $chosenTweaks = @()
    for ( $i = 0; $i -lt $tweakList.Items.Count; $i++ ) {
        if ( $tweakList.GetItemChecked( $i ) ) { $chosenTweaks += $tweakIndexToKey[ $i ] }
    }

    return @{ AppKeys = $chosenApps; TweakKeys = $chosenTweaks }
}


# ===========================================================================
# DECIDE WHAT TO DO
# ===========================================================================

# Fast drivers (test): Windows Setup may have told Windows Update to leave
# drivers alone. The end of this script undoes that; this timer does if the
# window is closed before then.
if ( Get-Command 'Register-CPSDriverHoldSafety' -ErrorAction SilentlyContinue ) { Register-CPSDriverHoldSafety }

$selectedAppKeys   = @()
$selectedTweakKeys = @()

if ( $Apps ) {
    # Explicit list on the command line wins over everything.
    $selectedAppKeys   = $Apps
    $selectedTweakKeys = @()
    Write-CPSLog "Installing only: $( $Apps -join ', ' )" -Level 'INFO'

} else {

    $showPicker = $true
    if ( $Unattended ) {
        $showPicker = $false
        Write-CPSLog 'Running unattended (-Unattended given)' -Level 'INFO'
    } elseif ( $Mode -eq 'Build' -and $script:CPSConfigCache.ZeroTouch ) {
        $showPicker = $false
        Write-CPSLog 'Running zero touch (ZeroTouch is $true in the settings)' -Level 'INFO'
    }

    if ( $showPicker ) {
        $timeout = 0
        if ( $Mode -eq 'Build' ) { $timeout = [int] $script:CPSConfigCache.PickerTimeoutSeconds }

        $choice = Show-CPSPicker -Catalog $catalog -Tweaks $tweaks -Mode $Mode -TimeoutSeconds $timeout

        if ( $null -eq $choice ) {
            Write-CPSLog 'Cancelled - nothing was changed.' -Level 'WARN'
            if ( Get-Command 'Resume-CPSDriverUpdates' -ErrorAction SilentlyContinue ) { $null = Resume-CPSDriverUpdates }
            Start-Sleep -Seconds 3
            exit 0
        }
        $selectedAppKeys   = $choice.AppKeys
        $selectedTweakKeys = $choice.TweakKeys

    } else {
        # No picker: take the defaults for this mode.
        foreach ( $app in $catalog ) {
            $want = $( if ( $Mode -eq 'SubHire' ) { $app.SubHire } else { $app.Default } )
            if ( $want -and $app.Staged ) { $selectedAppKeys += $app.Key }
        }
        foreach ( $t in $tweaks ) {
            $want = $( if ( $Mode -eq 'SubHire' ) { $t.SubHire } else { $t.Default } )
            if ( $want ) { $selectedTweakKeys += $t.Key }
        }
    }
}

if ( $SkipTweaks ) {
    $selectedTweakKeys = @()
    Write-CPSLog 'Skipping all system settings (-SkipTweaks given)' -Level 'INFO'
}


# ===========================================================================
# ONLINE TOP-UP
# ===========================================================================

$script:HaveInternet = $false

Write-Host ''
if ( $script:CPSConfigCache.OnlineTopUp -and -not $WhatIf ) {

    Write-Host '   MODE: online top-up enabled' -ForegroundColor 'Yellow'
    Write-CPSLog 'Checking for an internet connection...' -Level 'INFO'

    $script:HaveInternet = Test-CPSInternet -TimeoutSeconds ( [int] $script:CPSConfigCache.OnlineTestTimeoutSeconds )

    if ( $script:HaveInternet ) {
        Write-CPSLog 'Internet available. Anything missing from the USB, or older than 30 days, will be downloaded.' -Level 'WARN'
        Write-CPSLog 'Set OnlineTopUp = $false (menu option 6) to install purely from the USB.' -Level 'INFO'
    } else {
        Write-CPSLog 'No internet - installing from the USB copies.' -Level 'INFO'
    }

} else {
    Write-Host '   MODE: offline - installing from the USB only' -ForegroundColor 'Green'
    Write-CPSLog 'Offline mode. Nothing will be downloaded.' -Level 'OK'
}
Write-Host ''


function Update-CPSAppFromInternet {
    <#
        .SYNOPSIS
        Fills a gap from the internet - it does NOT refresh things that are
        already on the USB.

        .DESCRIPTION
        The whole point of caching installers on the USB is that a build does
        not depend on the network. So the rule here is deliberately strict:

          - Installer missing from the USB?  Download it.
          - Installer present but very old?  Download it, but only if it is
            older than OnlineTopUpMaxAgeDays (30 by default).
          - Otherwise?                       Use the USB copy. Always.

        Downloading a 200MB installer that is already sitting on the stick,
        while someone waits for a laptop in a loading bay, is not a feature.

        Any failure leaves the USB copy untouched - a top-up must never be able
        to break a build.
    #>
    param( [Parameter(Mandatory)] [hashtable] $App )

    if ( -not $script:HaveInternet ) { return $App.InstallerPath }
    if ( $App.Source.Type -in @( 'Manual', 'Office' ) ) { return $App.InstallerPath }

    $havePath = ( $App.InstallerPath -and ( Test-Path -LiteralPath $App.InstallerPath ) )

    # --- Decide whether it is worth going near the network at all ---
    if ( $havePath ) {

        $maxAge = 30
        if ( $script:CPSConfigCache.OnlineTopUpMaxAgeDays ) {
            $maxAge = [int] $script:CPSConfigCache.OnlineTopUpMaxAgeDays
        }

        # Prefer the refresh manifest over the file's own timestamp. Vendors set
        # Last-Modified headers to their build date, so a file downloaded this
        # morning can look weeks old on disk.
        $downloadedOn = $null
        $manifestPath = Join-Path $script:SoftwareDir 'refresh-manifest.json'
        if ( Test-Path -LiteralPath $manifestPath ) {
            try {
                $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
                if ( $manifest.$( $App.Key ) ) {
                    $downloadedOn = [datetime] $manifest.$( $App.Key )
                }
            } catch { }
        }
        if ( -not $downloadedOn ) {
            $downloadedOn = ( Get-Item -LiteralPath $App.InstallerPath ).LastWriteTime
        }

        $ageDays = ( ( Get-Date ) - $downloadedOn ).TotalDays

        if ( $ageDays -lt $maxAge -and -not $App.Source.AlwaysCheck ) {
            Write-CPSLog "$( $App.Name ): using the USB copy ($( [math]::Round( $ageDays ) ) days old)" -Level 'SKIP'
            return $App.InstallerPath
        }

        Write-CPSLog "$( $App.Name ): USB copy is $( [math]::Round( $ageDays ) ) days old - checking for a newer one" -Level 'INFO'
    } else {
        Write-CPSLog "$( $App.Name ): not on the USB - downloading it" -Level 'INFO'
    }

    try {
        # Never hunt for newer d&b versions during a build - a laptop in a
        # loading bay should not sit there probing a web server. That belongs
        # in the office refresh.
        $resolved = Resolve-CPSDownload -App $App -ProbeForNewer $false
        if ( -not $resolved -or -not $resolved.Url ) { return $App.InstallerPath }

        $dest = Join-Path $script:InstallersDir $App.File

        # GitHub gave the file's SHA-256: if the stick already has exactly
        # that build, there is nothing to download.
        if ( $resolved.Sha256 -and ( Test-CPSSameFile -Path $dest -Sha256 $resolved.Sha256 ) ) {
            Write-CPSLog "$( $App.Name ): the USB copy is the latest build" -Level 'SKIP'
            return $dest
        }

        # No checksum (an evergreen link such as Focusrite's): ask the server
        # how big the file is, as option 3 does. The same size means the same
        # release, so there is no point pulling it down again while someone
        # waits for the laptop. A server that will not say gets downloaded.
        if ( -not $resolved.Sha256 -and ( Test-Path -LiteralPath $dest ) ) {
            $remoteSize = Get-CPSRemoteSize -Url $resolved.Url
            if ( $remoteSize -and $remoteSize -eq ( Get-Item -LiteralPath $dest ).Length ) {
                Write-CPSLog "$( $App.Name ): the USB copy is the same size as the server's - using it" -Level 'SKIP'
                return $dest
            }
        }
        $r = Save-CPSDownload -Url $resolved.Url -Destination $dest -DisplayName $App.Name

        if ( $r.Success ) {
            Write-CPSLog "$( $App.Name ): downloaded ($( Format-CPSBytes $r.Bytes ))" -Level 'OK'
            return $dest
        }

        Write-CPSLog "$( $App.Name ): download failed, using the USB copy" -Level 'WARN'
        return $App.InstallerPath

    } catch {
        return $App.InstallerPath
    }
}


# ===========================================================================
# INSTALL ENGINE
# ===========================================================================

# Invoke-CPSInstaller lives in CPS-Tasks.ps1, so the kit's checks can run it.

function Get-CPSAppLogPath {
    <#
        Where one app's installer output goes. Each run gets a folder named
        after its main log, so the two sit side by side in C:\CPS\Logs:

            Deploy_2026-12-06_22-01-13.log          the run, step by step
            Deploy_2026-12-06_22-01-13\            one file per app
                ArrayCalc.log                       what the installer printed
                ArrayCalc.msi.log                   Windows Installer's own log
    #>
    param( [Parameter(Mandatory)] [string] $Key, [string] $Suffix = '.log' )

    if ( -not $script:CPSAppLogDir ) { return '' }
    try {
        if ( -not ( Test-Path -LiteralPath $script:CPSAppLogDir ) ) {
            New-Item -Path $script:CPSAppLogDir -ItemType 'Directory' -Force | Out-Null
        }
    } catch {
        return ''
    }
    return ( Join-Path $script:CPSAppLogDir ( $Key + $Suffix ) )
}

function Get-CPSMsiLogArgs {
    # msiexec's verbose log for this app, or nothing if there is nowhere to put it.
    param( [Parameter(Mandatory)] [string] $Key )
    $msiLog = Get-CPSAppLogPath -Key $Key -Suffix '.msi.log'
    if ( $msiLog ) { return " /l*v `"$msiLog`"" }
    return ''
}


function Install-CPSApp {
    param( [Parameter(Mandatory)] [hashtable] $App )

    $name = $App.Name

    # --- Already there? ---
    if ( $App.AlreadyInstalled ) {
        Write-CPSLog "$name is already installed" -Level 'SKIP'
        return @{ Key = $App.Key; Name = $name; Result = 'Already installed'; Level = 'SKIP' }
    }

    # --- Office goes down its own path ---
    if ( $App.Install.Type -eq 'office' ) {
        return Install-CPSOffice -App $App
    }

    # --- Top up from the internet if we can, then find the file ---
    $path = Update-CPSAppFromInternet -App $App
    if ( -not $path ) { $path = $App.InstallerPath }

    if ( -not $path -or -not ( Test-Path -LiteralPath $path ) ) {
        if ( $App.Source.Type -eq 'Manual' ) {
            if ( $App.Source.PageUrl ) {
                Write-CPSLog "$name - installer not on the USB. Download it from $( $App.Source.PageUrl ) and put it under Software\." -Level 'FAIL'
            } else {
                Write-CPSLog "$name - not on the USB. $( $App.Source.Instructions )" -Level 'FAIL'
            }
            return @{ Key = $App.Key; Name = $name; Result = 'Installer missing (manual download)'; Level = 'FAIL' }
        }
        Write-CPSLog "$name - no installer found on the USB. Run Refresh-Installers.ps1." -Level 'FAIL'
        return @{ Key = $App.Key; Name = $name; Result = 'Installer missing'; Level = 'FAIL' }
    }

    if ( $WhatIf ) {
        Write-CPSLog "WOULD INSTALL $name from $path" -Level 'INFO'
        return @{ Key = $App.Key; Name = $name; Result = 'Would install'; Level = 'INFO' }
    }

    Write-CPSLog "Installing $name from $path" -Level 'INFO'
    $rebootNeeded = $false
    $appLog = Get-CPSAppLogPath -Key $App.Key

    # {LogDir} in a catalogue switch becomes a folder for that installer's own
    # log files (ArrayCalc's bootstrapper takes /l <dir>).
    $appLogFolder = $env:TEMP
    if ( $script:CPSAppLogDir ) {
        $candidate = Join-Path $script:CPSAppLogDir $App.Key
        try {
            if ( -not ( Test-Path -LiteralPath $candidate ) ) { New-Item -Path $candidate -ItemType 'Directory' -Force | Out-Null }
            $appLogFolder = $candidate
        } catch { }
    }
    $expandArgs = { param( [string] $Text ) if ( $null -eq $Text ) { return '' } $Text.Replace( '{LogDir}', $appLogFolder ) }

    switch ( $App.Install.Type ) {

        # -------------------------------------------------------------------
        'msi' {
            # Note: NOT called $args - that is a PowerShell automatic variable
            # and assigning to it inside a function causes odd behaviour.
            $msiArgs = "/i `"$path`" $( $App.Install.Args )$( Get-CPSMsiLogArgs -Key $App.Key )"
            # Run from the folder the MSI is in, so anything it references
            # alongside itself resolves.
            $r = Invoke-CPSInstaller -FilePath 'msiexec.exe' -Arguments $msiArgs `
                                     -WorkingDirectory ( Split-Path -Parent $path ) -LogPath $appLog
            if ( $r.Success ) {
                $rebootNeeded = $r.RebootNeeded
            } else {
                Write-CPSLog "$name failed with exit code $( $r.ExitCode )" -Level 'FAIL'
                return @{ Key = $App.Key; Name = $name; Result = "Failed (code $( $r.ExitCode ))"; Level = 'FAIL' }
            }
        }

        # -------------------------------------------------------------------
        'exe' {
            $exeTimeout = 30
            if ( $App.Install.TimeoutMinutes ) { $exeTimeout = [int] $App.Install.TimeoutMinutes }
            $r = Invoke-CPSInstaller -FilePath $path -Arguments ( & $expandArgs $App.Install.Args ) -TimeoutMinutes $exeTimeout -LogPath $appLog
            if ( $r.Success ) {
                $rebootNeeded = $r.RebootNeeded
            } else {
                Write-CPSLog "$name failed with exit code $( $r.ExitCode )" -Level 'FAIL'
                return @{ Key = $App.Key; Name = $name; Result = "Failed (code $( $r.ExitCode ))"; Level = 'FAIL' }
            }
        }

        # -------------------------------------------------------------------
        # For vendors who do not document a silent switch. Try each in turn and
        # check afterwards whether the app actually appeared.
        # For vendors who do not document a silent switch. Each candidate is
        # tried in turn until the app actually appears.
        #
        # The danger here is running an installer twice. A second run against an
        # existing install opens the "Modify / Repair / Uninstall" maintenance
        # dialog and waits for a human. So between attempts this re-checks
        # thoroughly, and treats a timeout as "it is probably already installed"
        # rather than blindly trying the next switch.
        'exeTry' {
            $worked   = $false
            $attempts = @( $App.Install.ArgsList )
            $n = 0

            foreach ( $trySwitch in $attempts ) {
                $n++

                # Re-check before every attempt, including the first - the app
                # may already be present from a previous run.
                $already = $false
                try { $already = [bool] ( & $App.Detect ) } catch { }
                if ( $already ) {
                    Write-CPSLog "  already present - not running the installer again" -Level 'OK'
                    $worked = $true
                    break
                }

                Write-CPSLog "  attempt $n of $( $attempts.Count ): $trySwitch" -Level 'INFO'
                $r = Invoke-CPSInstaller -FilePath $path -Arguments ( & $expandArgs $trySwitch ) -TimeoutMinutes 15 -LogPath $appLog

                # Installers register themselves before the process fully exits,
                # so give Windows a moment before looking.
                Start-Sleep -Seconds 8

                $appeared = $false
                try { $appeared = [bool] ( & $App.Detect ) } catch { }

                if ( $appeared ) {
                    Write-CPSLog "  '$trySwitch' worked" -Level 'OK'
                    $worked = $true
                    $rebootNeeded = $r.RebootNeeded
                    break
                }

                if ( $r.TimedOut ) {
                    # It sat there waiting for input. Trying another switch would
                    # just open another dialog, so stop and tell the human.
                    Write-CPSLog "  the installer opened a dialog and waited for input - stopping rather than trying more switches" -Level 'WARN'
                    Write-CPSLog "  this usually means $name is ALREADY INSTALLED. Check the Start menu." -Level 'WARN'
                    return @{
                        Key = $App.Key; Name = $name
                        Result = 'Installer showed a dialog - check whether it is already installed'
                        Level = 'WARN'
                    }
                }
            }

            if ( -not $worked ) {
                Write-CPSLog "$name - none of the silent switches worked. Install it by hand, find the switch that works, and add it to the ArgsList in CPS-AppCatalog.ps1." -Level 'FAIL'
                return @{ Key = $App.Key; Name = $name; Result = 'No working silent switch - install by hand'; Level = 'FAIL' }
            }
        }

        # -------------------------------------------------------------------
        'zipmsi' {
            $tmp = Join-Path $env:TEMP ( 'CPSZip_' + [guid]::NewGuid().ToString( 'N' ) )
            try {
                New-Item -Path $tmp -ItemType 'Directory' -Force | Out-Null
                Add-Type -AssemblyName 'System.IO.Compression.FileSystem'

                # ExtractToDirectory THROWS on a corrupt or truncated archive, on
                # a .zip that is really a self-extracting exe, and on paths over
                # MAX_PATH. Install-CPSApp is called without a surrounding try,
                # and $ErrorActionPreference = 'Continue' does not catch a thrown
                # exception - so without this catch one bad download unwinds the
                # loop and abandons every remaining app in the build.
                try {
                    [System.IO.Compression.ZipFile]::ExtractToDirectory( $path, $tmp )
                } catch {
                    Write-CPSLog "$name - could not open the archive: $( $_.Exception.Message )" -Level 'FAIL'
                    Write-CPSLog "  the download at $path is probably corrupt or incomplete. Delete it and run CPS MENU.cmd option 3 again." -Level 'INFO'
                    return @{ Key = $App.Key; Name = $name; Result = 'Archive could not be opened'; Level = 'FAIL' }
                }

                $msi = Get-ChildItem -LiteralPath $tmp -Filter $App.Install.MsiName -File -Recurse -ErrorAction SilentlyContinue |
                       Select-Object -First 1

                # Fall back to any MSI in the archive if the expected name has changed.
                if ( -not $msi ) {
                    $msi = Get-ChildItem -LiteralPath $tmp -Filter '*.msi' -File -Recurse -ErrorAction SilentlyContinue |
                           Select-Object -First 1
                }

                if ( $msi ) {
                    $msiArgs = "/i `"$( $msi.FullName )`" $( $App.Install.Args )$( Get-CPSMsiLogArgs -Key $App.Key )"
                    # Run msiexec FROM the folder the MSI was extracted into, so
                    # an MSI that references .cab files beside it can find them.
                    $r = Invoke-CPSInstaller -FilePath 'msiexec.exe' -Arguments $msiArgs `
                                             -WorkingDirectory $msi.DirectoryName -LogPath $appLog
                    if ( $r.Success ) {
                        $rebootNeeded = $r.RebootNeeded
                    } else {
                        Write-CPSLog "$name failed with exit code $( $r.ExitCode )" -Level 'FAIL'
                        return @{ Key = $App.Key; Name = $name; Result = "Failed (code $( $r.ExitCode ))"; Level = 'FAIL' }
                    }
                } else {
                    # No MSI. Not necessarily a failure - d&b ship ArrayCalc as an
                    # executable inside the zip, and a real build failed here with
                    # "no MSI inside the archive" on an archive that installs
                    # perfectly well by hand.
                    #
                    # Look for an executable instead. Also accept a few odd
                    # extensions, because vendors do occasionally ship an
                    # installer as .exe_, .ex_ or similar to get it past email
                    # and download filters.
                    $exe = $null
                    foreach ( $pattern in @( '*.exe', '*.ex_', '*.exe_', '*.bin' ) ) {
                        $cands = @( Get-ChildItem -LiteralPath $tmp -Filter $pattern -File -Recurse -ErrorAction SilentlyContinue )
                        if ( $cands.Count -eq 0 ) { continue }

                        # Prefer something that looks like the installer rather
                        # than a bundled uninstaller or helper tool.
                        $exe = $cands |
                               Sort-Object -Property @{ Expression = {
                                    $fn = $_.Name
                                    if ( $fn -match 'uninst|unins|helper|vcredist|dotnet' ) { 3 }
                                    elseif ( $fn -match 'setup|install|arraycalc|r1' )      { 0 }
                                    else                                                   { 1 }
                               } }, @{ Expression = 'Length'; Descending = $true } |
                               Select-Object -First 1
                        if ( $exe ) { break }
                    }

                    if ( -not $exe ) {
                        # Log what IS in there, so the next run tells us what to
                        # do instead of just saying "nothing found".
                        $listing = @( Get-ChildItem -LiteralPath $tmp -File -Recurse -ErrorAction SilentlyContinue |
                                      Select-Object -First 25 |
                                      ForEach-Object { $_.FullName.Substring( $tmp.Length ).TrimStart('\') } )
                        Write-CPSLog "$name - no installer found inside the archive" -Level 'FAIL'
                        if ( $listing.Count -gt 0 ) {
                            Write-CPSLog "  archive contains: $( $listing -join ', ' )" -Level 'INFO'
                        } else {
                            Write-CPSLog '  the archive appears to be empty - the download is probably corrupt' -Level 'INFO'
                        }
                        return @{ Key = $App.Key; Name = $name; Result = 'No installer in archive'; Level = 'FAIL' }
                    }

                    # If the file has a disguised extension, copy it to .exe so
                    # Windows will actually run it.
                    $runPath = $exe.FullName
                    if ( $exe.Extension -ne '.exe' ) {
                        $runPath = [System.IO.Path]::ChangeExtension( $exe.FullName, '.exe' )
                        Copy-Item -LiteralPath $exe.FullName -Destination $runPath -Force
                        Write-CPSLog "  $( $exe.Name ) has a non-standard extension - running it as $( Split-Path -Leaf $runPath )" -Level 'INFO'
                    }

                    Write-CPSLog "  no MSI in the archive, trying the executable: $( $exe.Name )" -Level 'INFO'

                    # Try the usual silent switches in turn. This deliberately
                    # mirrors the exeTry install type above, including the bits
                    # that look like padding but are not:
                    #
                    #   -TimeoutMinutes 15  - without a timeout, an installer that
                    #     opens a dialog blocks for the default 30 minutes, four
                    #     times over. That is two hours of a build sitting on a
                    #     hidden window at a venue.
                    #   Start-Sleep 8       - installers finish registering after
                    #     the process exits. Looking too early declares failure
                    #     and fires the NEXT switch at an already-installed
                    #     product, which is what opens the Modify/Repair dialog.
                    #   $r.TimedOut         - stop rather than trying more.
                    #   $r.Success fallback - if the app has no Detect block we
                    #     have nothing to test, so trust the exit code.
                    # Order matters - cheapest and most common first.
                    #   /S            NSIS
                    #   /q, /quiet    MSI wrappers and most vendor bootstrappers
                    #   /VERYSILENT   Inno Setup
                    #   /s /v"/qn"    InstallShield
                    # /q was missing from this list entirely, which is why
                    # d&b's ArrayCalc bootstrapper failed every attempt and
                    # printed its usage four times.
                    $switches = @(
                        '/S'
                        '/q'
                        '/quiet'
                        '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART'
                        '/s /v"/qn"'
                        '/quiet /norestart'
                    )
                    if ( $App.Install.ExeArgsList ) { $switches = @( $App.Install.ExeArgsList ) }

                    $installed = $false
                    foreach ( $sw in $switches ) {
                        Write-CPSLog "  trying: $sw" -Level 'INFO'
                        $r = Invoke-CPSInstaller -FilePath $runPath -Arguments ( & $expandArgs $sw ) -TimeoutMinutes 15 -LogPath $appLog
                        Start-Sleep -Seconds 8

                        $appeared = $false
                        if ( $App.Detect ) {
                            try { $appeared = [bool] ( & $App.Detect ) } catch { }
                        } else {
                            $appeared = [bool] $r.Success
                        }

                        if ( $appeared ) {
                            Write-CPSLog "  '$sw' worked" -Level 'OK'
                            $installed    = $true
                            $rebootNeeded = $r.RebootNeeded
                            break
                        }

                        if ( $r.TimedOut ) {
                            Write-CPSLog "  the installer opened a dialog and waited for input - stopping rather than trying more switches" -Level 'WARN'
                            Write-CPSLog "  this usually means $name is ALREADY INSTALLED. Check the Start menu." -Level 'WARN'
                            return @{
                                Key = $App.Key; Name = $name
                                Result = 'Installer showed a dialog - check whether it is already installed'
                                Level = 'WARN'
                            }
                        }
                    }

                    if ( -not $installed ) {
                        Write-CPSLog "$name - none of the silent switches worked on $( $exe.Name ). Install it by hand, find the switch that works, and add an ExeArgsList to its Install block in CPS-AppCatalog.ps1." -Level 'FAIL'
                        return @{ Key = $App.Key; Name = $name; Result = 'No working silent switch - install by hand'; Level = 'FAIL' }
                    }
                }
            } finally {
                Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
            }
        }

        # -------------------------------------------------------------------
        # No installer: copy the program into Program Files and give it a
        # Start menu entry (see Install-CPSPortableApp in CPS-Tasks.ps1).
        'portable' {
            $r = Install-CPSPortableApp -Source $path -ExeName $App.Install.ExeName `
                                        -Folder $App.Install.Folder -LogPath $appLog
            if ( -not $r.Success ) {
                Write-CPSLog "$name could not be copied - $( $r.Error )" -Level 'FAIL'
                return @{ Key = $App.Key; Name = $name; Result = 'Copy failed'; Level = 'FAIL' }
            }
            Write-CPSLog "  copied to $( $r.Path )" -Level 'INFO'
            if ( $App.Install.Shortcut ) {
                New-CPSAllUsersShortcut -Target $r.Path -Name $App.Install.Shortcut
            }
        }

        default {
            Write-CPSLog "$name - unknown install type '$( $App.Install.Type )'" -Level 'FAIL'
            return @{ Key = $App.Key; Name = $name; Result = 'Unknown install type'; Level = 'FAIL' }
        }
    }

    # --- Confirm it really is there now ---
    Start-Sleep -Seconds 2
    $confirmed = $false
    try { $confirmed = [bool] ( & $App.Detect ) } catch { }

    if ( $confirmed ) {
        Write-CPSLog "$name installed" -Level 'OK'

        # --- Optional tidy-up step, defined per app in the catalogue ---------
        #
        # Some installers get the files onto the machine but leave the rest of
        # the job undone. Spotify is the example: the only way to install it
        # from an elevated session is /extract, which writes the program folder
        # and nothing else - no Start menu entry, no shortcuts.
        #
        # Anything here runs ONLY after detection has confirmed the install, so
        # it can assume the application is really present. A failure does not
        # fail the install (a missing shortcut is not worth that), but it does
        # turn the app's line into a warning, so it is seen: the Focusrite
        # driver check uses this to report a driver that did not go on.
        $level = 'OK'
        if ( $App.PostInstall ) {
            try {
                & $App.PostInstall
            } catch {
                Write-CPSLog "  $name installed, but its after-install step failed - $( $_.Exception.Message )" -Level 'WARN'
                $level = 'WARN'
            }
        }

        $res = 'Installed'
        if ( $level -eq 'WARN' ) { $res = 'Installed, with a warning' }
        if ( $rebootNeeded ) { $res += ' (reboot pending)' }
        return @{ Key = $App.Key; Name = $name; Result = $res; Level = $level }
    }

    # The installer said it succeeded but we cannot find the app. Usually means
    # the detection path in the catalogue is wrong, not that the install failed.
    Write-CPSLog "$name - installer reported success but the app was not found where expected. Check it by hand." -Level 'WARN'
    return @{ Key = $App.Key; Name = $name; Result = 'Installed but not detected - verify'; Level = 'WARN' }
}


function Install-CPSOffice {
    <#
        Microsoft 365 via the Office Deployment Tool.

        Reads the product ID, channel and language from CPS-Config.ps1 and
        writes a fresh configuration.xml every time, so changing the config file
        is all you ever need to do.
    #>
    param( [Parameter(Mandatory)] [hashtable] $App )

    $name = 'Microsoft 365 Apps'
    $odt  = Join-Path $script:OfficeDir 'setup.exe'

    if ( -not ( Test-Path -LiteralPath $odt ) ) {
        Write-CPSLog "$name - the Office Deployment Tool is not on the USB. Run Refresh-Installers.ps1 to fetch it." -Level 'FAIL'
        return @{ Key = 'Office'; Name = $name; Result = 'ODT missing'; Level = 'FAIL' }
    }

    $cfg = $script:CPSConfigCache

    $excludes = ''
    foreach ( $x in $cfg.OfficeExcludeApps ) {
        $excludes += "      <ExcludeApp ID=`"$x`" />`r`n"
    }

    # If the payload was cached by the refresh script, install from it. If not,
    # ODT will pull it from Microsoft, which needs internet.
    $sourceAttr = ''
    $dataDir = Join-Path $script:OfficeDir 'Office\Data'
    if ( Test-Path -LiteralPath $dataDir ) {
        $sourceAttr = " SourcePath=`"$script:OfficeDir`""
        Write-CPSLog 'Installing Office from the cached payload on the USB' -Level 'INFO'
    } else {
        if ( -not $script:HaveInternet ) {
            Write-CPSLog "$name - no cached payload on the USB and no internet. Skipping." -Level 'FAIL'
            return @{ Key = 'Office'; Name = $name; Result = 'No payload and no internet'; Level = 'FAIL' }
        }
        Write-CPSLog 'No cached Office payload - downloading from Microsoft (this takes a while)' -Level 'WARN'
    }

    # ODT writes its own logs (named after the computer) into this folder.
    $officeLogDir = $( if ( $script:CPSAppLogDir ) { $script:CPSAppLogDir } else { 'C:\CPS\Logs' } )
    if ( -not ( Test-Path -LiteralPath $officeLogDir ) ) {
        try { New-Item -Path $officeLogDir -ItemType 'Directory' -Force | Out-Null } catch { $officeLogDir = 'C:\CPS\Logs' }
    }

    $xml = @"
<Configuration ID="CPS-Deploy">
  <Add OfficeClientEdition="$( $cfg.OfficeEdition )" Channel="$( $cfg.OfficeChannel )" AllowCdnFallback="TRUE"$sourceAttr>
    <Product ID="$( $cfg.OfficeProductId )">
      <Language ID="$( $cfg.OfficeLanguage )" />
$excludes    </Product>
  </Add>
  <Updates Enabled="TRUE" Channel="$( $cfg.OfficeChannel )" />
  <Display Level="None" AcceptEULA="TRUE" />
  <Property Name="FORCEAPPSHUTDOWN" Value="TRUE" />
  <Property Name="SharedComputerLicensing" Value="0" />
  <Property Name="PinIconsToTaskbar" Value="FALSE" />
  <Logging Level="Standard" Path="$officeLogDir" />
</Configuration>
"@

    $cfgPath = Join-Path $script:OfficeDir 'CPS-configuration.xml'
    try {
        Set-Content -LiteralPath $cfgPath -Value $xml -Encoding 'UTF8' -Force
    } catch {
        # The USB might be read-only. Fall back to a local temp copy.
        $cfgPath = Join-Path $env:TEMP 'CPS-configuration.xml'
        Set-Content -LiteralPath $cfgPath -Value $xml -Encoding 'UTF8' -Force
    }

    if ( $WhatIf ) {
        Write-CPSLog "WOULD INSTALL Office using $cfgPath" -Level 'INFO'
        return @{ Key = 'Office'; Name = $name; Result = 'Would install'; Level = 'INFO' }
    }

    Write-CPSLog 'Installing Microsoft 365 - this is the slow one, allow 10-25 minutes' -Level 'INFO'
    if ( $script:CPSProgress ) { $script:CPSProgress.Status += '  (the slow one - allow 10-25 minutes)' }
    $r = Invoke-CPSInstaller -FilePath $odt -Arguments "/configure `"$cfgPath`"" -TimeoutMinutes 90 `
                             -LogPath ( Get-CPSAppLogPath -Key 'Office' )

    Start-Sleep -Seconds 3
    $confirmed = $false
    try { $confirmed = [bool] ( & $App.Detect ) } catch { }

    if ( $confirmed ) {
        Write-CPSLog 'Microsoft 365 installed. Sign in with the CPS Microsoft account to activate.' -Level 'OK'
        return @{ Key = 'Office'; Name = $name; Result = 'Installed - needs sign-in to activate'; Level = 'OK' }
    }

    Write-CPSLog "Microsoft 365 did not install (exit code $( $r.ExitCode )). The Office Deployment Tool's own logs are in $officeLogDir." -Level 'FAIL'
    return @{ Key = 'Office'; Name = $name; Result = "Failed (code $( $r.ExitCode ))"; Level = 'FAIL' }
}


# ===========================================================================
# RUN IT
# ===========================================================================

$results     = @()
$tweakResults = @()
$startTime   = Get-Date

# Make sure C:\CPS exists before anything tries to log or record into it.
if ( -not $WhatIf ) { New-CPSFolders }

# Each app and each setting is one step. While a step runs, the details go to
# the log file only and the progress bar says what is happening; when it ends
# the console gets ONE line with the result and how long it took, plus any
# warning or failure underneath it.
function Get-CPSStepResult {
    # Install-CPSApp returns a hashtable, but anything an installer helper or a
    # PostInstall block lets slip into the pipeline comes back with it. Keep
    # only the result itself.
    param( $Output, [string] $Name )
    $r = @( $Output | Where-Object { $_ -is [hashtable] -and $_.ContainsKey( 'Result' ) } ) | Select-Object -Last 1
    if ( -not $r ) { $r = @{ Name = $Name; Result = 'No result reported - check the log'; Level = 'WARN' } }
    return $r
}

# --- Software ---------------------------------------------------------------
if ( $selectedAppKeys.Count -gt 0 ) {
    Write-Host ''
    Write-Host '  --- SOFTWARE ---' -ForegroundColor 'Cyan'
    Write-Host ''

    # Keep catalogue order so the runtime goes on before OBS needs it.
    # The @() matters: with a single result the pipeline returns a bare object
    # rather than an array, and .Count then behaves inconsistently.
    $toInstall = @( $catalog | Where-Object { $selectedAppKeys -contains $_.Key } )
    $total     = $toInstall.Count

    $n = 0
    foreach ( $app in $toInstall ) {
        $n++
        $counter = '{0}/{1}' -f $n, $total

        # Percent is what is DONE, so the bar is not full while the last app
        # is still installing.
        $script:CPSProgress = @{
            Id       = 1
            Activity = 'Installing software'
            Status   = "$counter  $( $app.Name )"
            Percent  = [int] ( 100 * ( $n - 1 ) / $total )
        }
        Write-Progress -Id 1 -Activity 'Installing software' -Status $script:CPSProgress.Status `
                       -PercentComplete $script:CPSProgress.Percent -CurrentOperation 'Starting'

        Start-CPSStep -Label "$counter  $( $app.Name )"
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        try {
            $res = Get-CPSStepResult -Output ( Install-CPSApp -App $app ) -Name $app.Name
        } catch {
            # Nothing in one app's install should be able to stop the rest.
            Write-CPSLog "$( $app.Name ) - stopped with an error: $( $_.Exception.Message )" -Level 'FAIL'
            $res = @{ Key = $app.Key; Name = $app.Name; Result = 'Stopped with an error - see the log'; Level = 'FAIL' }
        }
        $clock.Stop()
        $res.Seconds = [int] $clock.Elapsed.TotalSeconds

        $detail = ''
        $appLogFile = Get-CPSAppLogPath -Key $app.Key
        if ( $appLogFile -and ( Test-Path -LiteralPath $appLogFile ) ) { $detail = $appLogFile }
        $res.Detail = $detail

        Show-CPSStepLine -Counter $counter -Name $app.Name -Level $res.Level -Result $res.Result `
                         -Elapsed $clock.Elapsed -DetailPath $detail
        $results += $res
    }
    $script:CPSProgress = $null
    Write-Progress -Id 1 -Activity 'Installing software' -Completed
} else {
    Write-CPSLog 'No software selected' -Level 'INFO'
}

# --- System settings --------------------------------------------------------
if ( $selectedTweakKeys.Count -gt 0 -and -not $WhatIf ) {
    Write-Host ''
    Write-Host '  --- SYSTEM SETTINGS ---' -ForegroundColor 'Cyan'
    Write-Host ''

    $toRun = @( $tweaks | Where-Object { $selectedTweakKeys -contains $_.Key } )
    $total = $toRun.Count

    $n = 0
    foreach ( $t in $toRun ) {
        $n++
        $counter = '{0}/{1}' -f $n, $total
        $script:CPSProgress = @{
            Id       = 2
            Activity = 'Applying settings'
            Status   = "$counter  $( $t.Name )"
            Percent  = [int] ( 100 * ( $n - 1 ) / $total )
        }
        Write-Progress -Id 2 -Activity 'Applying settings' -Status $script:CPSProgress.Status `
                       -PercentComplete $script:CPSProgress.Percent

        Start-CPSStep -Label "$counter  $( $t.Name )"
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        try {
            # Out-Null: commands inside a setting that write to the pipeline
            # would otherwise print straight onto the build screen.
            & $t.Action | Out-Null
            $res = @{ Name = $t.Name; Result = 'Applied'; Level = 'OK' }
        } catch {
            Write-CPSLog "$( $t.Name ) failed - $( $_.Exception.Message )" -Level 'FAIL'
            $res = @{ Name = $t.Name; Result = "Failed: $( $_.Exception.Message )"; Level = 'FAIL' }
        }
        $clock.Stop()
        $res.Seconds = [int] $clock.Elapsed.TotalSeconds

        # A setting that "worked" but logged a warning on the way says so.
        if ( $res.Level -eq 'OK' -and $script:CPSConsoleHeld -and
             @( $script:CPSConsoleHeld | Where-Object { $_.Level -in @( 'WARN', 'FAIL' ) } ).Count -gt 0 ) {
            $res.Level  = 'WARN'
            $res.Result = 'Applied, with warnings'
        }

        Show-CPSStepLine -Counter $counter -Name $t.Name -Level $res.Level -Result $res.Result -Elapsed $clock.Elapsed
        $tweakResults += $res
    }
    $script:CPSProgress = $null
    Write-Progress -Id 2 -Activity 'Applying settings' -Completed
}


# The drivers are done, so Windows Update may look after them from here on.
if ( ( Get-Command 'Resume-CPSDriverUpdates' -ErrorAction SilentlyContinue ) -and ( Resume-CPSDriverUpdates ) ) {
    Write-CPSLog 'Windows Update can install drivers again' -Level 'INFO'
}


# ===========================================================================
# REPORT
# ===========================================================================

$elapsed = ( Get-Date ) - $startTime

$ok      = @( $results | Where-Object { $_.Level -eq 'OK' } )
$skipped = @( $results | Where-Object { $_.Level -eq 'SKIP' } )
$warned  = @( $results | Where-Object { $_.Level -eq 'WARN' } )
$failed  = @( $results | Where-Object { $_.Level -eq 'FAIL' } )
$tweakProblems = @( $tweakResults | Where-Object { $_.Level -in @( 'WARN', 'FAIL' ) } )
$attention     = @( $failed ) + @( $warned ) + @( $tweakProblems )

# The same summary goes on screen and into the log, top and bottom.
$summary = New-Object System.Collections.Generic.List[object]   # @{ Text; Colour }
function Add-SummaryLine { param( [string] $Text = '', [string] $Colour = 'Gray' ) $summary.Add( @{ Text = $Text; Colour = $Colour } ) }

$overall = $( if ( $failed.Count -gt 0 -or @( $tweakResults | Where-Object { $_.Level -eq 'FAIL' } ).Count -gt 0 ) { 'FINISHED WITH FAILURES' }
              elseif ( $attention.Count -gt 0 ) { 'FINISHED WITH WARNINGS' }
              else { 'FINISHED OK' } )
$overallColour = $( switch -Wildcard ( $overall ) { '*FAILURES' { 'Red' } '*WARNINGS' { 'Yellow' } default { 'Green' } } )

Add-SummaryLine '  ================================================' 'Cyan'
Add-SummaryLine "   DEPLOYMENT SUMMARY - $overall" $overallColour
Add-SummaryLine '  ================================================' 'Cyan'
Add-SummaryLine ( '   {0}   {1}   mode {2}   kit {3}   took {4}' -f $env:COMPUTERNAME, ( Get-Date -Format 'yyyy-MM-dd HH:mm' ), $Mode, $kitVersion, ( Format-CPSDuration $elapsed ) ) 'DarkGray'
Add-SummaryLine

$colourOf = { param( $Level ) switch ( $Level ) { 'OK' { 'Green' } 'WARN' { 'Yellow' } 'FAIL' { 'Red' } default { 'DarkGray' } } }

if ( $results.Count -gt 0 ) {
    Add-SummaryLine '   SOFTWARE' 'Cyan'
    foreach ( $r in $results ) {
        $time = $( if ( $null -ne $r.Seconds ) { Format-CPSDuration ( [TimeSpan]::FromSeconds( $r.Seconds ) ) } else { '' } )
        Add-SummaryLine ( '   {0,-4}  {1,-36} {2,6}  {3}' -f $r.Level, $r.Name, $time, $r.Result ) ( & $colourOf $r.Level )
    }
    Add-SummaryLine
}
if ( $tweakResults.Count -gt 0 ) {
    Add-SummaryLine '   SETTINGS' 'Cyan'
    foreach ( $r in $tweakResults ) {
        $time = Format-CPSDuration ( [TimeSpan]::FromSeconds( [int] $r.Seconds ) )
        Add-SummaryLine ( '   {0,-4}  {1,-36} {2,6}  {3}' -f $r.Level, $r.Name, $time, $r.Result ) ( & $colourOf $r.Level )
    }
    Add-SummaryLine
}

Add-SummaryLine ( '   Installed: {0}    Already there: {1}    Warnings: {2}    Failed: {3}' -f `
    $ok.Count, $skipped.Count, ( $warned.Count + @( $tweakProblems | Where-Object { $_.Level -eq 'WARN' } ).Count ),
    ( $failed.Count + @( $tweakProblems | Where-Object { $_.Level -eq 'FAIL' } ).Count ) ) 'White'
Add-SummaryLine

if ( $attention.Count -gt 0 ) {
    Add-SummaryLine '   THESE NEED ATTENTION:' 'Red'
    foreach ( $f in $attention ) {
        Add-SummaryLine "     - $( $f.Name ): $( $f.Result )" ( & $colourOf $f.Level )
        if ( $f.Detail ) { Add-SummaryLine "         installer output: $( $f.Detail )" 'DarkGray' }
    }
    Add-SummaryLine '     Search this log for the app''s name to see each step it took.' 'DarkGray'
    Add-SummaryLine
}

Add-SummaryLine ( '   Log:             {0}' -f $script:CPSLogFile ) 'DarkGray'
if ( $script:CPSAppLogDir -and ( Test-Path -LiteralPath $script:CPSAppLogDir ) ) {
    Add-SummaryLine ( '   Installer logs:  {0}' -f $script:CPSAppLogDir ) 'DarkGray'
}

Write-Host ''
foreach ( $l in $summary ) { Write-Host $l.Text -ForegroundColor $l.Colour }
Write-Host ''

# Into the log: at the END (where it was written) and at the TOP (where anyone
# opening the file looks first). Written to a new file and swapped in, so a
# failure part-way can never lose the log.
if ( $script:CPSLogFile -and ( Test-Path -LiteralPath $script:CPSLogFile ) -and -not $WhatIf ) {
    try {
        $summaryText = ( @( $summary | ForEach-Object { $_.Text } ) -join "`r`n" )
        $body        = [System.IO.File]::ReadAllText( $script:CPSLogFile )
        $tmpLog      = $script:CPSLogFile + '.tmp'
        $full        = $summaryText + "`r`n`r`n  ---- Full detail of the run follows ----`r`n`r`n" + $body.TrimEnd() + "`r`n`r`n" + $summaryText + "`r`n"
        [System.IO.File]::WriteAllText( $tmpLog, $full, ( New-Object System.Text.UTF8Encoding( $true ) ) )
        Move-Item -LiteralPath $tmpLog -Destination $script:CPSLogFile -Force
    } catch {
        try { $summary | ForEach-Object { $_.Text } | Out-File -FilePath $script:CPSLogFile -Append -Encoding 'UTF8' } catch { }
    }
}

# Leave the window up long enough to be read if a human is standing there.
#
# This must never block indefinitely. A fresh build runs as "-Mode Build" with
# no -Unattended, and ZeroTouch ships as $false, so the old unbounded ReadKey
# was reached on EVERY zero-touch build - the install finished but the console
# sat waiting for a keypress that nobody was there to press. So: wait for a key
# if someone presses one, but give up after a couple of minutes either way.
#
# IsOutputRedirected is the other half of it. At first logon the answer file
# runs this with all output piped to C:\CPS\Logs\CPS-FirstLogon.log, so the
# "press any key" line is written to a file nobody is reading. Pausing there
# would be two minutes of a blank screen at a venue. If output is redirected,
# nobody is watching - don't pause at all.
if ( -not $Unattended -and -not $script:CPSConfigCache.ZeroTouch -and -not [Console]::IsOutputRedirected ) {
    $pauseSeconds = 120
    Write-Host "   Press any key to close (closes on its own in $pauseSeconds seconds)..." -ForegroundColor 'DarkGray'
    try {
        $deadline = ( Get-Date ).AddSeconds( $pauseSeconds )
        while ( ( Get-Date ) -lt $deadline ) {
            if ( $Host.UI.RawUI.KeyAvailable ) {
                $null = $Host.UI.RawUI.ReadKey( 'NoEcho,IncludeKeyDown' )
                break
            }
            Start-Sleep -Milliseconds 250
        }
    } catch {
        # No interactive console (KeyAvailable is not supported on every host).
        Start-Sleep -Seconds 30
    }
} else {
    Start-Sleep -Seconds 15
}
