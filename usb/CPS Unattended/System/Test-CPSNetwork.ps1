<#
    Test-CPSNetwork.ps1
    -------------------
    Checks whether this machine can actually reach everything the refresh
    script needs, and tells you exactly what is blocked if not.

    Run this when Refresh-Installers.ps1 says it cannot find an internet
    connection, or before taking the USB somewhere new. It takes under a
    minute and downloads nothing.

    Right-click and choose "Run with PowerShell", or:
        .\Test-CPSNetwork.ps1
#>

[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'

$here = Split-Path -Parent $PSCommandPath
. ( Join-Path $here 'CPS-AppCatalog.ps1' )
. ( Join-Path $here 'CPS-Download.ps1' )

Write-Host ''
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host '   CPS NETWORK TEST' -ForegroundColor 'Cyan'
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host ''


# ---------------------------------------------------------------------------
# 1. Environment
# ---------------------------------------------------------------------------
Write-Host '  Environment' -ForegroundColor 'Cyan'
Write-Host '  -----------' -ForegroundColor 'DarkCyan'

Write-Host ( '   PowerShell version   : {0}' -f $PSVersionTable.PSVersion )
Write-Host ( '   TLS protocols in use : {0}' -f [Net.ServicePointManager]::SecurityProtocol )

# A configured proxy is the single most common reason downloads fail on an
# otherwise working connection.
try {
    $proxy = [Net.WebRequest]::GetSystemWebProxy()
    $test  = $proxy.GetProxy( 'https://www.google.com' )
    if ( $test.AbsoluteUri -notmatch 'google\.com' ) {
        Write-Host ( '   PROXY DETECTED       : {0}' -f $test.AbsoluteUri ) -ForegroundColor 'Yellow'
        Write-Host '     Downloads go through this proxy. If it needs a password,' -ForegroundColor 'DarkGray'
        Write-Host '     that is very likely your problem.' -ForegroundColor 'DarkGray'
    } else {
        Write-Host '   Proxy                : none (direct connection)'
    }
} catch {
    Write-Host '   Proxy                : could not determine' -ForegroundColor 'DarkGray'
}

# WinHTTP has its own separate proxy setting that catches people out.
try {
    $winhttp = ( & netsh.exe winhttp show proxy 2>&1 | Out-String ).Trim()
    if ( $winhttp -match 'Direct access' ) {
        Write-Host '   WinHTTP proxy        : none'
    } else {
        Write-Host '   WinHTTP proxy        : configured' -ForegroundColor 'Yellow'
        Write-Host "     $winhttp" -ForegroundColor 'DarkGray'
    }
} catch { }

Write-Host ''


# ---------------------------------------------------------------------------
# 2. Basic connectivity
# ---------------------------------------------------------------------------
Write-Host '  Basic connectivity' -ForegroundColor 'Cyan'
Write-Host '  ------------------' -ForegroundColor 'DarkCyan'

$net = Test-CPSInternet -TimeoutSeconds 10 -Detailed

if ( $net.Online ) {
    Write-Host "   ONLINE - confirmed via $( $net.Via )" -ForegroundColor 'Green'
    if ( $net.Attempts.Count -gt 0 ) {
        Write-Host ''
        Write-Host '   These were blocked but did not matter:' -ForegroundColor 'DarkGray'
        foreach ( $a in $net.Attempts ) {
            Write-Host "     $( $a.Url )" -ForegroundColor 'DarkGray'
        }
    }
} else {
    Write-Host '   COULD NOT CONFIRM A CONNECTION' -ForegroundColor 'Red'
    Write-Host ''
    foreach ( $a in $net.Attempts ) {
        Write-Host "     $( $a.Url )" -ForegroundColor 'DarkGray'
        Write-Host "       $( $a.Error )" -ForegroundColor 'DarkRed'
    }
}

Write-Host ''


# ---------------------------------------------------------------------------
# 3. The actual download sources
# ---------------------------------------------------------------------------
Write-Host '  Download sources' -ForegroundColor 'Cyan'
Write-Host '  ----------------' -ForegroundColor 'DarkCyan'
Write-Host '   Checking each vendor. This is the test that really matters -' -ForegroundColor 'DarkGray'
Write-Host '   it is possible for general browsing to work while one vendor' -ForegroundColor 'DarkGray'
Write-Host '   is blocked.' -ForegroundColor 'DarkGray'
Write-Host ''

$sources = @(
    @{ Name = 'Google (Chrome)';        Url = 'https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi' }
    @{ Name = 'Zoom';                   Url = 'https://zoom.us/client/latest/ZoomInstallerFull.msi?archType=x64' }
    @{ Name = 'Dropbox';                Url = 'https://client.dropbox.com/desktop/desktop-dropbox/requestdownload?install_type=enterprise_install&platform=win&arch=x86_64' }
    @{ Name = 'Adobe (Reader)';         Url = 'https://rdc.adobe.io/reader/products?lang=en&site=landing&os=Windows%2011&api_key=dc-get-adobereader-cdn' }
    @{ Name = 'GitHub API (OBS etc)';   Url = 'https://api.github.com/repos/obsproject/obs-studio/releases/latest' }
    @{ Name = 'Slido';                  Url = 'https://www.slido.com/api/download?application=powerpoint-win-admin64' }
    @{ Name = 'd&b update server';      Url = 'http://swupdate.dbaudio.com/net_update/R1_V3/R1_V3.46.0.zip' }
    @{ Name = 'Microsoft (VC++)';       Url = 'https://aka.ms/vs/17/release/vc_redist.x64.exe' }
    @{ Name = 'Microsoft (Office ODT)'; Url = 'https://officecdn.microsoft.com/pr/wsus/setup.exe' }
)

$blocked = @()

foreach ( $s in $sources ) {
    Write-Host ( '   {0,-26} ' -f $s.Name ) -NoNewline

    $result = Test-CPSUrlExists -Url $s.Url -TimeoutSeconds 20
    if ( $result.Exists ) {
        Write-Host 'reachable' -ForegroundColor 'Green'
    } else {
        # HEAD is rejected by some servers that are perfectly happy with GET,
        # so confirm with a ranged GET before calling it blocked.
        $ok = $false
        try {
            $ProgressPreference = 'SilentlyContinue'
            $null = Invoke-WebRequest -Uri $s.Url -UseBasicParsing -TimeoutSec 20 `
                                      -Headers @{ 'Range' = 'bytes=0-1024' } -ErrorAction 'Stop'
            $ok = $true
        } catch { }

        if ( $ok ) {
            Write-Host 'reachable' -ForegroundColor 'Green'
        } else {
            Write-Host 'BLOCKED' -ForegroundColor 'Red'
            $blocked += $s.Name
        }
    }
}

Write-Host ''


# ---------------------------------------------------------------------------
# 4. Verdict
# ---------------------------------------------------------------------------
Write-Host '  ================================================' -ForegroundColor 'Cyan'

if ( $blocked.Count -eq 0 ) {
    Write-Host '   ALL GOOD - the refresh will work' -ForegroundColor 'Green'
    Write-Host '  ================================================' -ForegroundColor 'Cyan'
    Write-Host ''
    if ( -not $net.Online ) {
        Write-Host '   Note: the general connectivity test failed but every actual' -ForegroundColor 'Yellow'
        Write-Host '   download source is reachable. Run the refresh with:' -ForegroundColor 'Yellow'
        Write-Host '     .\Refresh-Installers.ps1 -SkipInternetCheck' -ForegroundColor 'Cyan'
        Write-Host ''
    }
} else {
    Write-Host "   $( $blocked.Count ) SOURCE(S) BLOCKED" -ForegroundColor 'Red'
    Write-Host '  ================================================' -ForegroundColor 'Cyan'
    Write-Host ''
    foreach ( $b in $blocked ) { Write-Host "     - $b" -ForegroundColor 'Red' }
    Write-Host ''
    Write-Host '   The refresh will still run - it just skips whatever it cannot' -ForegroundColor 'Gray'
    Write-Host '   reach and keeps the existing copy of those apps.' -ForegroundColor 'Gray'
    Write-Host ''
    Write-Host '   Worth trying: a different network (phone hotspot is a good test),' -ForegroundColor 'Gray'
    Write-Host '   or temporarily pausing endpoint protection.' -ForegroundColor 'Gray'
    Write-Host ''
}

Read-Host '   Press Enter to close'
