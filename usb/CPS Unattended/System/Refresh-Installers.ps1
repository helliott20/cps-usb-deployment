<#
    Refresh-Installers.ps1
    ----------------------
    STAGE 1. Run this on your office PC, with the USB stick plugged in and a
    decent internet connection.

    It goes out to the internet, works out the current version of everything in
    the catalogue, and downloads it into Software\Installers\. After that the
    USB can build a laptop with no internet at all.

    Run it every couple of months, or before a big job. It takes 20-40 minutes
    the first time (Office is a 4GB download) and much less after that.

    USAGE
    -----
    Right-click Refresh-Installers.ps1 and choose "Run with PowerShell",
    or from an admin PowerShell window:

        .\Refresh-Installers.ps1                 Refresh everything
        .\Refresh-Installers.ps1 -SkipOffice     Skip the slow 4GB Office bit
        .\Refresh-Installers.ps1 -Only Chrome,OBS   Just these
        .\Refresh-Installers.ps1 -Force          Re-download even if current
        .\Refresh-Installers.ps1 -SkipInternetCheck   Go straight to downloading
#>

[CmdletBinding()]
param(
    [switch] $SkipOffice,
    [string[]] $Only,
    [switch] $Force,

    # Skip the connectivity test entirely. Useful on a network where the test
    # endpoints are blocked but downloads work perfectly well.
    [switch] $SkipInternetCheck
)

$ErrorActionPreference = 'Continue'

$here = Split-Path -Parent $PSCommandPath
. ( Join-Path $here 'CPS-AppCatalog.ps1' )
. ( Join-Path $here 'CPS-Download.ps1' )
$config = & ( Join-Path $here 'CPS-Config.ps1' )
if ( Test-Path -LiteralPath ( Join-Path $here 'CPS-Drivers.ps1' ) ) {
    . ( Join-Path $here 'CPS-Drivers.ps1' )
}

# The Office Deployment Tool. This is Microsoft's own CDN copy and is always
# the current build, which is why it is used here rather than the Download
# Centre page (that page is JavaScript-generated and cannot be scripted).
$OdtUrl = 'https://officecdn.microsoft.com/pr/wsus/setup.exe'


function Write-Head {
    param( [string] $Text )
    Write-Host ''
    Write-Host "  $Text" -ForegroundColor 'Cyan'
    Write-Host ( '  ' + ( '-' * $Text.Length ) ) -ForegroundColor 'DarkCyan'
}

function Write-Item {
    param(
        [string] $Name,
        [string] $Message,
        [ValidateSet( 'OK', 'WARN', 'FAIL', 'SKIP', 'INFO' )] [string] $Level = 'INFO'
    )
    $colour = switch ( $Level ) {
        'OK'   { 'Green' }
        'WARN' { 'Yellow' }
        'FAIL' { 'Red' }
        'SKIP' { 'DarkGray' }
        default { 'Gray' }
    }
    Write-Host ( '   {0,-34} {1}' -f $Name, $Message ) -ForegroundColor $colour
}


Write-Host ''
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host '   CPS INSTALLER REFRESH' -ForegroundColor 'Cyan'
Write-Host '   Downloading the latest version of everything' -ForegroundColor 'Cyan'
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host ''
Write-Host "   Target folder: $script:SoftwareDir" -ForegroundColor 'DarkGray'

# --- Connectivity check ----------------------------------------------------
# This is advisory, not a gate. The check can fail on a perfectly good
# connection - DNS filtering, a proxy, or an inspecting firewall will all break
# the test endpoints while downloads themselves work fine. So if it fails we
# explain what was tried and let you carry on anyway.
if ( -not $SkipInternetCheck ) {

    Write-Host ''
    Write-Host '   Checking internet connection...' -ForegroundColor 'DarkGray'
    $net = Test-CPSInternet -TimeoutSeconds 10 -Detailed

    if ( $net.Online ) {
        Write-Host "   Connected (via $( $net.Via ))" -ForegroundColor 'Green'
    } else {
        Write-Host ''
        Write-Host '   COULD NOT CONFIRM AN INTERNET CONNECTION' -ForegroundColor 'Yellow'
        Write-Host ''
        Write-Host '   Everything that was tried, and why it failed:' -ForegroundColor 'Gray'
        Write-Host ''
        foreach ( $a in $net.Attempts ) {
            Write-Host "     $( $a.Url )" -ForegroundColor 'DarkGray'
            Write-Host "       $( $a.Error )" -ForegroundColor 'DarkRed'
        }
        Write-Host ''
        Write-Host '   This does NOT always mean you are offline. Common causes:' -ForegroundColor 'Gray'
        Write-Host '     - A proxy that needs credentials' -ForegroundColor 'DarkGray'
        Write-Host '     - DNS filtering or an ad-blocker (Pi-hole, NextDNS) blocking the test sites' -ForegroundColor 'DarkGray'
        Write-Host '     - Endpoint protection inspecting HTTPS' -ForegroundColor 'DarkGray'
        Write-Host '     - Corporate firewall blocking PowerShell specifically' -ForegroundColor 'DarkGray'
        Write-Host ''

        $go = Read-Host '   Try the downloads anyway? (Y/N)'
        if ( $go -notmatch '^[Yy]' ) {
            Write-Host '   Stopped. Nothing was changed.' -ForegroundColor 'Yellow'
            Read-Host '   Press Enter to close'
            exit 1
        }
        Write-Host '   Carrying on - any download that fails will be reported at the end.' -ForegroundColor 'Cyan'
    }
}

# Check we can actually write to the target (a write-protected USB is a
# classic and confusing failure).
#
# -ErrorAction Stop on every call is what makes this work. Out-File and
# New-Item raise NON-TERMINATING errors on access-denied, and this script runs
# with $ErrorActionPreference = 'Continue' - so without it the catch below
# never fires, and a write-protected stick fails 6 GB of downloads one at a
# time instead of stopping here in two seconds.
try {
    foreach ( $d in @( $script:SoftwareDir, $script:InstallersDir, $script:ManualDir, $script:OfficeDir ) ) {
        if ( -not ( Test-Path -LiteralPath $d ) ) {
            # .NET rather than New-Item: New-Item has no -LiteralPath in 5.1,
            # so a folder path containing [ or ] - "D:\Jobs [2026]\..." - would
            # be treated as a wildcard and fail. CreateDirectory is literal,
            # creates intermediate folders, and throws catchably.
            [System.IO.Directory]::CreateDirectory( $d ) | Out-Null
        }
    }

    $probe = Join-Path $script:InstallersDir '.cps-write-test'
    'test' | Out-File -LiteralPath $probe -Force -ErrorAction 'Stop'
    # Deliberately SilentlyContinue: creating the file is the test, deleting it
    # is not. Antivirus scanning a just-written file can cause a transient
    # sharing violation, and failing the whole refresh over a stray 6-byte file
    # would be worse than leaving it behind.
    Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
} catch {
    Write-Host ''
    Write-Host "   CANNOT WRITE TO $script:InstallersDir" -ForegroundColor 'Red'
    Write-Host '   Check the USB stick is not write-protected and that you have permission.' -ForegroundColor 'Red'
    Write-Host ''
    Write-Host "   $( $_.Exception.Message )" -ForegroundColor 'DarkRed'
    Write-Host ''
    Read-Host '   Press Enter to close'
    exit 1
}

# --- Are we in the right folder? -------------------------------------------
# The classic mistake is running this from a copy in Downloads rather than from
# the USB. Everything then downloads again, several GB, into the wrong place.
# If the Software folder is empty but a manifest says things were fetched
# before, that is almost certainly what has happened.
$existingFiles = @( Get-ChildItem -LiteralPath $script:SoftwareDir -File -Recurse -ErrorAction SilentlyContinue )
$manifestFile  = Join-Path $script:SoftwareDir 'refresh-manifest.json'

if ( $existingFiles.Count -lt 5 -and ( Test-Path -LiteralPath $manifestFile ) ) {
    Write-Host ''
    Write-Host '   HANG ON - THIS MIGHT BE THE WRONG FOLDER' -ForegroundColor 'Yellow'
    Write-Host ''
    Write-Host "   $script:SoftwareDir" -ForegroundColor 'White'
    Write-Host ''
    Write-Host "   There are only $( $existingFiles.Count ) files here, but a manifest says" -ForegroundColor 'Yellow'
    Write-Host '   installers have been downloaded before. That usually means' -ForegroundColor 'Yellow'
    Write-Host '   the real ones are somewhere else - on the USB stick.' -ForegroundColor 'Yellow'
    Write-Host ''
    Write-Host '   Carrying on will download everything again (about 6 GB)' -ForegroundColor 'Yellow'
    Write-Host '   into THIS folder.' -ForegroundColor 'Yellow'
    Write-Host ''
    $go = Read-Host '   Type YES to download anyway, or press Enter to stop'
    if ( $go -ne 'YES' ) {
        Write-Host ''
        Write-Host '   Stopped. Run this from the USB stick instead.' -ForegroundColor 'Green'
        Write-Host ''
        Read-Host '   Press Enter to close'
        exit 0
    }
}

$catalog = Get-CPSAppCatalog
if ( $Only ) {
    $catalog = @( $catalog | Where-Object { $Only -contains $_.Key } )
    if ( -not $catalog ) {
        Write-Host "   No apps matched -Only $( $Only -join ',' )" -ForegroundColor 'Red'
        Write-Host '   Valid keys: ' -NoNewline
        Write-Host ( ( Get-CPSAppCatalog | ForEach-Object { $_.Key } ) -join ', ' ) -ForegroundColor 'Yellow'
        exit 1
    }
}

$summary  = @()
$started  = Get-Date

# Records when each installer was actually downloaded.
#
# This exists because a file's own timestamp is not trustworthy: vendors serve
# a Last-Modified header of their build date, so an installer fetched today can
# look weeks old on disk. Deploy-CPS reads this manifest to decide whether a
# cached installer is genuinely stale, rather than re-downloading things that
# are perfectly current.
$manifestPath = Join-Path $script:SoftwareDir 'refresh-manifest.json'
$downloadDates = @{}
if ( Test-Path -LiteralPath $manifestPath ) {
    try {
        $existing = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
        foreach ( $prop in $existing.PSObject.Properties ) {
            $downloadDates[ $prop.Name ] = $prop.Value
        }
    } catch { }
}


# ===========================================================================
# AUTOMATIC DOWNLOADS
# ===========================================================================

Write-Head 'Downloading software'

$auto = @( $catalog | Where-Object { $_.Source.Type -notin @( 'Manual', 'Office' ) } )
$n = 0

foreach ( $app in $auto ) {
    $n++
    Write-Progress -Id 1 -Activity 'Refreshing installers' `
                   -Status "$( $app.Name )  ($n of $( $auto.Count ))" `
                   -PercentComplete ( 100 * $n / $auto.Count )

    $dest = Join-Path $script:InstallersDir $app.File

    # --- Is the copy we already have good enough? ---------------------------
    #
    # This used to skip only files downloaded in the LAST 24 HOURS, which meant
    # that refreshing a stick filled a fortnight ago re-downloaded all 6 GB for
    # nothing. These installers change every few months, not daily.
    #
    # Two gates now, cheapest first:
    #   1. Younger than RefreshMaxAgeDays (default 30)  -> skip, no network.
    #   2. Older than that                              -> ask the server how
    #      big the file is and compare. Same size means the same build, so
    #      skip and re-stamp it rather than pulling it down again.
    #
    # Gate 2 happens further down, after the URL has been resolved, because for
    # d&b we do not know the URL until the version probe has run.
    $haveLocal = Test-Path -LiteralPath $dest
    $localSize = 0L

    if ( -not $Force -and $haveLocal ) {
        $item      = Get-Item -LiteralPath $dest
        $localSize = $item.Length
        $age       = ( Get-Date ) - $item.LastWriteTime

        # $null -ne, not a plain truthiness test: 0 is falsy, and 0 is a
        # perfectly sensible value meaning "always check the server".
        $maxAge = 30
        if ( $null -ne $config.RefreshMaxAgeDays ) { $maxAge = [int] $config.RefreshMaxAgeDays }

        # AlwaysCheck: a release rebuilt in place under the same tag can be
        # new however recently the stick was filled, so always ask GitHub.
        if ( $age.TotalDays -lt $maxAge -and -not $app.Source.AlwaysCheck ) {
            $howOld = $( if ( $age.TotalDays -lt 1 ) { 'today' }
                         elseif ( $age.TotalDays -lt 2 ) { 'yesterday' }
                         else { '{0} days ago' -f [math]::Floor( $age.TotalDays ) } )
            Write-Item -Name $app.Name -Message "already have it (fetched $howOld)" -Level 'SKIP'
            $summary += @{ Name = $app.Name; Result = 'Current'; Level = 'SKIP' }
            # Still record it as current, so a build does not think it is stale.
            if ( -not $downloadDates.ContainsKey( $app.Key ) ) {
                $downloadDates[ $app.Key ] = $item.LastWriteTime.ToString( 'o' )
            }
            continue
        }
    }

    # --- Work out the URL ---
    # For d&b this can take a little while: they publish no "latest" link, so
    # the script has to try version numbers to find the newest. Set
    # DbAudioVersionProbe to $false in CPS-Config.ps1 to skip that.
    $probe = $true
    if ( $null -ne $config.DbAudioVersionProbe ) { $probe = [bool] $config.DbAudioVersionProbe }
    $budget = 45
    if ( $config.DbAudioProbeSeconds ) { $budget = [int] $config.DbAudioProbeSeconds }

    $note = 'checking...'
    if ( $app.Source.Type -eq 'DbAudio' -and $probe ) {
        $note = 'looking for the newest version (up to ' + $budget + 's)...'
    }
    Write-Host ( '   {0,-34} {1}' -f $app.Name, $note ) -ForegroundColor 'DarkGray'

    $resolved = $null
    try {
        $resolved = Resolve-CPSDownload -App $app -ProbeForNewer $probe -ProbeBudgetSeconds $budget
    } catch { }

    if ( -not $resolved -or -not $resolved.Url ) {
        Write-Item -Name $app.Name -Message 'could not work out a download link' -Level 'FAIL'
        $summary += @{ Name = $app.Name; Result = 'No download link'; Level = 'FAIL' }
        continue
    }

    # --- Gate 2: has it actually changed on the server? ---------------------
    # Only reached for files older than RefreshMaxAgeDays. One HEAD request is
    # a lot cheaper than re-downloading a few hundred megabytes to end up with
    # a byte-identical file.
    # Where GitHub gives the file's SHA-256, compare that instead of sizes:
    # exact, and needs no extra request.
    if ( -not $Force -and $haveLocal -and $resolved.Sha256 ) {
        if ( Test-CPSSameFile -Path $dest -Sha256 $resolved.Sha256 ) {
            Write-Item -Name $app.Name -Message ( 'already the latest build (' + ( Format-CPSBytes $localSize ) + ')' ) -Level 'SKIP'
            $summary += @{ Name = $app.Name; Result = 'Unchanged'; Level = 'SKIP' }
            $downloadDates[ $app.Key ] = ( Get-Date ).ToString( 'o' )
            continue
        }
        Write-Host ( '   {0,-34} {1}' -f '', 'new build on GitHub' ) -ForegroundColor 'DarkGray'
    } elseif ( -not $Force -and $haveLocal -and $localSize -gt 0 ) {
        $remoteSize = Get-CPSRemoteSize -Url $resolved.Url
        if ( $remoteSize -and $remoteSize -eq $localSize ) {
            Write-Item -Name $app.Name -Message ( 'unchanged on the server (' + ( Format-CPSBytes $localSize ) + ') - keeping the copy we have' ) -Level 'SKIP'
            $summary += @{ Name = $app.Name; Result = 'Unchanged'; Level = 'SKIP' }

            # The file's timestamp is deliberately NOT touched here.
            #
            # Re-stamping it would make it younger than RefreshMaxAgeDays again,
            # so gate 1 would skip it on every future refresh and this size check
            # would never run a second time. A release that changed but happened
            # to be the same byte length would then be frozen on the stick
            # permanently. It would also make LAST-REFRESH.txt claim a fetch date
            # that never happened.
            #
            # Recording the check in $downloadDates is enough: that is what a
            # build reads to decide whether a cached installer is stale.
            $downloadDates[ $app.Key ] = ( Get-Date ).ToString( 'o' )
            continue
        }
        if ( $remoteSize -and $remoteSize -ne $localSize ) {
            Write-Host ( '   {0,-34} {1}' -f '', ( 'new version available ({0} -> {1})' -f ( Format-CPSBytes $localSize ), ( Format-CPSBytes $remoteSize ) ) ) -ForegroundColor 'DarkGray'
        }
    }

    # --- Download it ---
    $r = Save-CPSDownload -Url $resolved.Url -Destination $dest -DisplayName $app.Name

    if ( $r.Success ) {
        $ver = ''
        if ( $resolved.Version -and $resolved.Version -ne 'latest' ) { $ver = " v$( $resolved.Version )" }
        Write-Item -Name $app.Name -Message ( 'downloaded' + $ver + ' (' + ( Format-CPSBytes $r.Bytes ) + ')' ) -Level 'OK'
        $summary += @{ Name = $app.Name; Result = "Downloaded$ver"; Level = 'OK' }
        $downloadDates[ $app.Key ] = ( Get-Date ).ToString( 'o' )
    } else {
        Write-Item -Name $app.Name -Message "FAILED - $( $r.Error )" -Level 'FAIL'
        $summary += @{ Name = $app.Name; Result = "Failed: $( $r.Error )"; Level = 'FAIL' }
    }
}
Write-Progress -Id 1 -Activity 'Refreshing installers' -Completed


# ===========================================================================
# BRANDING
# ===========================================================================
# The answer file also sets the wallpaper, but it fetches it from the internet
# during Windows setup - so on an offline build it quietly fails and you get no
# branding at all. Caching it here means the deploy script can set it from the
# USB with no network.

Write-Head 'Branding'

$brandingDir = Join-Path $script:SoftwareDir 'Branding'
if ( -not ( Test-Path -LiteralPath $brandingDir ) ) {
    New-Item -Path $brandingDir -ItemType 'Directory' -Force | Out-Null
}

$wallName = 'Wallpaper.jpg'
if ( $config.WallpaperLocalName ) { $wallName = $config.WallpaperLocalName }
$wallPath = Join-Path $brandingDir $wallName

$needWallpaper = $Force -or -not ( Test-Path -LiteralPath $wallPath )

if ( $needWallpaper ) {
    if ( $config.WallpaperUrl ) {
        $r = Save-CPSDownload -Url $config.WallpaperUrl -Destination $wallPath -DisplayName 'CPS wallpaper'
        if ( $r.Success ) {
            Write-Item -Name 'CPS wallpaper' -Message "cached ($( Format-CPSBytes $r.Bytes ))" -Level 'OK'
            $summary += @{ Name = 'CPS wallpaper'; Result = 'Cached'; Level = 'OK' }
        } else {
            Write-Item -Name 'CPS wallpaper' -Message "could not download - $( $r.Error )" -Level 'WARN'
            Write-Host "     Save it yourself to: $wallPath" -ForegroundColor 'DarkGray'
            Write-Host "     From: $( $config.WallpaperUrl )" -ForegroundColor 'DarkGray'
            $summary += @{ Name = 'CPS wallpaper'; Result = 'Not cached'; Level = 'WARN' }
        }
    } else {
        Write-Item -Name 'CPS wallpaper' -Message 'no WallpaperUrl set in CPS-Config.ps1' -Level 'SKIP'
    }
} else {
    $size = Format-CPSBytes ( Get-Item -LiteralPath $wallPath ).Length
    Write-Item -Name 'CPS wallpaper' -Message "already cached ($size)" -Level 'SKIP'
}


# ===========================================================================
# HP IMAGE ASSISTANT
# ===========================================================================
# HP's driver tool, used by the "HP and Lenovo drivers" step of a build. Only the tool
# itself is cached here (about 7 MB). The drivers it installs depend on the
# model, so they are fetched during the build and then kept on the stick in
# Software\HP\SoftPaqs\ for next time.

if ( ( Get-Command 'Update-CPSHPIAOnStick' -ErrorAction SilentlyContinue ) -and
     -not ( $config.ContainsKey( 'HPDrivers' ) -and -not $config.HPDrivers ) -and
     -not $Only ) {

    Write-Head 'HP drivers'
    $hp = Update-CPSHPIAOnStick -Force:$Force
    Write-Item -Name $hp.Name -Message $hp.Result -Level $hp.Level
    $summary += $hp

    # Wi-Fi and Ethernet drivers in $WinPEDriver$, so Windows Setup has Wi-Fi.
    if ( Get-Command 'Update-CPSWinPENetworkDrivers' -ErrorAction SilentlyContinue ) {
        $script:CPSConfigCache = $config
        foreach ( $wd in @( Update-CPSWinPENetworkDrivers -Force:$Force ) ) {
            Write-Item -Name $wd.Name -Message $wd.Result -Level $wd.Level
            $summary += $wd
        }
    }

    $models = @( Get-ChildItem -LiteralPath ( Join-Path $script:HPDir 'SoftPaqs' ) -Directory -ErrorAction SilentlyContinue )
    if ( $models.Count -gt 0 ) {
        Write-Item -Name 'HP saved drivers' -Message "saved for $( $models.Count ) model(s): $( ( $models | ForEach-Object { $_.Name } ) -join ', ' )" -Level 'INFO'
    }
}


# ===========================================================================
# LENOVO DRIVER TOOL
# ===========================================================================
# The same for Lenovo laptops: their driver tool (a few MB), and the Wi-Fi
# and Ethernet drivers of each model on the option 6 list.

if ( ( Get-Command 'Update-CPSLenovoToolOnStick' -ErrorAction SilentlyContinue ) -and
     -not ( $config.ContainsKey( 'LenovoDrivers' ) -and -not $config.LenovoDrivers ) -and
     -not $Only ) {

    Write-Head 'Lenovo drivers'
    $script:CPSConfigCache = $config
    foreach ( $ln in @( Update-CPSLenovoToolOnStick -Force:$Force ) + @( Update-CPSWinPELenovoDrivers -Force:$Force ) ) {
        if ( -not $ln ) { continue }
        Write-Item -Name $ln.Name -Message $ln.Result -Level $ln.Level
        $summary += $ln
    }
}


# ===========================================================================
# MANUAL DOWNLOADS - just check whether they are there
# ===========================================================================

Write-Head 'Manual downloads'

$manual = @( Get-CPSAppCatalog | Where-Object { $_.Source.Type -eq 'Manual' } )
foreach ( $app in $manual ) {
    $found = Find-CPSInstaller -App $app
    if ( $found ) {
        $size = Format-CPSBytes ( Get-Item -LiteralPath $found ).Length
        Write-Item -Name $app.Name -Message "present ($size)" -Level 'OK'
        $summary += @{ Name = $app.Name; Result = 'Present (manual)'; Level = 'OK' }
    } else {
        Write-Item -Name $app.Name -Message 'MISSING - see below' -Level 'WARN'
        $summary += @{ Name = $app.Name; Result = 'Missing - download by hand'; Level = 'WARN' }
    }
}

$missing = @( $manual | Where-Object { -not ( Find-CPSInstaller -App $_ ) } )
if ( $missing ) {
    Write-Host ''
    Write-Host '   These cannot be downloaded automatically. Get them yourself and drop' -ForegroundColor 'Yellow'
    Write-Host '   them anywhere under the Software folder:' -ForegroundColor 'Yellow'
    Write-Host ''
    foreach ( $m in $missing ) {
        Write-Host "     $( $m.Name )" -ForegroundColor 'White'
        if ( $m.Source.PageUrl ) { Write-Host "       $( $m.Source.PageUrl )" -ForegroundColor 'Cyan' }
        Write-Host "       $( $m.Source.Instructions )" -ForegroundColor 'DarkGray'
        Write-Host ''
    }
}


# ===========================================================================
# MICROSOFT 365
# ===========================================================================

if ( -not $SkipOffice -and ( -not $Only -or $Only -contains 'Office' ) ) {

    Write-Head 'Microsoft 365'

    $odtExe = Join-Path $script:OfficeDir 'setup.exe'

    $officeMaxAge = 30
    if ( $null -ne $config.RefreshMaxAgeDays ) { $officeMaxAge = [int] $config.RefreshMaxAgeDays }

    # --- Get the Office Deployment Tool ---
    $needOdt = $Force -or -not ( Test-Path -LiteralPath $odtExe )
    if ( -not $needOdt ) {
        $age = ( Get-Date ) - ( Get-Item -LiteralPath $odtExe ).LastWriteTime
        if ( $age.TotalDays -gt $officeMaxAge ) { $needOdt = $true }
    }

    if ( $needOdt ) {
        $r = Save-CPSDownload -Url $OdtUrl -Destination $odtExe -DisplayName 'Office Deployment Tool'
        if ( $r.Success ) {
            Write-Item -Name 'Office Deployment Tool' -Message "downloaded ($( Format-CPSBytes $r.Bytes ))" -Level 'OK'
        } else {
            Write-Item -Name 'Office Deployment Tool' -Message "FAILED - $( $r.Error )" -Level 'FAIL'
        }
    } else {
        Write-Item -Name 'Office Deployment Tool' -Message 'already current' -Level 'SKIP'
    }

    # --- Download the Office payload itself ---
    #
    # THE EXPENSIVE ONE. Roughly 4 GB, 15-40 minutes, and it used to run on
    # EVERY refresh with no freshness check whatsoever.
    #
    # The Deployment Tool is only partly clever about this. It compares the
    # build on the CDN with what is in Office\Data and skips identical files -
    # but Current Channel ships a new build most months, and when it does, ODT
    # pulls the whole payload again. So a refresh a few weeks apart re-downloads
    # 4 GB whether or not anything about the deployment has changed.
    #
    # Gate it the same way as everything else: if a payload is already cached
    # and is younger than RefreshMaxAgeDays, do not even start ODT.
    $officeSkip = $false
    $dataDirPre = Join-Path $script:OfficeDir 'Office\Data'

    if ( -not $Force -and ( Test-Path -LiteralPath $dataDirPre ) ) {
        $cached = @( Get-ChildItem -LiteralPath $dataDirPre -Recurse -File -ErrorAction SilentlyContinue )
        if ( $cached.Count -gt 0 ) {
            $cachedBytes = ( $cached | Measure-Object -Property 'Length' -Sum ).Sum
            $newest      = ( $cached | Sort-Object -Property 'LastWriteTime' -Descending | Select-Object -First 1 ).LastWriteTime
            $cacheAge    = ( Get-Date ) - $newest

            # A partial payload is worse than none - it looks cached but a build
            # would install a broken Office. Anything under 1 GB is not a
            # complete Microsoft 365 download.
            if ( $cachedBytes -lt 1GB ) {
                Write-Item -Name 'Office payload' -Message ( 'only ' + ( Format-CPSBytes $cachedBytes ) + ' cached - looks incomplete, fetching it again' ) -Level 'WARN'
            } elseif ( $cacheAge.TotalDays -lt $officeMaxAge ) {
                $days = [math]::Floor( $cacheAge.TotalDays )
                $when = $( if ( $days -lt 1 ) { 'today' } elseif ( $days -eq 1 ) { 'yesterday' } else { "$days days ago" } )
                Write-Item -Name 'Office payload' -Message ( 'already cached (' + ( Format-CPSBytes $cachedBytes ) + ", fetched $when) - skipping the 4GB download" ) -Level 'SKIP'
                Write-Host '     Use -Force, or set RefreshMaxAgeDays lower (menu option 6), to fetch it again.' -ForegroundColor 'DarkGray'
                $summary += @{ Name = 'Microsoft 365'; Result = 'Payload current'; Level = 'SKIP' }
                $officeSkip = $true
            }
        }
    }

    if ( -not $officeSkip -and ( Test-Path -LiteralPath $odtExe ) ) {

        $excludes = ''
        foreach ( $x in $config.OfficeExcludeApps ) {
            $excludes += "      <ExcludeApp ID=`"$x`" />`r`n"
        }

        $downloadXml = @"
<Configuration ID="CPS-Download">
  <Add OfficeClientEdition="$( $config.OfficeEdition )" Channel="$( $config.OfficeChannel )">
    <Product ID="$( $config.OfficeProductId )">
      <Language ID="$( $config.OfficeLanguage )" />
$excludes    </Product>
  </Add>
  <Display Level="None" AcceptEULA="TRUE" />
</Configuration>
"@
        $dlCfg = Join-Path $script:OfficeDir 'CPS-download.xml'
        Set-Content -LiteralPath $dlCfg -Value $downloadXml -Encoding 'UTF8' -Force

        Write-Host ''
        Write-Host '   Downloading the Office payload. This is about 4GB and is by far the' -ForegroundColor 'Yellow'
        Write-Host '   slowest part - 15 to 40 minutes depending on your connection.' -ForegroundColor 'Yellow'
        Write-Host '   There is no progress bar; that is normal. Leave it running.' -ForegroundColor 'DarkGray'
        Write-Host ''

        $before = Get-Date
        try {
            # -Wait has no timeout. ODT produces no console output and retries
            # internally, so on a captive-portal or half-dead connection it can
            # sit there indefinitely with the operator unable to tell a slow
            # download from a permanent hang - and the message above has just
            # told them "there is no progress bar, leave it running".
            #
            # Two hours is roughly three times the worst realistic case.
            $proc = Start-Process -FilePath $odtExe -ArgumentList "/download `"$dlCfg`"" `
                                  -PassThru -NoNewWindow -WorkingDirectory $script:OfficeDir -ErrorAction 'Stop'

            # Touching .Handle here is NOT pointless - do not delete it.
            #
            # Start-Process -PassThru without -Wait hands back a Process object
            # that has not cached the native handle. Once the process exits,
            # .NET has nothing left to read the exit status from and .ExitCode
            # comes back $null. That is what produced "FAILED (exit code )" with
            # an empty bracket on a 4 GB download that had in fact succeeded.
            #
            # Reading .Handle forces the handle to be opened and retained, so
            # .ExitCode is still readable afterwards.
            $null = $proc.Handle

            if ( -not $proc.WaitForExit( 120 * 60 * 1000 ) ) {
                try { $proc.Kill() } catch { }
                Write-Item -Name 'Office payload' -Message 'gave up after 2 hours - the download was not progressing' -Level 'FAIL'
                Write-Host '     Check the connection and run the refresh again. Part-downloaded files are kept,' -ForegroundColor 'DarkGray'
                Write-Host '     so a second attempt resumes rather than starting from scratch.' -ForegroundColor 'DarkGray'
                $summary += @{ Name = 'Microsoft 365'; Result = 'Payload download timed out'; Level = 'FAIL' }
                $proc = $null
            }

            # Judge this by WHAT IS ON DISK, not by the exit code.
            #
            # The payload either downloaded or it did not, and that is directly
            # observable. The exit code is a weaker signal: ODT is not always
            # careful about it, and the handle problem above showed how easily
            # it can come back empty. A 4 GB download reported as failed - when
            # the files are sitting right there - sends someone off to re-run a
            # 40 minute job for nothing.
            $dataDir = Join-Path $script:OfficeDir 'Office\Data'
            $bytes   = 0L
            if ( Test-Path -LiteralPath $dataDir ) {
                $bytes = [long] ( ( Get-ChildItem -LiteralPath $dataDir -Recurse -File -ErrorAction SilentlyContinue |
                                    Measure-Object -Property 'Length' -Sum ).Sum )
            }

            $code = $( if ( $proc ) { $proc.ExitCode } else { $null } )
            $mins = [math]::Round( ( ( Get-Date ) - $before ).TotalMinutes, 1 )

            if ( $bytes -ge 1GB ) {
                Write-Item -Name 'Office payload' -Message "cached ($( Format-CPSBytes $bytes ), took $mins min)" -Level 'OK'
                $summary += @{ Name = 'Microsoft 365'; Result = 'Payload cached'; Level = 'OK' }

                # Worth surfacing, but not worth failing over.
                if ( $null -ne $code -and $code -ne 0 ) {
                    Write-Host "     (the Deployment Tool exited with code $code, but the payload is present and complete)" -ForegroundColor 'DarkGray'
                }
            } elseif ( $proc ) {
                # $proc is deliberately $null after a timeout, which has already
                # been reported above - without this guard that case would be
                # logged twice.
                $shown = $( if ( $null -ne $code ) { $code } else { 'not reported' } )
                Write-Item -Name 'Office payload' -Message "FAILED (exit code $shown)" -Level 'FAIL'
                if ( $bytes -gt 0 ) {
                    Write-Host "     Only $( Format-CPSBytes $bytes ) was downloaded - that is a partial payload." -ForegroundColor 'DarkGray'
                    Write-Host '     Run the update again; it resumes rather than starting over.' -ForegroundColor 'DarkGray'
                } else {
                    Write-Host '     Nothing was downloaded at all.' -ForegroundColor 'DarkGray'
                    Write-Host '     Most likely cause: the wrong OfficeProductId setting (menu option 6).' -ForegroundColor 'DarkGray'
                    Write-Host "     Currently set to: $( $config.OfficeProductId )" -ForegroundColor 'DarkGray'
                }
                $summary += @{ Name = 'Microsoft 365'; Result = "Payload download failed (code $shown)"; Level = 'FAIL' }
            }
        } catch {
            Write-Item -Name 'Office payload' -Message "FAILED - $( $_.Exception.Message )" -Level 'FAIL'
            $summary += @{ Name = 'Microsoft 365'; Result = 'Payload download failed'; Level = 'FAIL' }
        }
    }

} else {
    Write-Head 'Microsoft 365'
    Write-Item -Name 'Microsoft 365' -Message 'skipped' -Level 'SKIP'
}


# ===========================================================================
# MANIFEST
# ===========================================================================

# Machine-readable record of when each installer was fetched. Deploy-CPS uses
# this to avoid re-downloading installers that are already current.
try {
    $downloadDates | ConvertTo-Json -Depth 3 |
        Out-File -FilePath ( Join-Path $script:SoftwareDir 'refresh-manifest.json' ) -Encoding 'UTF8' -Force
} catch { }

$manifestPath = Join-Path $script:SoftwareDir 'LAST-REFRESH.txt'
$lines = @()
$lines += 'CPS deployment USB - installer manifest'
$lines += "Refreshed: $( Get-Date -Format 'dddd d MMMM yyyy, HH:mm' )"
$lines += "By: $env:USERNAME on $env:COMPUTERNAME"
$lines += ''
$lines += 'Files in Software\:'
$lines += ''

Get-ChildItem -LiteralPath $script:SoftwareDir -File -Recurse -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -ne 'LAST-REFRESH.txt' } |
    Sort-Object -Property 'FullName' |
    ForEach-Object {
        $rel = $_.FullName.Substring( $script:SoftwareDir.Length ).TrimStart( '\' )
        $lines += ( '  {0,-62} {1,10}   {2}' -f $rel, ( Format-CPSBytes $_.Length ), $_.LastWriteTime.ToString( 'yyyy-MM-dd' ) )
    }

try {
    $lines | Out-File -FilePath $manifestPath -Encoding 'UTF8' -Force
} catch { }


# ===========================================================================
# SUMMARY
# ===========================================================================

$elapsed = ( Get-Date ) - $started
$okCount   = @( $summary | Where-Object { $_.Level -eq 'OK' } ).Count
$failCount = @( $summary | Where-Object { $_.Level -eq 'FAIL' } ).Count
$warnCount = @( $summary | Where-Object { $_.Level -eq 'WARN' } ).Count

$totalBytes = 0
try {
    $totalBytes = ( Get-ChildItem -LiteralPath $script:SoftwareDir -Recurse -File -ErrorAction SilentlyContinue |
                    Measure-Object -Property 'Length' -Sum ).Sum
} catch { }

Write-Host ''
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host '   REFRESH COMPLETE' -ForegroundColor 'Cyan'
Write-Host '  ================================================' -ForegroundColor 'Cyan'
Write-Host ''
Write-Host "   Downloaded OK: $okCount     Needs attention: $warnCount     Failed: $failCount" -ForegroundColor 'White'
Write-Host "   Software folder is now $( Format-CPSBytes $totalBytes )" -ForegroundColor 'White'
Write-Host ( '   Took {0:hh\:mm\:ss}' -f $elapsed ) -ForegroundColor 'DarkGray'
Write-Host "   Manifest written to $manifestPath" -ForegroundColor 'DarkGray'
Write-Host ''

if ( $failCount -gt 0 ) {
    Write-Host '   FAILED:' -ForegroundColor 'Red'
    $summary | Where-Object { $_.Level -eq 'FAIL' } | ForEach-Object {
        Write-Host "     - $( $_.Name ): $( $_.Result )" -ForegroundColor 'Red'
    }
    Write-Host ''
    Write-Host '   The USB will still work - the deploy script uses whatever is there.' -ForegroundColor 'DarkGray'
    Write-Host '   Anything that failed simply keeps its previous version.' -ForegroundColor 'DarkGray'
    Write-Host ''
}

Read-Host '   Press Enter to close'

# Tell the caller whether anything failed. Without this the script falls off
# the end returning 0 whatever happened, so CPS MENU.cmd could never detect a
# failed download - which is exactly what its warning message is written for.
if ( $failCount -gt 0 ) { exit 1 }
exit 0
