<#
    CPS-Download.ps1
    ----------------
    Everything to do with fetching installers from the internet.

    Shared by Refresh-Installers.ps1 (which fills the USB) and Deploy-CPS.ps1
    (which optionally tops up a single app during a build if the machine has
    internet). Keeping it in one file means the download logic only exists once.
#>

# Windows PowerShell 5.1 defaults to TLS 1.0 for some calls, which several of
# these sites now refuse. Force TLS 1.2 (and 1.3 where the machine supports it).
try {
    $protocols = [Net.SecurityProtocolType]::Tls12
    # Tls13 does not exist on older builds, so add it only if present.
    if ( [enum]::GetNames( [Net.SecurityProtocolType] ) -contains 'Tls13' ) {
        $protocols = $protocols -bor [Net.SecurityProtocolType]::Tls13
    }
    [Net.ServicePointManager]::SecurityProtocol = $protocols
} catch { }

# Use whatever proxy the machine is configured for, with the logged-on user's
# credentials. Without this, corporate and guest networks that run a proxy will
# fail every download with a bare 407.
try {
    [Net.WebRequest]::DefaultWebProxy.Credentials = [Net.CredentialCache]::DefaultNetworkCredentials
} catch { }


function Test-CPSInternet {
    <#
        .SYNOPSIS
        Checks for a usable internet connection.

        .DESCRIPTION
        Tries several different endpoints, because any single one can be
        blocked without the connection actually being down:

          - msftconnecttest.com is Microsoft's own connectivity check, and is
            very commonly blocked by Pi-hole, NextDNS, corporate DNS filtering
            and some routers, precisely because Windows hammers it
          - some networks block Google entirely
          - captive-portal Wi-Fi will answer a ping but intercept HTTP

        As a last resort it opens a raw TCP socket to Cloudflare's resolver on
        443, which works even when every HTTP endpoint above is filtered.

        .OUTPUTS
        $true or $false. Pass -Detailed to get a hashtable explaining which
        test succeeded, or why they all failed.
    #>
    [CmdletBinding()]
    param(
        [int] $TimeoutSeconds = 5,
        [switch] $Detailed
    )

    $attempts = @()

    # --- HTTP endpoints, in order of preference ---
    $endpoints = @(
        'https://www.google.com/generate_204'
        'https://cloudflare.com/cdn-cgi/trace'
        'https://api.github.com/zen'
        'https://www.msftconnecttest.com/connecttest.txt'
        'https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi'
    )

    foreach ( $url in $endpoints ) {
        try {
            $ProgressPreference = 'SilentlyContinue'

            # HEAD is enough and avoids pulling the body - important for that
            # last entry, which is a 100MB installer.
            $method = $( if ( $url -match '\.msi$' ) { 'Head' } else { 'Get' } )

            $null = Invoke-WebRequest -Uri $url -Method $method -UseBasicParsing `
                                      -TimeoutSec $TimeoutSeconds -ErrorAction 'Stop'

            if ( $Detailed ) {
                return @{ Online = $true; Via = $url; Attempts = $attempts }
            }
            return $true

        } catch {
            $attempts += @{ Url = $url; Error = $_.Exception.Message }
        }
    }

    # --- Raw TCP as a final fallback ---
    # If this works but everything above failed, HTTPS is being intercepted or
    # filtered rather than the connection being down.
    # Note: NOT called $host - that is a read-only PowerShell automatic
    # variable and assigning to it throws.
    foreach ( $resolver in @( '1.1.1.1', '8.8.8.8' ) ) {
        try {
            $client = New-Object System.Net.Sockets.TcpClient
            $async  = $client.BeginConnect( $resolver, 443, $null, $null )
            $ok     = $async.AsyncWaitHandle.WaitOne( $TimeoutSeconds * 1000, $false )
            if ( $ok -and $client.Connected ) {
                $client.EndConnect( $async )
                $client.Close()
                if ( $Detailed ) {
                    return @{ Online = $true; Via = "TCP ${resolver}:443"; Attempts = $attempts }
                }
                return $true
            }
            $client.Close()
        } catch {
            $attempts += @{ Url = "TCP ${resolver}:443"; Error = $_.Exception.Message }
        }
    }

    if ( $Detailed ) {
        return @{ Online = $false; Via = $null; Attempts = $attempts }
    }
    return $false
}


# Remembers which scheme (http or https) actually worked for each host.
#
# This matters more than it looks. The d&b update server is HTTP only, and the
# version probe makes dozens of requests against it. Without this cache, every
# single one would first attempt HTTPS, wait for the full timeout, and only
# then fall back - turning a 30-second probe into a 30-minute one.
$script:CPSSchemeCache = @{}

function Test-CPSSameFile {
    <#
        $true if the file at -Path has the SHA-256 -Sha256 (hex). $false if it
        differs, is missing or cannot be read. Never throws.
    #>
    param( [string] $Path, [string] $Sha256 )
    if ( -not $Path -or -not $Sha256 -or -not ( Test-Path -LiteralPath $Path ) ) { return $false }
    try {
        $h = ( Get-FileHash -LiteralPath $Path -Algorithm 'SHA256' -ErrorAction 'Stop' ).Hash
        return ( $h -ieq $Sha256 )
    } catch {
        return $false
    }
}


function Get-CPSRemoteSize {
    <#
        Returns the size in bytes the server reports for a URL, or $null if it
        will not say.

        Used by the refresh to decide whether a cached installer is actually
        out of date. Comparing sizes is not a perfect equality check - two
        different builds could in principle be the same length - but for these
        vendors a new release always changes the size, and it turns a 6 GB
        re-download into a handful of HEAD requests.

        Never throws. A server that does not support HEAD, or blocks it, just
        gets $null back and the caller falls back to the age rule.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Url,
        [int] $TimeoutSeconds = 15
    )

    # Try the scheme we were given, then the other one. The d&b update server is
    # HTTP only, so a resolved https:// URL would fail the HEAD, return $null,
    # and trigger the full re-download this function exists to avoid.
    $candidates = @( $Url )
    if ( $Url -match '^https:' ) { $candidates += ( $Url -replace '^https:', 'http:' ) }
    elseif ( $Url -match '^http:' ) { $candidates += ( $Url -replace '^http:', 'https:' ) }

    foreach ( $candidate in $candidates ) {
        try {
            $resp = Invoke-WebRequest -Uri $candidate -Method 'Head' -UseBasicParsing `
                                      -TimeoutSec $TimeoutSeconds -ErrorAction 'Stop'

            # BaseResponse.ContentLength is the most reliable source; the header
            # lookup is a fallback for responses that do not expose it.
            $parsed = 0L
            if ( $resp.BaseResponse -and $resp.BaseResponse.ContentLength -gt 0 ) {
                return [long] $resp.BaseResponse.ContentLength
            }

            $len = $resp.Headers['Content-Length']
            if ( $len -is [array] ) { $len = $len[0] }
            if ( $len -and [long]::TryParse( [string] $len, [ref] $parsed ) -and $parsed -gt 0 ) {
                return $parsed
            }
        } catch { }
    }

    return $null
}


function Test-CPSUrlExists {
    <#
        Returns whether a URL responds, and the URL that actually worked.

        Tries the scheme it was given FIRST, then the alternate - so an http://
        URL is tried over http first rather than wasting a timeout on https.
        The working scheme is then remembered for that host.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Url,
        [int] $TimeoutSeconds = 8
    )

    try   { $targetHost = ( [uri] $Url ).Host }
    catch { $targetHost = $Url }

    $asGiven   = $Url
    $alternate = $( if ( $Url -match '^https:' ) { $Url -replace '^https:', 'http:' }
                    else                          { $Url -replace '^http:',  'https:' } )

    # If we already know which scheme works for this host, go straight to it.
    $candidates = @( $asGiven, $alternate )
    if ( $script:CPSSchemeCache.ContainsKey( $targetHost ) ) {
        $known = $script:CPSSchemeCache[ $targetHost ]
        if ( $known -eq 'http' ) {
            $candidates = @( ( $Url -replace '^https:', 'http:' ) )
        } elseif ( $known -eq 'https' ) {
            $candidates = @( ( $Url -replace '^http:', 'https:' ) )
        }
    }

    foreach ( $candidate in $candidates ) {
        try {
            $ProgressPreference = 'SilentlyContinue'
            $resp = Invoke-WebRequest -Uri $candidate -Method 'Head' -UseBasicParsing `
                                      -TimeoutSec $TimeoutSeconds -ErrorAction 'Stop'
            if ( $resp.StatusCode -eq 200 ) {
                if ( $candidate -match '^https:' ) { $script:CPSSchemeCache[ $targetHost ] = 'https' }
                else                                { $script:CPSSchemeCache[ $targetHost ] = 'http' }
                return @{ Exists = $true; Url = $candidate }
            }
        } catch {
            # A 404 means the host is fine and this scheme works - the file just
            # is not there. Record the scheme so later probes go straight to it.
            $status = $null
            try { $status = [int] $_.Exception.Response.StatusCode } catch { }
            if ( $status -eq 404 ) {
                if ( $candidate -match '^https:' ) { $script:CPSSchemeCache[ $targetHost ] = 'https' }
                else                                { $script:CPSSchemeCache[ $targetHost ] = 'http' }
                return @{ Exists = $false; Url = $null }
            }
        }
    }
    return @{ Exists = $false; Url = $null }
}


function Find-CPSDbAudioLatest {
    <#
        .SYNOPSIS
        Finds the newest version of a d&b application on their update server.

        .DESCRIPTION
        d&b do not publish a "latest" link, but their in-app updater uses a
        completely predictable URL:

            http://swupdate.dbaudio.com/net_update/R1_V3/R1_V3.46.0.zip
                                                  ^^^^^  ^^^^^^^^^^^^
                                                  major   full version

        So we start from a known-good version and walk forwards - first the
        patch number, then the minor, then the major - stopping when we stop
        finding anything. Bounded to a few dozen quick HEAD requests.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Product,
        [Parameter(Mandatory)] [int] $Major,
        [Parameter(Mandatory)] [int] $Minor,
        [Parameter(Mandatory)] [int] $Patch,

        # Hard ceiling on the whole search. Whatever has been found by the time
        # this runs out is used. Without this, a slow or unresponsive server
        # turns the probe into an apparent hang.
        [int] $BudgetSeconds = 45,

        [int] $TimeoutSeconds = 6
    )

    $baseUrl  = 'http://swupdate.dbaudio.com/net_update'
    $deadline = ( Get-Date ).AddSeconds( $BudgetSeconds )
    $probes   = 0

    function Build-Url {
        param( [string] $P, [int] $Ma, [int] $Mi, [int] $Pa )
        return "$baseUrl/${P}_V${Ma}/${P}_V${Ma}.${Mi}.${Pa}.zip"
    }

    # Local helper so every probe reports progress and respects the budget.
    function Probe {
        param( [int] $Ma, [int] $Mi, [int] $Pa )

        if ( ( Get-Date ) -gt $script:dbDeadline ) { return $null }

        $script:dbProbes++
        $version = "$Ma.$Mi.$Pa"
        Write-Progress -Id 3 -ParentId 1 `
                       -Activity "Checking for a newer $script:dbProduct" `
                       -Status "Trying v$version  (check $script:dbProbes)" `
                       -PercentComplete ( [math]::Min( 99, $script:dbProbes * 4 ) )

        $r = Test-CPSUrlExists -Url ( Build-Url -P $script:dbProduct -Ma $Ma -Mi $Mi -Pa $Pa ) `
                               -TimeoutSeconds $script:dbTimeout
        if ( $r.Exists ) { return $r.Url }
        return $null
    }

    # Share state with the helper via script scope.
    $script:dbDeadline = $deadline
    $script:dbProbes   = 0
    $script:dbProduct  = $Product
    $script:dbTimeout  = $TimeoutSeconds

    try {
        # --- Confirm the known-good starting point is really there ---
        # If the server cannot be reached at all, give up immediately and let
        # the caller fall back to whatever is already on the USB.
        $startUrl = Probe -Ma $Major -Mi $Minor -Pa $Patch
        if ( -not $startUrl ) {
            Write-Progress -Id 3 -Activity 'Checking' -Completed
            return $null
        }

        $best = @{ Major = $Major; Minor = $Minor; Patch = $Patch; Url = $startUrl }

        # --- Walk the patch number: 12.4.1 -> 12.4.2 -> 12.4.3 ... ---
        # Stop after two consecutive misses; d&b do not skip patch numbers.
        $misses = 0
        $p = $Patch
        while ( $misses -lt 2 -and $p -lt ( $Patch + 5 ) -and ( Get-Date ) -lt $deadline ) {
            $p++
            $url = Probe -Ma $best.Major -Mi $best.Minor -Pa $p
            if ( $url ) {
                $best = @{ Major = $best.Major; Minor = $best.Minor; Patch = $p; Url = $url }
                $misses = 0
            } else {
                $misses++
            }
        }

        # --- Walk the minor number: 12.4.x -> 12.5.0 -> 12.6.0 ... ---
        $misses = 0
        $m = $best.Minor
        while ( $misses -lt 2 -and $m -lt ( $best.Minor + 3 ) -and ( Get-Date ) -lt $deadline ) {
            $m++
            $found = $false
            foreach ( $pp in 0..2 ) {
                if ( ( Get-Date ) -gt $deadline ) { break }
                $url = Probe -Ma $best.Major -Mi $m -Pa $pp
                if ( $url ) {
                    $best = @{ Major = $best.Major; Minor = $m; Patch = $pp; Url = $url }
                    $found = $true
                }
            }
            if ( $found ) { $misses = 0 } else { $misses++ }
        }

        # --- One look at the next major version ---
        if ( ( Get-Date ) -lt $deadline ) {
            foreach ( $mi in 0..1 ) {
                foreach ( $pa in 0..1 ) {
                    if ( ( Get-Date ) -gt $deadline ) { break }
                    $url = Probe -Ma ( $best.Major + 1 ) -Mi $mi -Pa $pa
                    if ( $url ) {
                        $best = @{ Major = ( $best.Major + 1 ); Minor = $mi; Patch = $pa; Url = $url }
                    }
                }
            }
        }

        return @{
            Version = '{0}.{1}.{2}' -f $best.Major, $best.Minor, $best.Patch
            Url     = $best.Url
        }

    } finally {
        Write-Progress -Id 3 -Activity 'Checking' -Completed
    }
}


function Get-CPSGitHubLatestAsset {
    <#
        Returns the download URL of the newest release asset matching a
        wildcard pattern. Used for OBS Studio and Audacity, which publish
        official builds on GitHub but have no evergreen link.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Repo,
        [Parameter(Mandatory)] [string] $AssetMatch
    )

    try {
        $ProgressPreference = 'SilentlyContinue'
        $api  = "https://api.github.com/repos/$Repo/releases/latest"
        $rel  = Invoke-RestMethod -Uri $api -UseBasicParsing -TimeoutSec 30 `
                                  -Headers @{ 'User-Agent' = 'CPS-Deploy' } -ErrorAction 'Stop'

        $asset = $rel.assets | Where-Object { $_.name -like $AssetMatch } | Select-Object -First 1

        if ( -not $asset ) {
            # Say WHY, and list what was actually published. "No download link"
            # on its own gives whoever is standing there nothing to act on -
            # the pattern might be stale, or the newest release might genuinely
            # not include a Windows build yet.
            Write-Host "     $Repo published $( @( $rel.assets ).Count ) file(s) for $( $rel.tag_name ), none matching '$AssetMatch'" -ForegroundColor 'DarkYellow'
            $names = @( $rel.assets | Select-Object -First 15 | ForEach-Object { $_.name } )
            if ( $names.Count -gt 0 ) {
                Write-Host "     available: $( $names -join ', ' )" -ForegroundColor 'DarkGray'
                Write-Host "     fix: update AssetMatch for this app in CPS-AppCatalog.ps1" -ForegroundColor 'DarkGray'
            }
            return $null
        }

        # GitHub publishes each asset's SHA-256 ("sha256:<hex>"). With it the
        # refresh can tell whether the copy on the stick is exactly this
        # build, which matters for a release that keeps the same tag and is
        # rebuilt in place (PDF to PowerPoint's "latest").
        $sha = ''
        if ( $asset.digest -and [string] $asset.digest -match '^sha256:([0-9a-fA-F]{64})$' ) { $sha = $Matches[1].ToLowerInvariant() }

        return @{
            Version = $rel.tag_name
            Url     = $asset.browser_download_url
            Size    = [long] $asset.size
            Sha256  = $sha
        }
    } catch {
        # The usual causes, in order: GitHub's unauthenticated API allows only
        # 60 requests an hour per IP address, so a shared office connection can
        # exhaust it; then network or TLS problems.
        $msg = $_.Exception.Message
        Write-Host "     could not ask GitHub about $Repo - $msg" -ForegroundColor 'DarkYellow'
        if ( $msg -match '403|rate limit' ) {
            Write-Host '     that is GitHub rate limiting this network (60 requests an hour).' -ForegroundColor 'DarkGray'
            Write-Host '     Wait an hour and run the update again - the existing copy is kept meanwhile.' -ForegroundColor 'DarkGray'
        }
        return $null
    }
}


function Get-CPSAdobeReaderUrl {
    <#
        Adobe publish no evergreen link for Reader - every URL contains the
        exact version. Their landing-page API returns the current version, and
        the download URL is built from it.

        If the API is unreachable we fall back to a known-good version so the
        refresh still produces a working installer.
    #>
    [CmdletBinding()]
    param()

    $version  = $null
    $fallback = '26.001.21771'

    try {
        $ProgressPreference = 'SilentlyContinue'
        $api = 'https://rdc.adobe.io/reader/products?lang=en&site=landing&os=Windows%2011&api_key=dc-get-adobereader-cdn'
        $r   = Invoke-RestMethod -Uri $api -UseBasicParsing -TimeoutSec 30 -ErrorAction 'Stop'
        if ( $r.products.reader ) {
            $version = ( $r.products.reader | Select-Object -First 1 ).version
        }
    } catch { }

    if ( [string]::IsNullOrWhiteSpace( $version ) ) { $version = $fallback }

    $flat = $version -replace '\.', ''
    $url  = "https://ardownload3.adobe.com/pub/adobe/acrobat/win/AcrobatDC/$flat/AcroRdrDCx64${flat}_MUI.exe"

    # Confirm it is really there before handing it back. If Adobe have changed
    # their layout, fall back to the pinned version.
    $check = Test-CPSUrlExists -Url $url
    if ( -not $check.Exists -and $version -ne $fallback ) {
        $flat = $fallback -replace '\.', ''
        $url  = "https://ardownload3.adobe.com/pub/adobe/acrobat/win/AcrobatDC/$flat/AcroRdrDCx64${flat}_MUI.exe"
        $version = $fallback
    }

    return @{ Version = $version; Url = $url }
}


function Get-CPSVideoLanLatest {
    <#
        The current VLC build for one platform. VideoLAN publish no evergreen
        link, but their own server keeps a "last" folder holding only the
        newest release, e.g.

            https://download.videolan.org/pub/videolan/vlc/last/win64/
                vlc-3.0.24-win64.msi
                vlc-3.0.24-win64.msi.sha256

        so the folder listing gives the file name, and the .sha256 file next to
        it gives the checksum. With the checksum the refresh and an online
        build can tell whether the stick already has exactly this build.

        Returns $null if VideoLAN cannot be reached or the layout has changed.
    #>
    [CmdletBinding()]
    param(
        [string] $Platform = 'win64',
        [string] $Extension = 'msi',
        [int] $TimeoutSec = 30
    )

    $base = "https://download.videolan.org/pub/videolan/vlc/last/$Platform/"
    try {
        $ProgressPreference = 'SilentlyContinue'
        $page = Invoke-WebRequest -Uri $base -UseBasicParsing -TimeoutSec $TimeoutSec -ErrorAction 'Stop'

        $rx = 'href="(vlc-([0-9][0-9.]*)-{0}\.{1})"' -f [regex]::Escape( $Platform ), [regex]::Escape( $Extension )
        $m  = [regex]::Matches( $page.Content, $rx )
        if ( $m.Count -eq 0 ) {
            Write-Host "     VideoLAN's $Platform folder has no vlc-*-$Platform.$Extension - their layout may have changed" -ForegroundColor 'DarkYellow'
            return $null
        }
        # The folder only holds one release, but pick the highest just in case.
        $best = $m | Sort-Object { try { [version] $_.Groups[2].Value } catch { [version] '0.0' } } -Descending | Select-Object -First 1
        $file = $best.Groups[1].Value

        $sha = ''
        try {
            $s = Invoke-WebRequest -Uri ( $base + $file + '.sha256' ) -UseBasicParsing -TimeoutSec $TimeoutSec -ErrorAction 'Stop'
            $text = if ( $s.Content -is [byte[]] ) { [System.Text.Encoding]::ASCII.GetString( $s.Content ) } else { [string] $s.Content }
            if ( $text -match '([0-9a-fA-F]{64})' ) { $sha = $Matches[1].ToLowerInvariant() }
        } catch { }

        return @{
            Version = $best.Groups[2].Value
            Url     = $base + $file
            Sha256  = $sha
        }
    } catch {
        Write-Host "     could not ask VideoLAN for the latest VLC - $( $_.Exception.Message )" -ForegroundColor 'DarkYellow'
        return $null
    }
}


function Resolve-CPSDownload {
    <#
        .SYNOPSIS
        Works out the current download URL for one app from the catalogue.

        .OUTPUTS
        Hashtable with Url and Version, or $null if the app cannot be
        downloaded automatically (manual downloads and Office).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [hashtable] $App,

        # For d&b only: whether to hunt for a version newer than the one pinned
        # in the catalogue. Turning this off makes the refresh much faster at
        # the cost of having to bump the version by hand a couple of times a year.
        [bool] $ProbeForNewer = $true,

        [int] $ProbeBudgetSeconds = 45
    )

    switch ( $App.Source.Type ) {

        'Direct' {
            return @{ Url = $App.Source.Url; Version = 'latest' }
        }

        'GitHubLatest' {
            return Get-CPSGitHubLatestAsset -Repo $App.Source.Repo -AssetMatch $App.Source.AssetMatch
        }

        'AdobeReader' {
            return Get-CPSAdobeReaderUrl
        }

        'VideoLAN' {
            return Get-CPSVideoLanLatest -Platform $App.Source.Platform -Extension $App.Source.Extension
        }

        'DbAudio' {
            $s = $App.Source

            if ( -not $ProbeForNewer ) {
                # Straight to the pinned version - a single request.
                $version = '{0}.{1}.{2}' -f $s.Major, $s.Minor, $s.Patch
                $url = 'http://swupdate.dbaudio.com/net_update/{0}_V{1}/{0}_V{2}.zip' -f `
                       $s.Product, $s.Major, $version
                return @{ Url = $url; Version = $version }
            }

            return Find-CPSDbAudioLatest -Product $s.Product `
                                         -Major $s.Major `
                                         -Minor $s.Minor `
                                         -Patch $s.Patch `
                                         -BudgetSeconds $ProbeBudgetSeconds
        }

        'Manual' { return $null }
        'Office' { return $null }
        default  { return $null }
    }
}


function Save-CPSDownload {
    <#
        .SYNOPSIS
        Downloads a file, showing progress, and only replaces the existing copy
        once the download has finished successfully.

        .DESCRIPTION
        Writes to a .partial file first and renames on success. That means a
        download interrupted halfway through - someone unplugs the USB, the
        Wi-Fi drops - leaves the previous known-good installer intact rather
        than a corrupt half file that fails silently on site.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [string] $Url,
        [Parameter(Mandatory)] [string] $Destination,
        [string] $DisplayName = 'file'
    )

    $partial = "$Destination.partial"
    $dir     = Split-Path -Parent $Destination
    if ( -not ( Test-Path -LiteralPath $dir ) ) {
        New-Item -Path $dir -ItemType 'Directory' -Force | Out-Null
    }

    if ( Test-Path -LiteralPath $partial ) {
        Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue
    }

    try {
        # BITS is much faster than Invoke-WebRequest for large files and gives
        # a real progress bar, so use it when it is available.
        $useBits = $false
        if ( Get-Command 'Start-BitsTransfer' -ErrorAction SilentlyContinue ) {
            $useBits = $true
        }

        if ( $useBits ) {
            try {
                Start-BitsTransfer -Source $Url -Destination $partial `
                                   -Description "Downloading $DisplayName" -ErrorAction 'Stop'
            } catch {
                # BITS refuses some redirect chains. Fall back quietly.
                $useBits = $false
            }
        }

        if ( -not $useBits ) {
            $ProgressPreference = 'SilentlyContinue'
            Invoke-WebRequest -Uri $Url -OutFile $partial -UseBasicParsing -TimeoutSec 1800 -ErrorAction 'Stop'
        }

        if ( -not ( Test-Path -LiteralPath $partial ) ) {
            throw 'Download produced no file.'
        }

        $size = ( Get-Item -LiteralPath $partial ).Length
        if ( $size -lt 10KB ) {
            throw "Downloaded file is only $size bytes - almost certainly an error page rather than an installer."
        }

        if ( Test-Path -LiteralPath $Destination ) {
            Remove-Item -LiteralPath $Destination -Force
        }
        Rename-Item -LiteralPath $partial -NewName ( Split-Path -Leaf $Destination ) -Force

        # Stamp the file with the time we downloaded it, NOT the time the vendor
        # built it.
        #
        # This matters. BITS preserves the server's Last-Modified header, so a
        # file downloaded today can carry a timestamp from weeks ago - which
        # makes any "is this copy stale?" check completely wrong, and causes
        # perfectly fresh installers to be re-downloaded during a build.
        try {
            $now = Get-Date
            $item = Get-Item -LiteralPath $Destination
            $item.LastWriteTime  = $now
            $item.CreationTime   = $now
        } catch { }

        return @{ Success = $true; Bytes = $size; Error = $null }

    } catch {
        if ( Test-Path -LiteralPath $partial ) {
            Remove-Item -LiteralPath $partial -Force -ErrorAction SilentlyContinue
        }
        return @{ Success = $false; Bytes = 0; Error = $_.Exception.Message }
    }
}


function Format-CPSBytes {
    param( [long] $Bytes )
    if ( $Bytes -ge 1GB ) { return '{0:N2} GB' -f ( $Bytes / 1GB ) }
    if ( $Bytes -ge 1MB ) { return '{0:N1} MB' -f ( $Bytes / 1MB ) }
    if ( $Bytes -ge 1KB ) { return '{0:N0} KB' -f ( $Bytes / 1KB ) }
    return "$Bytes bytes"
}
