<#
    Install-CPSSetupDrivers.ps1
    ---------------------------
    TEST METHOD, off unless FastDrivers is on (menu option 6). See
    CPS-FastDrivers.ps1 for what it is for.

    Runs in the answer file's specialize pass, during Windows Setup. If this
    stick has driver packages saved for this model (HP or Lenovo), it installs
    the drivers in them that match this laptop, and stops Windows Update
    installing its own until the build has finished. Setup restarts Windows
    afterwards, so the drivers are in use from the first sign-in.

    Nothing saved for this model, another make, or the setting off: it does
    nothing, and the build works as it always has.

    MUST NEVER HOLD UP WINDOWS SETUP
    --------------------------------
    The work runs in a child process (-Worker) that is stopped after
    $LimitSeconds. Always exits 0. Log: C:\CPS\Logs\CPS-SetupDrivers.log
#>

param( [switch] $Worker )

$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $PSCommandPath
$LimitSeconds = 15 * 60
$logPath = 'C:\CPS\Logs\CPS-SetupDrivers.log'
$workDir = Join-Path $env:ProgramData 'CPS\SetupDrivers'

if ( -not $Worker ) {
    try {
        $config = & ( Join-Path $here 'CPS-Config.ps1' ) 3>$null
        if ( -not $config.FastDrivers ) { exit 0 }

        $p = Start-Process -FilePath 'powershell.exe' -NoNewWindow -PassThru `
                           -ArgumentList @( '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Worker' )
        if ( -not $p.WaitForExit( $LimitSeconds * 1000 ) ) {
            try { $p.Kill() } catch { }
            try {
                "$( Get-Date -Format 'HH:mm:ss' )  [WARN]  Stopped after $LimitSeconds seconds so Windows Setup can carry on - the build installs the rest" |
                    Out-File -FilePath $logPath -Append -Encoding 'UTF8'
            } catch { }
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    } catch { }
    exit 0
}

try {
    $script:CPSConfigCache = & ( Join-Path $here 'CPS-Config.ps1' ) 3>$null
    . ( Join-Path $here 'CPS-AppCatalog.ps1' )
    . ( Join-Path $here 'CPS-Download.ps1' )
    . ( Join-Path $here 'CPS-Tasks.ps1' )
    . ( Join-Path $here 'CPS-Drivers.ps1' )

    [void] [System.IO.Directory]::CreateDirectory( ( Split-Path -Parent $logPath ) )
    $script:CPSLogFile = $logPath
    $clock = [System.Diagnostics.Stopwatch]::StartNew()

    $hw = Get-CPSHardwareInfo
    Write-CPSLog "Fast drivers: $( $hw.Manufacturer ) $( $hw.Model ) (HP platform '$( $hw.PlatformId )', Lenovo type '$( $hw.LenovoType )')" -Level 'INFO'

    $wanted = ( $hw.IsHP -and $script:CPSConfigCache.HPDrivers -ne $false ) -or ( $hw.IsLenovo -and $script:CPSConfigCache.LenovoDrivers -ne $false )
    if ( -not $wanted ) {
        Write-CPSLog 'Not an HP or Lenovo, or its driver step is switched off - nothing to do' -Level 'SKIP'
        exit 0
    }
    $saved = @( Get-CPSSavedPackages -Hardware $hw )
    if ( $saved.Count -eq 0 ) {
        Write-CPSLog 'No packages saved on this stick for this model yet. The build installs its drivers the normal way and saves them for next time.' -Level 'SKIP'
        exit 0
    }

    try {
        Suspend-CPSDriverUpdates
        Register-CPSDriverHoldSafety
        Write-CPSLog 'Windows Update will leave drivers alone until the build has finished' -Level 'OK'
    } catch {
        Write-CPSLog "Could not stop Windows Update installing drivers - $( $_.Exception.Message )" -Level 'WARN'
    }

    $r = Install-CPSSavedPackages -Hardware $hw -WorkDir $workDir
    @{ When = ( Get-Date -Format 's' ); Packages = @( $r.Packages ) } | ConvertTo-Json -Depth 6 |
        Set-Content -LiteralPath $script:CPSSetupDriverFile -Encoding 'UTF8'
    Write-CPSLog "Done in $( [math]::Round( $clock.Elapsed.TotalMinutes, 1 ) ) minutes: $( $r.Added ) driver(s) installed, $( $r.Already ) already there, $( $r.Failed ) failed" -Level $( if ( $r.Failed ) { 'WARN' } else { 'OK' } )
} catch {
    try { Write-CPSLog "Installing drivers during setup failed: $( $_.Exception.Message )" -Level 'WARN' } catch { }
}
exit 0
