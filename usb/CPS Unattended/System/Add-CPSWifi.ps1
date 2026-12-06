<#
    Add-CPSWifi.ps1
    ---------------
    Adds this stick's Wi-Fi networks (WifiNetworks in CPS-Local.ps1, set in
    menu option 6) to a laptop DURING WINDOWS SETUP, before the "Let's
    connect you to a network" screen, so setup joins one by itself instead of
    asking for a password.

    Called from the answer file's specialize pass. Saving the option 6
    window adds that call to autounattend.xml on the stick (see
    Add-CPSAnswerWifiHook in CPS-AnswerFile.ps1). The answer file only holds
    the call, never the passwords: they stay in CPS-Local.ps1, so changing a
    network on the stick needs no new answer file.

    Must never hang or fail Windows Setup: every step is bounded, any error
    is logged and ignored, and it always exits 0.
    Log: C:\CPS\Logs\CPS-SetupWifi.log
#>

$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $PSCommandPath

try {
    $script:CPSConfigCache = & ( Join-Path $here 'CPS-Config.ps1' ) 3>$null
    . ( Join-Path $here 'CPS-Tasks.ps1' )

    $logDir = 'C:\CPS\Logs'
    if ( -not ( Test-Path -LiteralPath $logDir ) ) { New-Item -Path $logDir -ItemType 'Directory' -Force | Out-Null }
    $script:CPSLogFile = Join-Path $logDir 'CPS-SetupWifi.log'
    Write-CPSLog "Adding this stick's Wi-Fi networks during Windows Setup (from $here)" -Level 'INFO'

    # A Wi-Fi driver installed earlier in setup can take a moment to appear.
    for ( $i = 0; $i -lt 10 -and -not ( Test-CPSWifiAvailable ); $i++ ) { Start-Sleep -Seconds 3 }

    Install-CPSWifiNetworks
} catch {
    try { Write-CPSLog "Wi-Fi during setup failed: $( $_.Exception.Message )" -Level 'WARN' } catch { }
}
exit 0
