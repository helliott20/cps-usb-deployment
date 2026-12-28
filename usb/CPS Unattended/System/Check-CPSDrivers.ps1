<#
    Check-CPSDrivers.ps1
    --------------------
    Checks an HP laptop's drivers and brings them up to date, on a laptop
    that is already set up. Behind CPS MENU.cmd option D.

    The build installs HP's drivers once. This is for afterwards: a laptop
    back from a job with the sound playing up again, a Windows update that
    replaced a driver, or just checking a laptop before it goes out.

      1. Asks HP Image Assistant what this laptop is missing (a minute or
         two, nothing is installed).
      2. Shows the list, and any device Windows has no working driver for.
      3. If anything is missing, asks before installing it.

    Needs internet. Does nothing useful on a laptop that is not an HP.
    Everything is logged to C:\CPS\Logs\Drivers_<date>.log, with HP's own
    report alongside in an HPIA_<date> folder.

    USAGE
    -----
        CPS MENU.cmd -> D                 the normal way
        .\Check-CPSDrivers.ps1 -ListOnly  check, never install
        .\Check-CPSDrivers.ps1 -Yes       install without asking
#>

[CmdletBinding()]
param(
    [switch] $ListOnly,
    [switch] $Yes
)

$ErrorActionPreference = 'Continue'

$here = Split-Path -Parent $PSCommandPath
$script:CPSConfigCache = & ( Join-Path $here 'CPS-Config.ps1' )
. ( Join-Path $here 'CPS-AppCatalog.ps1' )
. ( Join-Path $here 'CPS-Download.ps1' )
. ( Join-Path $here 'CPS-Tasks.ps1' )
. ( Join-Path $here 'CPS-Drivers.ps1' )


# ===========================================================================
# ELEVATION
# ===========================================================================
$id = [System.Security.Principal.WindowsIdentity]::GetCurrent()
$pr = New-Object System.Security.Principal.WindowsPrincipal( $id )
if ( -not $pr.IsInRole( [System.Security.Principal.WindowsBuiltInRole]::Administrator ) ) {
    Write-Host 'This needs to run as administrator. Asking for permission...' -ForegroundColor 'Yellow'
    try {
        $argList = @( '-ExecutionPolicy', 'Bypass', '-NoProfile', '-File', "`"$PSCommandPath`"" )
        if ( $ListOnly ) { $argList += '-ListOnly' }
        if ( $Yes )      { $argList += '-Yes' }
        $child = Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -Verb 'RunAs' -PassThru
        $child.WaitForExit()
        exit $child.ExitCode
    } catch {
        Write-Host ''
        Write-Host '   PERMISSION WAS REFUSED - nothing has been changed.' -ForegroundColor 'Red'
        Write-Host '   Try again and choose Yes when Windows asks.' -ForegroundColor 'Yellow'
        Write-Host ''
        Start-Sleep -Seconds 15
        exit 1
    }
}


# ===========================================================================
# LOG
# ===========================================================================
$logDir = 'C:\CPS\Logs'
if ( $script:CPSConfigCache.LogDir ) { $logDir = $script:CPSConfigCache.LogDir }
Initialize-CPSLog -LogDir $logDir
# Initialize-CPSLog names its file Deploy_<date>; give this one its own name
# so it is easy to find among the build logs.
if ( $script:CPSLogFile -and ( Test-Path -LiteralPath $script:CPSLogFile ) ) {
    $newLog = Join-Path ( Split-Path -Parent $script:CPSLogFile ) ( ( Split-Path -Leaf $script:CPSLogFile ) -replace '^Deploy_', 'Drivers_' )
    try {
        Move-Item -LiteralPath $script:CPSLogFile -Destination $newLog -Force -ErrorAction Stop
        $script:CPSLogFile = $newLog
    } catch { }
}

Write-Host ''
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host '   CPS - CHECK HP / LENOVO DRIVERS' -ForegroundColor 'Cyan'
Write-Host "   $env:COMPUTERNAME" -ForegroundColor 'Cyan'
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host ''

# This option is a deliberate request, so run it even if the build step has
# been switched off for this stick.
$script:CPSConfigCache.HPDrivers     = $true
$script:CPSConfigCache.LenovoDrivers = $true

$hw = Get-CPSHardwareInfo
$maker = $( if ( $hw.IsHP ) { 'HP' } else { 'Lenovo' } )
if ( -not $hw.IsHP -and -not $hw.IsLenovo ) {
    Write-CPSLog "This laptop is a $( $hw.Manufacturer ) $( $hw.Model ), not an HP or a Lenovo." -Level 'SKIP'
    Write-CPSLog 'This check is for HP and Lenovo laptops only. Windows Update looks after drivers on other makes.' -Level 'INFO'
    exit 0
}


# ===========================================================================
# 0. NO INTERNET? THE WI-FI DRIVER MAY BE MISSING
# ===========================================================================
# The makers' tools need the internet. A fresh install may have no Wi-Fi driver, so
# put on any drivers saved on the stick first, then join the stick's Wi-Fi.
$testTimeout = 5
if ( $script:CPSConfigCache.OnlineTestTimeoutSeconds ) { $testTimeout = [int] $script:CPSConfigCache.OnlineTestTimeoutSeconds }
if ( -not ( Test-CPSInternet -TimeoutSeconds $testTimeout ) ) {
    Write-CPSLog 'No internet. Installing the drivers from this stick first, in case the Wi-Fi driver is missing...' -Level 'INFO'
    try { Install-CPSLaptopSavedDrivers -EvenIfOnline } catch { Write-CPSLog "$( $_.Exception.Message )" -Level 'WARN' }
    try { Install-CPSWifiNetworks } catch { Write-CPSLog "Wi-Fi: $( $_.Exception.Message )" -Level 'WARN' }
    if ( -not ( Test-CPSInternet -TimeoutSeconds $testTimeout ) ) {
        Write-CPSLog 'Still no internet. Plug in a network cable or a phone (USB tethering) and try again.' -Level 'FAIL'
        exit 1
    }
}


# ===========================================================================
# 1. CHECK
# ===========================================================================
try {
    $check = Install-CPSLaptopDrivers -ListOnly
} catch {
    Write-CPSLog "The check did not work - $( $_.Exception.Message )" -Level 'FAIL'
    exit 1
}
if ( -not $check ) { exit 0 }

Write-Host ''
if ( $check.Code -eq 4096 ) {
    # Home model: the maker's tool does not cover it; Windows Update has been listed.
    $missing = 1
} else {
    $missing = $check.Count
}

if ( $missing -eq 0 -or $check.Code -in @( 256, 257 ) ) {
    Write-CPSLog "This laptop already has every driver $maker recommend. Nothing to do." -Level 'OK'
    Write-Host ''
    Write-Host '   If the sound still only works after opening the Sound settings,' -ForegroundColor 'Gray'
    Write-Host "   send Harry the log:  $script:CPSLogFile" -ForegroundColor 'Gray'
    exit 0
}

if ( $ListOnly ) {
    Write-CPSLog "$missing driver update(s) available. Nothing installed (-ListOnly)." -Level 'INFO'
    exit 0
}


# ===========================================================================
# 2. INSTALL, IF WANTED
# ===========================================================================
if ( -not $Yes ) {
    Write-Host '   ----------------------------------------------------------' -ForegroundColor 'DarkGray'
    Write-Host "   $missing driver update(s) listed above." -ForegroundColor 'White'
    Write-Host '   Installing takes 5-20 minutes. The laptop may need a restart' -ForegroundColor 'Gray'
    Write-Host '   afterwards. Do not run it while the laptop is in use on a show.' -ForegroundColor 'Gray'
    Write-Host '   ----------------------------------------------------------' -ForegroundColor 'DarkGray'
    Write-Host ''
    $answer = Read-Host '   Install them now? (Y/N)'
    if ( $answer -notmatch '^\s*[Yy]' ) {
        Write-CPSLog 'Not installed - you chose not to.' -Level 'SKIP'
        exit 0
    }
}

Write-Host ''
try {
    $result = Install-CPSLaptopDrivers
} catch {
    Write-CPSLog "Installing did not work - $( $_.Exception.Message )" -Level 'FAIL'
    exit 1
}

Write-Host ''
if ( $result -and $result.Code -in @( 3010 ) ) {
    Write-Host '   RESTART THE LAPTOP to finish installing the drivers.' -ForegroundColor 'Yellow'
} elseif ( $result -and $result.Code -in @( 3020, 3011 ) ) {
    Write-Host '   Some drivers did not install. Scroll up for the yellow lines,' -ForegroundColor 'Yellow'
    Write-Host "   and send Harry the log:  $script:CPSLogFile" -ForegroundColor 'Yellow'
    exit 1
} else {
    Write-Host '   Done. Restart the laptop if the sound still misbehaves.' -ForegroundColor 'Green'
}
exit 0
