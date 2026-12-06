<#
    Update-CPSKit.ps1
    -----------------
    Brings the scripts on this stick up to date from GitHub.

    Run by CPS MENU.cmd before the software download (option 3), or on its
    own (option 8). It only ever replaces the kit's own files - the menu, the
    scripts, the guide and the wallpaper. It NEVER touches:

        Software\            the installers (gigabytes - these come from
                             Refresh-Installers.ps1, not from GitHub)
        System\CPS-Local.ps1 this stick's password, token and settings
        autounattend.xml     the answer file

    HOW IT DECIDES
    --------------
    UpdateChannel = 'release' (normal)
        Asks GitHub for the latest release. If its version is newer than
        System\VERSION, downloads the release's zip and installs it.

    UpdateChannel = 'main' (testing)
        Installs whatever is on the branch right now, if the commit differs
        from the one recorded in System\COMMIT.

    SAFETY
    ------
    - No internet, GitHub down, bad token: says so and exits. The menu then
      carries on with the scripts already on the stick. Never fatal.
    - The download is unpacked and every .ps1 in it is PARSED before anything
      on the stick is touched. A release with a syntax error is refused.
    - The files it replaces are copied to a hidden .previous-version folder
      first, so a bad release can be undone by copying them back.
    - CPS MENU.cmd is running while this runs, and cmd.exe reads a batch file
      from disk as it goes - overwriting it mid-run makes it execute garbage.
      So the new menu is written as "CPS MENU.cmd.new" and the menu swaps
      itself over when this script returns.

    EXIT CODES
    ----------
    0   Up to date, updated, or deliberately skipped
    1   Tried and failed - the stick is unchanged (or restorable, see above)

    PARAMETERS
    ----------
    -Force          Reinstall even if the version is the same
    -CheckOnly      Report whether an update exists, change nothing
    -Channel main   Override UpdateChannel for this run
#>

[CmdletBinding()]
param(
    [switch] $Force,
    [switch] $CheckOnly,
    [ValidateSet( 'release', 'main' )]
    [string] $Channel
)

$ErrorActionPreference = 'Continue'

$here    = Split-Path -Parent $PSCommandPath     # ...\CPS Unattended\System
$kitRoot = Split-Path -Parent $here              # ...\CPS Unattended
$usbRoot = Split-Path -Parent $kitRoot           # the drive root, normally

. ( Join-Path $here 'CPS-LocalSettings.ps1' )

$UserAgent = 'CPS-USB-Updater'


# ===========================================================================
# OUTPUT
# ===========================================================================

function Write-Step {
    param( [string] $Text, [string] $Colour = 'White' )
    Write-Host "   $Text" -ForegroundColor $Colour
}

function Exit-Update {
    param( [int] $Code, [string] $Message, [string] $Colour = 'Yellow' )
    if ( $Message ) { Write-Step $Message $Colour }
    Write-Host ''
    exit $Code
}

Write-Host ''
Write-Host '  ----------------------------------------------------------' -ForegroundColor 'DarkCyan'
Write-Host '    CHECKING FOR NEWER CPS SCRIPTS' -ForegroundColor 'Cyan'
Write-Host '  ----------------------------------------------------------' -ForegroundColor 'DarkCyan'


# ===========================================================================
# SETTINGS
# ===========================================================================

$config = & ( Join-Path $here 'CPS-Config.ps1' )

if ( -not $Force -and $config.AutoUpdate -eq $false ) {
    Exit-Update 0 'Script updates are switched off on this stick (AutoUpdate). Skipping.' 'DarkGray'
}

$repo = [string] $config.UpdateRepo
if ( $repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' ) {
    Exit-Update 0 'No GitHub repository is set (UpdateRepo). Skipping.' 'DarkGray'
}

if ( -not $Channel ) { $Channel = [string] $config.UpdateChannel }
if ( $Channel -ne 'main' ) { $Channel = 'release' }
$branch = [string] $config.UpdateBranch
if ( -not $branch ) { $branch = 'main' }

$token = [string] $config.GitHubToken

$versionFile = Join-Path $here 'VERSION'
$commitFile  = Join-Path $here 'COMMIT'
$localVersion = '0.0.0'
if ( Test-Path -LiteralPath $versionFile ) { $localVersion = ( [System.IO.File]::ReadAllText( $versionFile ) ).Trim() }
$localCommit = ''
if ( Test-Path -LiteralPath $commitFile )  { $localCommit  = ( [System.IO.File]::ReadAllText( $commitFile ) ).Trim() }

Write-Step ( 'This stick:  version {0}' -f $localVersion ) 'DarkGray'
Write-Step ( 'Source:      github.com/{0}  ({1})' -f $repo, $( if ( $Channel -eq 'main' ) { "branch $branch" } else { 'latest release' } ) ) 'DarkGray'
Write-Host ''


# ===========================================================================
# NETWORK
# ===========================================================================

# Windows PowerShell 5.1 can default to TLS 1.0, which GitHub refuses.
try {
    $protocols = [Net.SecurityProtocolType]::Tls12
    if ( [enum]::GetNames( [Net.SecurityProtocolType] ) -contains 'Tls13' ) {
        $protocols = $protocols -bor [Net.SecurityProtocolType]::Tls13
    }
    [Net.ServicePointManager]::SecurityProtocol = $protocols
} catch { }
try { [Net.WebRequest]::DefaultWebProxy.Credentials = [Net.CredentialCache]::DefaultNetworkCredentials } catch { }


function Get-CPSHttpError {
    <# Turns a web exception into a sentence a person can act on. #>
    param( $ErrorRecord )

    $status = $null
    try { $status = [int] $ErrorRecord.Exception.Response.StatusCode } catch { }
    if ( -not $status ) {
        try { $status = [int] $ErrorRecord.Exception.InnerException.Response.StatusCode } catch { }
    }

    switch ( $status ) {
        401 { return 'GitHub rejected the token - it has probably expired. Set a new one with menu option 6.' }
        403 { return 'GitHub refused the request (too many requests from this network, or the token lacks access). Try again later.' }
        404 {
            if ( $token ) { return "GitHub could not find $repo with this token. Check the token has access to that repository, and that a release has been published." }
            return "GitHub could not find $repo. If the repository is private, set a GitHub token with menu option 6. Otherwise check a release has been published."
        }
    }
    if ( $status ) { return "GitHub returned error $status." }
    return "Could not reach GitHub ($( $ErrorRecord.Exception.Message )). No internet, or it is blocked here."
}

function Invoke-CPSGitHubApi {
    param( [string] $Path )
    $headers = @{
        'User-Agent'           = $UserAgent
        'Accept'               = 'application/vnd.github+json'
        'X-GitHub-Api-Version' = '2022-11-28'
    }
    if ( $token ) { $headers['Authorization'] = "Bearer $token" }
    return ( Invoke-RestMethod -Uri "https://api.github.com/$Path" -Headers $headers -TimeoutSec 30 -UseBasicParsing -ErrorAction 'Stop' )
}

function Save-CPSGitHubFile {
    <#
        Downloads a release asset or a branch archive.

        Both answer with a redirect to a pre-signed download URL. The token
        must go to api.github.com but must NOT be sent on to that URL (the
        storage service rejects a request carrying both), so the redirect is
        followed by hand rather than left to the framework.
    #>
    param( [string] $Url, [string] $Accept, [string] $OutFile )

    $request = [System.Net.HttpWebRequest]::Create( $Url )
    $request.UserAgent         = $UserAgent
    $request.Accept            = $Accept
    $request.AllowAutoRedirect = $false
    $request.Timeout           = 30000
    $request.ReadWriteTimeout  = 300000
    if ( $token ) { $request.Headers.Add( 'Authorization', "Bearer $token" ) }

    $response = $request.GetResponse()
    try {
        $code = [int] $response.StatusCode
        if ( $code -ge 300 -and $code -lt 400 ) {
            $location = $response.Headers['Location']
            if ( -not $location ) { throw 'GitHub sent a redirect with no address.' }
            $target = New-Object System.Uri( ( New-Object System.Uri( $Url ) ), $location )

            $client = New-Object System.Net.WebClient
            $client.Headers.Add( 'User-Agent', $UserAgent )
            try { $client.DownloadFile( $target, $OutFile ) } finally { $client.Dispose() }
            return
        }

        $in  = $response.GetResponseStream()
        $out = [System.IO.File]::Create( $OutFile )
        try { $in.CopyTo( $out ) } finally { $out.Close(); $in.Close() }
    } finally {
        $response.Close()
    }
}


# ===========================================================================
# WHAT IS THE LATEST?
# ===========================================================================

$remoteVersion = $null
$remoteCommit  = $null
$downloadUrl   = $null
$downloadType  = $null

try {
    if ( $Channel -eq 'release' ) {
        $release = Invoke-CPSGitHubApi "repos/$repo/releases/latest"
        $remoteVersion = ( [string] $release.tag_name ) -replace '^[vV]', ''

        $asset = @( $release.assets ) | Where-Object { $_.name -like 'CPS-Unattended-*.zip' } | Select-Object -First 1
        if ( $asset ) {
            # The API address, not browser_download_url: only the API address
            # works with a token, which a private repository needs.
            $downloadUrl  = $asset.url
            $downloadType = 'application/octet-stream'
        } else {
            # A release published by hand without the packaged zip. The
            # source archive has the same files, one folder deeper.
            $downloadUrl  = $release.zipball_url
            $downloadType = 'application/vnd.github+json'
        }
    } else {
        $commit = Invoke-CPSGitHubApi "repos/$repo/commits/$branch"
        $remoteCommit = [string] $commit.sha
        $downloadUrl  = "https://api.github.com/repos/$repo/zipball/$remoteCommit"
        $downloadType = 'application/vnd.github+json'
    }
} catch {
    Exit-Update 1 ( Get-CPSHttpError $_ )
}


# ===========================================================================
# IS IT NEWER?
# ===========================================================================

function ConvertTo-CPSVersion {
    param( [string] $Text )
    $clean = ( $Text -split '[-+ ]' )[0]
    $parsed = $null
    if ( [version]::TryParse( $clean, [ref] $parsed ) ) { return $parsed }
    return $null
}

$needed = $Force
if ( $Channel -eq 'release' ) {
    $remote = ConvertTo-CPSVersion $remoteVersion
    $local  = ConvertTo-CPSVersion $localVersion
    Write-Step ( 'Latest release:  {0}' -f $remoteVersion ) 'DarkGray'
    if ( $remote -and $local ) {
        if ( $remote -gt $local ) { $needed = $true }
    } elseif ( $remoteVersion -ne $localVersion ) {
        $needed = $true
    }
} else {
    $short = $remoteCommit.Substring( 0, [Math]::Min( 7, $remoteCommit.Length ) )
    Write-Step ( 'Latest on {0}:  {1}' -f $branch, $short ) 'DarkGray'
    if ( $remoteCommit -ne $localCommit ) { $needed = $true }
}

if ( -not $needed ) {
    Exit-Update 0 'The scripts on this stick are already up to date.' 'Green'
}

if ( $CheckOnly ) {
    Exit-Update 0 'A newer version is available.' 'Cyan'
}


# ===========================================================================
# CAN WE WRITE TO THE STICK?
# ===========================================================================
# Checked before downloading anything. Out-File's failure is non-terminating,
# hence the .NET call - see HANDOVER.md, "Write-protected USB not caught".

try {
    $probe = Join-Path $kitRoot ( '.write-test-{0}' -f [guid]::NewGuid().ToString( 'N' ) )
    [System.IO.File]::WriteAllText( $probe, 'x' )
    [System.IO.File]::Delete( $probe )
} catch {
    Exit-Update 1 "Cannot write to $kitRoot - is the stick write-protected or full? Nothing was changed."
}


# ===========================================================================
# DOWNLOAD AND UNPACK
# ===========================================================================

$work = Join-Path ( [System.IO.Path]::GetTempPath() ) ( 'CPS-Update-' + [guid]::NewGuid().ToString( 'N' ) )
[void] [System.IO.Directory]::CreateDirectory( $work )
$zip     = Join-Path $work 'kit.zip'
$unpack  = Join-Path $work 'unpacked'

function Remove-CPSWork {
    try { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction 'SilentlyContinue' } catch { }
}

Write-Step 'Downloading...'
try {
    Save-CPSGitHubFile -Url $downloadUrl -Accept $downloadType -OutFile $zip
} catch {
    Remove-CPSWork
    Exit-Update 1 ( Get-CPSHttpError $_ )
}

try {
    Add-Type -AssemblyName 'System.IO.Compression.FileSystem'
    [System.IO.Compression.ZipFile]::ExtractToDirectory( $zip, $unpack )
} catch {
    Remove-CPSWork
    Exit-Update 1 "The download could not be unpacked: $( $_.Exception.Message ). Nothing was changed."
}

# Find the kit inside it. A release zip has it at the top; a source archive
# has it under <repo>-<commit>\usb\. Either way it is the folder holding
# CPS MENU.cmd next to System\Deploy-CPS.ps1.
$newKit = Get-ChildItem -LiteralPath $unpack -Filter 'CPS MENU.cmd' -File -Recurse -ErrorAction 'SilentlyContinue' |
          ForEach-Object { $_.DirectoryName } |
          Where-Object { Test-Path -LiteralPath ( Join-Path $_ 'System\Deploy-CPS.ps1' ) } |
          Select-Object -First 1

if ( -not $newKit ) {
    Remove-CPSWork
    Exit-Update 1 'The download does not contain the CPS kit. Nothing was changed.'
}


# ===========================================================================
# CHECK IT BEFORE TRUSTING IT
# ===========================================================================

$required = @(
    'CPS MENU.cmd', 'Deploy-CPS.ps1',
    'System\Deploy-CPS.ps1', 'System\CPS-Config.ps1', 'System\CPS-AppCatalog.ps1',
    'System\CPS-Download.ps1', 'System\CPS-Tasks.ps1', 'System\CPS-Drivers.ps1', 'System\Update-CPSKit.ps1',
    'System\CPS-LocalSettings.ps1', 'System\VERSION'
)
$missing = @( $required | Where-Object { -not ( Test-Path -LiteralPath ( Join-Path $newKit $_ ) ) } )
if ( $missing.Count -gt 0 ) {
    Remove-CPSWork
    Exit-Update 1 "The download is incomplete (missing $( $missing -join ', ' )). Nothing was changed."
}

# Every script has to parse. A syntax error in a script that runs at first
# logon is found by a technician at a venue - better to find it here.
$broken = @()
foreach ( $script in Get-ChildItem -LiteralPath $newKit -Filter '*.ps1' -File -Recurse ) {
    $tokens = $null; $errors = $null
    [void] [System.Management.Automation.Language.Parser]::ParseFile( $script.FullName, [ref] $tokens, [ref] $errors )
    if ( $errors -and $errors.Count -gt 0 ) { $broken += $script.Name }
}
if ( $broken.Count -gt 0 ) {
    Remove-CPSWork
    Exit-Update 1 "The new version has errors in $( $broken -join ', ' ) and was NOT installed. Tell Harry."
}

$newVersion = ( [System.IO.File]::ReadAllText( ( Join-Path $newKit 'System\VERSION' ) ) ).Trim()


# ===========================================================================
# KEEP THIS STICK'S SETTINGS
# ===========================================================================
# Before this repository existed, settings - including the admin password -
# were edited straight into System\CPS-Config.ps1. That file is about to be
# replaced, so anything changed in it is first copied into CPS-Local.ps1.
#
# This only happens when CPS-Config.ps1 has been edited on this stick, which
# is detected by comparing it with the copy this updater last installed. On a
# stick that has never been updated there is no record, so it always runs.

$manifestFile = Join-Path $here 'kit-manifest.json'
$manifest = @{}
if ( Test-Path -LiteralPath $manifestFile ) {
    try {
        $json = [System.IO.File]::ReadAllText( $manifestFile ) | ConvertFrom-Json
        foreach ( $p in $json.files.PSObject.Properties ) { $manifest[$p.Name] = [string] $p.Value }
    } catch { $manifest = @{} }
}

function Get-CPSHash {
    param( [string] $Path )
    return ( Get-FileHash -LiteralPath $Path -Algorithm 'SHA256' ).Hash
}

$configPath = Join-Path $here 'CPS-Config.ps1'
$configEdited = $true
if ( $manifest.ContainsKey( 'System\CPS-Config.ps1' ) -and ( Test-Path -LiteralPath $configPath ) ) {
    $configEdited = ( ( Get-CPSHash $configPath ) -ne $manifest['System\CPS-Config.ps1'] )
}

$carried = @()
if ( $configEdited -and ( Test-Path -LiteralPath $configPath ) ) {
    try {
        $oldDefaults = & $configPath -DefaultsOnly
        $newDefaults = & ( Join-Path $newKit 'System\CPS-Config.ps1' ) -DefaultsOnly
        $existing    = Read-CPSLocalSettings $here

        foreach ( $key in @( $newDefaults.Keys ) ) {
            if ( $existing.ContainsKey( $key ) ) { continue }        # already set on this stick
            if ( -not $oldDefaults.ContainsKey( $key ) ) { continue } # a new setting
            $old = $oldDefaults[$key]; $new = $newDefaults[$key]
            # Only single values (text, numbers, true/false) are carried over.
            # Lists such as ResetTasks change between versions on purpose.
            if ( $old -is [System.Collections.IList] -or $old -is [System.Collections.IDictionary] ) { continue }
            if ( $null -eq ( ConvertTo-CPSLiteral $old ) ) { continue }
            if ( ( ConvertTo-CPSLiteral $old ) -ceq ( ConvertTo-CPSLiteral $new ) ) { continue }

            if ( Set-CPSLocalSetting -SystemDir $here -Key $key -Value $old ) {
                $carried += $key
            }
        }
    } catch {
        Write-Step "Could not read the old settings: $( $_.Exception.Message )" 'Yellow'
    }
}
if ( $carried.Count -gt 0 ) {
    # Never print the values: one of them is the admin password.
    Write-Step ( 'Kept this stick''s settings: {0}' -f ( $carried -join ', ' ) ) 'Cyan'
}


# ===========================================================================
# INSTALL
# ===========================================================================

$backup = Join-Path $kitRoot '.previous-version'
if ( Test-Path -LiteralPath $backup ) {
    Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction 'SilentlyContinue'
}
[void] [System.IO.Directory]::CreateDirectory( $backup )

# Never written by an update, even if a future release happened to contain
# them. Paths are relative to the kit folder.
$protected = @( 'System\CPS-Local.ps1', 'autounattend.xml', 'Software\refresh-manifest.json' )

function Copy-CPSFile {
    <#
        Copies one file onto the stick, backing up what it replaces.
        Hidden files have to be made normal first: File.Copy refuses to
        overwrite a hidden file. CPS MENU.cmd re-hides things on every run.
    #>
    param( [string] $Source, [string] $Destination, [string] $Relative )

    [void] [System.IO.Directory]::CreateDirectory( ( Split-Path -Parent $Destination ) )
    if ( Test-Path -LiteralPath $Destination ) {
        $saved = Join-Path $backup $Relative
        [void] [System.IO.Directory]::CreateDirectory( ( Split-Path -Parent $saved ) )
        [System.IO.File]::SetAttributes( $Destination, [System.IO.FileAttributes]::Normal )
        [System.IO.File]::Copy( $Destination, $saved, $true )
    }
    [System.IO.File]::Copy( $Source, $Destination, $true )
}

function Repair-CPSLineEndings {
    <#
        cmd.exe needs CRLF line endings: with bare LF, labels and goto break
        in ways that look like random misbehaviour. Git should already have
        produced CRLF (see .gitattributes), but a menu that misbehaves at a
        venue is too expensive to rely on that.
    #>
    param( [string] $Path )
    $text = [System.IO.File]::ReadAllText( $Path )
    $fixed = ( $text -replace "`r`n", "`n" ) -replace "`n", "`r`n"
    if ( $fixed -cne $text ) {
        [System.IO.File]::WriteAllText( $Path, $fixed, ( New-Object System.Text.ASCIIEncoding ) )
    }
}

$newManifest = [ordered] @{}
$failed  = @()
$changed = 0
$menuPending = $false

$files = Get-ChildItem -LiteralPath $newKit -File -Recurse -Force
foreach ( $file in $files ) {
    $relative = $file.FullName.Substring( $newKit.Length ).TrimStart( '\' )
    if ( $protected -contains $relative ) { continue }
    if ( $relative -like '*.gitkeep' )    { continue }

    if ( $file.Extension -eq '.cmd' ) { Repair-CPSLineEndings $file.FullName }

    $newHash = Get-CPSHash $file.FullName
    $newManifest[$relative] = $newHash
    $destination = Join-Path $kitRoot $relative

    if ( ( Test-Path -LiteralPath $destination ) -and ( ( Get-CPSHash $destination ) -eq $newHash ) ) { continue }

    try {
        if ( $relative -eq 'CPS MENU.cmd' ) {
            # See SAFETY at the top: the running menu swaps this in itself.
            $pending = Join-Path $kitRoot 'CPS MENU.cmd.new'
            [System.IO.File]::Copy( $file.FullName, $pending, $true )
            $menuPending = $true
        } else {
            Copy-CPSFile -Source $file.FullName -Destination $destination -Relative $relative
        }
        $changed++
    } catch {
        $failed += "$relative ($( $_.Exception.Message ))"
    }
}

# The launchers at the drive root, if this stick uses that layout (it has
# Start CPS.cmd there). "Make a CPS stick.cmd" is added to sticks that do not
# have it yet.
$hasRootLayout = Test-Path -LiteralPath ( Join-Path $usbRoot 'Start CPS.cmd' )
foreach ( $launcher in @( 'Start CPS.cmd', 'Make a CPS stick.cmd' ) ) {
    $newStart = Join-Path ( Split-Path -Parent $newKit ) $launcher
    $oldStart = Join-Path $usbRoot $launcher
    if ( -not $hasRootLayout -or -not ( Test-Path -LiteralPath $newStart ) ) { continue }
    try {
        Repair-CPSLineEndings $newStart
        if ( -not ( Test-Path -LiteralPath $oldStart ) -or ( ( Get-CPSHash $newStart ) -ne ( Get-CPSHash $oldStart ) ) ) {
            Copy-CPSFile -Source $newStart -Destination $oldStart -Relative "..\$launcher"
            $changed++
        }
    } catch {
        $failed += "$launcher ($( $_.Exception.Message ))"
    }
}

# Files a previous version installed that this one no longer has. Only ever
# files this updater put there itself, so nothing anyone added is deleted.
foreach ( $old in @( $manifest.Keys ) ) {
    if ( $newManifest.Contains( $old ) ) { continue }
    if ( $protected -contains $old )     { continue }
    $path = Join-Path $kitRoot $old
    if ( Test-Path -LiteralPath $path ) {
        try {
            $saved = Join-Path $backup $old
            [void] [System.IO.Directory]::CreateDirectory( ( Split-Path -Parent $saved ) )
            [System.IO.File]::SetAttributes( $path, [System.IO.FileAttributes]::Normal )
            [System.IO.File]::Copy( $path, $saved, $true )
            [System.IO.File]::Delete( $path )
            Write-Step "Removed (no longer part of the kit): $old" 'DarkGray'
        } catch { }
    }
}

Remove-CPSWork

if ( $failed.Count -gt 0 ) {
    Write-Step 'SOME FILES COULD NOT BE UPDATED:' 'Red'
    foreach ( $f in $failed ) { Write-Step "  $f" 'Red' }
    Write-Step "The replaced files are in $backup" 'Yellow'
    Write-Step 'Run the update again. If it keeps failing, tell Harry.' 'Yellow'
    # VERSION was among the files copied (or not), so do not record success.
    exit 1
}


# ===========================================================================
# RECORD WHAT IS NOW INSTALLED
# ===========================================================================

$recordCommit = $remoteCommit
if ( -not $recordCommit ) {
    $packaged = Join-Path $newKit 'System\COMMIT'
    if ( Test-Path -LiteralPath $packaged ) { $recordCommit = ( [System.IO.File]::ReadAllText( $packaged ) ).Trim() }
}
try {
    if ( $recordCommit ) { [System.IO.File]::WriteAllText( $commitFile, $recordCommit ) }
    $record = [ordered] @{
        version   = $newVersion
        commit    = $recordCommit
        channel   = $Channel
        installed = ( Get-Date ).ToString( 'o' )
        files     = $newManifest
    }
    [System.IO.File]::WriteAllText( $manifestFile, ( $record | ConvertTo-Json -Depth 4 ) )
} catch {
    Write-Step "Updated, but could not record it: $( $_.Exception.Message )" 'Yellow'
}

Write-Host ''
Write-Step ( 'Updated the CPS scripts: {0}  ->  {1}  ({2} files changed)' -f $localVersion, $newVersion, $changed ) 'Green'
if ( $menuPending ) {
    Write-Step 'The menu itself has changed and will restart in a moment.' 'Cyan'
}
Write-Host ''
exit 0
