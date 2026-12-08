<#
    Install-CPSEarlyApps.ps1
    ------------------------
    Installs the apps that have to be on a laptop BEFORE ANY ACCOUNT EXISTS,
    during Windows Setup. Today that is VLC; any app marked EarlyInstall in
    CPS-AppCatalog.ps1 is included.

    WHY DURING SETUP
    ----------------
    CPS-DefaultApps.xml makes VLC the default for video and audio. Windows
    applies that file to an account at the account's FIRST SIGN-IN, and only
    for apps that are installed at that moment; any other line is dropped in
    silence. The CPS account signs in straight after Windows Setup, long
    before the build installs any software, so the build is too late. This
    runs in the specialize pass, before CPS or Client exist, so both get VLC.
    (Chrome is installed early for the same reason, by the answer file's own
    System script.)

    It then imports CPS-DefaultApps.xml from the stick, so the defaults are in
    place even with an answer file whose System script does not do that.

    NEWEST BUILD FIRST, STICK COPY OTHERWISE
    ----------------------------------------
    With internet, it downloads the newest build from the vendor (checked
    against the vendor's SHA-256 where there is one, and skipped when the
    stick already has exactly that build). With no internet, or if anything
    about the download goes wrong, it installs the stick's copy. Nothing is
    written to the stick: a build that has internet refreshes the stick's
    copy later, as it does for every app.

    Run from the answer file's specialize pass (the call is added to
    autounattend.xml by the menu, see Repair-CPSAnswerFile.ps1).

    MUST NEVER HOLD UP WINDOWS SETUP
    --------------------------------
    The work runs in a child process (-Worker) that is killed after
    $LimitSeconds, whatever it is doing. Downloads have their own, shorter
    limit so a slow connection still leaves time for the stick's copy. Always
    exits 0. Log: C:\CPS\Logs\CPS-SetupApps.log
#>

param( [switch] $Worker )

$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $PSCommandPath
$LimitSeconds    = 20 * 60   # everything
$DownloadSeconds = 5 * 60    # one download, start to finish
$logPath = 'C:\CPS\Logs\CPS-SetupApps.log'

if ( -not $Worker ) {
    try {
        $p = Start-Process -FilePath 'powershell.exe' -NoNewWindow -PassThru `
                           -ArgumentList @( '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Worker' )
        if ( -not $p.WaitForExit( $LimitSeconds * 1000 ) ) {
            try { $p.Kill() } catch { }
            try {
                "$( Get-Date -Format 'HH:mm:ss' )  [WARN]  Stopped after $LimitSeconds seconds so Windows Setup can carry on - the build installs anything missing" |
                    Out-File -FilePath $logPath -Append -Encoding 'UTF8'
            } catch { }
        }
    } catch { }
    exit 0
}


function Save-CPSSetupDownload {
    <#
        Downloads $Url to $Destination within $Seconds, or gives up. A stalled
        connection is noticed after 30 seconds with no data. Returns $true if
        the whole file arrived.
    #>
    param( [string] $Url, [string] $Destination, [int] $Seconds )

    $deadline = ( Get-Date ).AddSeconds( $Seconds )
    $partial  = "$Destination.partial"
    $response = $null; $in = $null; $out = $null
    try {
        $req = [System.Net.HttpWebRequest]::Create( $Url )
        $req.Timeout          = 30000
        $req.ReadWriteTimeout = 30000
        $req.UserAgent        = 'CPS-Deploy'
        $response = $req.GetResponse()
        $expected = $response.ContentLength
        $in  = $response.GetResponseStream()
        $out = [System.IO.File]::Create( $partial )
        $buf = New-Object byte[] 262144
        $got = 0L
        while ( ( $n = $in.Read( $buf, 0, $buf.Length ) ) -gt 0 ) {
            $out.Write( $buf, 0, $n )
            $got += $n
            if ( ( Get-Date ) -gt $deadline ) { throw "not finished after $Seconds seconds ($got bytes)" }
        }
        $out.Close(); $out = $null
        if ( $expected -gt 0 -and $got -ne $expected ) { throw "got $got of $expected bytes" }
        if ( $got -lt 10KB ) { throw "only $got bytes - an error page, not an installer" }
        Move-Item -LiteralPath $partial -Destination $Destination -Force -ErrorAction 'Stop'
        return $true
    } catch {
        Write-CPSLog "  download failed: $( $_.Exception.Message )" -Level 'WARN'
        return $false
    } finally {
        foreach ( $s in @( $out, $in, $response ) ) { if ( $s ) { try { $s.Dispose() } catch { } } }
        if ( Test-Path -LiteralPath $partial ) { Remove-Item -LiteralPath $partial -Force -ErrorAction 'SilentlyContinue' }
    }
}


try {
    $script:CPSConfigCache = & ( Join-Path $here 'CPS-Config.ps1' ) 3>$null
    . ( Join-Path $here 'CPS-AppCatalog.ps1' )
    . ( Join-Path $here 'CPS-Download.ps1' )
    . ( Join-Path $here 'CPS-Tasks.ps1' )

    $logDir = Split-Path -Parent $logPath
    if ( -not ( Test-Path -LiteralPath $logDir ) ) { New-Item -Path $logDir -ItemType 'Directory' -Force | Out-Null }
    $script:CPSLogFile = $logPath
    Write-CPSLog "Installing the apps needed before the first sign-in (from $here)" -Level 'INFO'

    # Windows PowerShell 5.1 does not offer TLS 1.2 by default everywhere.
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

    $early = @( Get-CPSAppCatalog | Where-Object { $_.EarlyInstall } )
    if ( $early.Count -eq 0 ) { Write-CPSLog 'No app in the catalogue is marked EarlyInstall' -Level 'SKIP' }

    # The stick's Wi-Fi was added a moment ago (Add-CPSWifi.ps1) and may still
    # be connecting, so give it up to 45 seconds. Each check takes at most a
    # few seconds and cannot hang.
    $online = $false
    if ( $early.Count -gt 0 -and $script:CPSConfigCache.OnlineTopUp -ne $false ) {
        $until = ( Get-Date ).AddSeconds( 45 )
        do {
            try { $online = Test-CPSInternet -TimeoutSeconds 3 } catch { }
            if ( -not $online ) { Start-Sleep -Seconds 3 }
        } while ( -not $online -and ( Get-Date ) -lt $until )
        Write-CPSLog $( if ( $online ) { 'Internet available - the newest builds will be downloaded' } else { 'No internet - installing the stick''s copies' } ) -Level 'INFO'
    }

    $tempDir = Join-Path $env:SystemRoot 'Temp\CPS-EarlyApps'

    foreach ( $app in $early ) {
        $name = $app.Name
        try {
            $already = $false
            try { $already = [bool] ( & $app.Detect ) } catch { }
            if ( $already ) {
                Write-CPSLog "$name is already installed" -Level 'SKIP'
                if ( $app.PostInstall ) { try { & $app.PostInstall } catch { } }
                continue
            }

            $stickCopy = Find-CPSInstaller -App $app
            $path = $null

            if ( $online -and $app.Source.Type -notin @( 'Manual', 'Office' ) ) {
                $resolved = $null
                try { $resolved = Resolve-CPSDownload -App $app -ProbeForNewer $false } catch { }
                if ( -not $resolved -or -not $resolved.Url ) {
                    Write-CPSLog "$name - could not find the newest build online" -Level 'WARN'
                } elseif ( $resolved.Sha256 -and $stickCopy -and ( Test-CPSSameFile -Path $stickCopy -Sha256 $resolved.Sha256 ) ) {
                    Write-CPSLog "$name - the stick already has the newest build ($( $resolved.Version ))" -Level 'INFO'
                    $path = $stickCopy
                } else {
                    if ( -not ( Test-Path -LiteralPath $tempDir ) ) { New-Item -Path $tempDir -ItemType 'Directory' -Force | Out-Null }
                    $dest = Join-Path $tempDir $app.File
                    Write-CPSLog "$name - downloading $( $resolved.Version ) from $( $resolved.Url )" -Level 'INFO'
                    if ( Save-CPSSetupDownload -Url $resolved.Url -Destination $dest -Seconds $DownloadSeconds ) {
                        if ( $resolved.Sha256 -and -not ( Test-CPSSameFile -Path $dest -Sha256 $resolved.Sha256 ) ) {
                            Write-CPSLog "$name - the download does not match the vendor's SHA-256, not using it" -Level 'WARN'
                            Remove-Item -LiteralPath $dest -Force -ErrorAction 'SilentlyContinue'
                        } else {
                            $path = $dest
                        }
                    }
                }
            }

            if ( -not $path ) {
                if ( -not $stickCopy ) {
                    Write-CPSLog "$name - no installer on the stick and none downloaded. Run menu option 3 on this stick; the build will install it, but it will not be the default for the CPS account." -Level 'WARN'
                    continue
                }
                Write-CPSLog "$name - installing the stick's copy: $stickCopy" -Level 'INFO'
                $path = $stickCopy
            }

            # Only the two plain installer types are run here. ('continue' does
            # not leave a foreach from inside a switch, hence the check first.)
            if ( $app.Install.Type -notin @( 'msi', 'exe' ) ) {
                Write-CPSLog "$name - install type '$( $app.Install.Type )' cannot run during Windows Setup; the build will install it" -Level 'WARN'
                continue
            }

            $appLog = Join-Path $logDir "CPS-SetupApps-$( $app.Key ).log"
            $r = $null
            switch ( $app.Install.Type ) {
                'msi' {
                    $msiLog = Join-Path $logDir "CPS-SetupApps-$( $app.Key ).msi.log"
                    $r = Invoke-CPSInstaller -FilePath 'msiexec.exe' `
                                             -Arguments "/i `"$path`" $( $app.Install.Args ) /l*v `"$msiLog`"" `
                                             -WorkingDirectory ( Split-Path -Parent $path ) -TimeoutMinutes 10 -LogPath $appLog
                }
                'exe' {
                    $r = Invoke-CPSInstaller -FilePath $path -Arguments $app.Install.Args -TimeoutMinutes 10 -LogPath $appLog
                }
            }

            $there = $false
            try { $there = [bool] ( & $app.Detect ) } catch { }
            if ( $there ) {
                Write-CPSLog "$name installed (exit code $( if ( $r ) { $r.ExitCode } ))" -Level 'OK'
                if ( $app.PostInstall ) {
                    try { & $app.PostInstall } catch { Write-CPSLog "  $name's tidy-up step failed - $( $_.Exception.Message )" -Level 'WARN' }
                }
            } else {
                Write-CPSLog "$name did not install (exit code $( if ( $r ) { $r.ExitCode } )) - the build will try again, but it will not be the default for the CPS account. See $appLog" -Level 'WARN'
            }
        } catch {
            Write-CPSLog "$name - $( $_.Exception.Message )" -Level 'WARN'
        }
    }

    if ( Test-Path -LiteralPath $tempDir ) { Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction 'SilentlyContinue' }

    # The defaults, so they are in place whatever the answer file's System
    # script does. Importing the same file twice changes nothing.
    $assoc = Join-Path $here 'CPS-DefaultApps.xml'
    if ( Test-Path -LiteralPath $assoc ) {
        $dism = Start-Process -FilePath 'dism.exe' -ArgumentList @( '/online', "/import-defaultappassociations:`"$assoc`"" ) `
                              -PassThru -NoNewWindow -ErrorAction 'SilentlyContinue'
        if ( $dism ) {
            $null = $dism.Handle   # without this, .ExitCode is empty once DISM has exited
            if ( $dism.WaitForExit( 3 * 60 * 1000 ) ) {
                if ( $dism.ExitCode -eq 0 ) { Write-CPSLog 'Default apps imported from CPS-DefaultApps.xml for every account created from here on' -Level 'OK' }
                else { Write-CPSLog "DISM returned $( $dism.ExitCode ) importing CPS-DefaultApps.xml" -Level 'WARN' }
            } else {
                try { $dism.Kill() } catch { }
                Write-CPSLog 'DISM took longer than 3 minutes importing CPS-DefaultApps.xml and was stopped' -Level 'WARN'
            }
        }
    } else {
        Write-CPSLog "CPS-DefaultApps.xml is not on the stick ($assoc) - default apps not set here" -Level 'WARN'
    }

    Write-CPSLog 'Done' -Level 'OK'
} catch {
    try { Write-CPSLog "Installing apps during setup failed: $( $_.Exception.Message )" -Level 'WARN' } catch { }
}
exit 0
