<#
    Add-CPSWifi.ps1
    ---------------
    Adds this stick's Wi-Fi networks (WifiNetworks in CPS-Local.ps1, set in
    menu option 6) to a laptop DURING WINDOWS SETUP, before the "Let's
    connect you to a network" screen, so setup joins one by itself instead of
    asking for a password.

    Run from the answer file's specialize pass (the call is added to
    autounattend.xml by the menu, see Repair-CPSAnswerFile.ps1, and by the
    System script). The passwords stay in CPS-Local.ps1.

    MUST NEVER HOLD UP WINDOWS SETUP
    --------------------------------
    The work runs in a child process (-Worker) that is killed after
    $LimitSeconds, whatever it is doing. The worker only adds the profiles
    and asks Windows to connect; it never waits for a connection. Always
    exits 0. Log: C:\CPS\Logs\CPS-SetupWifi.log
#>

param( [switch] $Worker )

$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $PSCommandPath
$LimitSeconds = 90

if ( -not $Worker ) {
    try {
        $p = Start-Process -FilePath 'powershell.exe' -NoNewWindow -PassThru `
                           -ArgumentList @( '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Worker' )
        if ( -not $p.WaitForExit( $LimitSeconds * 1000 ) ) {
            try { $p.Kill() } catch { }
            try {
                "$( Get-Date -Format 'HH:mm:ss' )  [WARN]  Stopped after $LimitSeconds seconds so Windows Setup can carry on" |
                    Out-File -FilePath 'C:\CPS\Logs\CPS-SetupWifi.log' -Append -Encoding 'UTF8'
            } catch { }
        }
    } catch { }
    exit 0
}

try {
    $script:CPSConfigCache = & ( Join-Path $here 'CPS-Config.ps1' ) 3>$null
    . ( Join-Path $here 'CPS-Tasks.ps1' )

    $logDir = 'C:\CPS\Logs'
    if ( -not ( Test-Path -LiteralPath $logDir ) ) { New-Item -Path $logDir -ItemType 'Directory' -Force | Out-Null }
    $script:CPSLogFile = Join-Path $logDir 'CPS-SetupWifi.log'
    Write-CPSLog "Adding this stick's Wi-Fi networks during Windows Setup (from $here)" -Level 'INFO'

    # A Wi-Fi driver installed earlier in setup can take a moment to appear.
    for ( $i = 0; $i -lt 10 -and -not ( Test-CPSWifiAvailable ); $i++ ) { Start-Sleep -Seconds 3 }

    Install-CPSWifiNetworks -NoWait
    Write-CPSLog 'Done' -Level 'OK'
} catch {
    try { Write-CPSLog "Wi-Fi during setup failed: $( $_.Exception.Message )" -Level 'WARN' } catch { }
}
exit 0
