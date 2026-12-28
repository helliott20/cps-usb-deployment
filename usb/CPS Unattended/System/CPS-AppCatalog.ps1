<#
    CPS-AppCatalog.ps1
    ------------------
    Single source of truth for the CPS deployment.

    Every application CPS deploys is described once, here. Both
    Refresh-Installers.ps1 (which downloads them) and Deploy-CPS.ps1
    (which installs them) read this file, so you only ever edit in one place.

    TO ADD A NEW APP: copy an existing block, change the fields, done.

    FIELD REFERENCE
    ---------------
    Key         Short internal name. No spaces. Must be unique.
    Name        Friendly name shown in the checkbox list.
    Category    Groups the app in the GUI. Use: Core, AV, Audio, Office, Runtime
    Default     $true  = ticked by default on a full CPS build
    SubHire     $true  = ticked by default on a sub-hire laptop
    File        Filename the refresh script SAVES the download as.
    FilePattern Wildcard used to FIND the installer. Searched recursively
                through the whole Software\ tree, so it does not matter which
                subfolder you drop a manual download into, or whether the
                version number is in the filename.
    Source      How Refresh-Installers.ps1 obtains it. See source types below.
    Install     How Deploy-CPS.ps1 installs it. See install types below.
    Detect      Scriptblock returning $true if the app is already installed.
    PostInstall Optional scriptblock run once Detect confirms the install.
    EarlyInstall $true = also installed during Windows Setup, before any
                account exists, by System\Install-CPSEarlyApps.ps1. For apps
                named in CPS-DefaultApps.xml: Windows applies those defaults
                only to accounts whose first sign-in comes AFTER the install.
    Notes       Free text shown in the GUI tooltip and the deployment report.
    PostInstall Optional scriptblock run once the app is detected. If it
                throws, the app's line turns into a warning with the message.
    DriverProvider
                Optional wildcard matched against the provider of driver
                packages in Windows' driver store. Handback removes the ones
                that match after uninstalling the app.

    SOURCE TYPES
    ------------
    Direct       Static "evergreen" URL that always serves the current version.
                 Fields: Url, AlwaysCheck ($true: ask the server for the
                 file's size on every refresh and online build, not only when
                 the copy is old, and download only when it differs)
    GitHubLatest Newest release asset from a GitHub repo.
                 Fields: Repo (owner/name), AssetMatch (wildcard pattern),
                 AlwaysCheck ($true: compare with GitHub's SHA-256 on every
                 refresh and online build, not only when the copy is old -
                 for a release rebuilt in place under the same tag)
    AdobeReader  Adobe's version API, then builds the ardownload3 URL.
    VideoLAN     Newest VLC from download.videolan.org's "last" folder, with
                 its SHA-256. Fields: Platform (win64), Extension (msi),
                 AlwaysCheck
    DbAudio      d&b audiotechnik swupdate server, with version probing.
                 Fields: Product, Major, Minor, Patch (known-good starting point)
    Manual       Cannot be automated (login wall). You download it once by hand
                 and drop it in Software\Manual\.
                 Fields: PageUrl, Instructions
    Office       Microsoft 365 via the Office Deployment Tool. Special-cased.

    INSTALL TYPES
    -------------
    msi          msiexec /i <file> <Args>
    exe          <file> <Args>. Optional TimeoutMinutes (default 30): how
                 long before a silent install is taken to be stuck on a dialog.
    zipmsi       Extract the ZIP, find the MSI named MsiName, install it.
                 Fields: MsiName, Args
    exeTry       Try each switch set in ArgsList in order until Detect passes.
                 Used for vendors who don't document a silent switch.
    office       Office Deployment Tool. Special-cased.
    portable     No installer at all: a single program that just runs. Copied
                 into Folder (under Program Files), given a Start menu entry
                 called Shortcut, and taken off again by handback.
                 Fields: ExeName, Folder, Shortcut. The file on the stick can
                 be the program itself or a .zip holding it.
#>

# ---------------------------------------------------------------------------
# Where things live. Everything is relative to the folder this script sits in,
# so the whole tree can live on any USB drive letter without editing.
#
# NOTE THE TWO Split-Paths. The scripts live in <root>\System\, but Software\
# sits alongside System\, not inside it - so the root is one level ABOVE this
# script. Getting this wrong points every installer lookup at a folder that
# does not exist, and the build quietly installs nothing.
#
#   <root>\System\CPS-AppCatalog.ps1   <- this file
#   <root>\Software\Installers\...     <- what we are looking for
# ---------------------------------------------------------------------------
$script:CPSRoot       = Split-Path -Parent ( Split-Path -Parent $PSCommandPath )
$script:SoftwareDir   = Join-Path $CPSRoot   'Software'
$script:InstallersDir = Join-Path $SoftwareDir 'Installers'
$script:ManualDir     = Join-Path $SoftwareDir 'Manual'
$script:OfficeDir     = Join-Path $SoftwareDir 'Office'
$script:ObsDir        = Join-Path $SoftwareDir 'OBS'


function Find-CPSInstaller {
    <#
        .SYNOPSIS
        Locates an installer anywhere under Software\ using its FilePattern.

        .DESCRIPTION
        Deliberately forgiving. It searches the entire Software\ tree, so it does
        not matter whether an installer sits in Software\Installers\,
        Software\Manual\, or a folder you made yourself called
        "Software\Dante Controller\". Version numbers in filenames are fine too.

        If more than one file matches, the newest is used - so dropping in a
        newer installer alongside an old one does the right thing.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [hashtable] $App
    )

    $pattern = $App.FilePattern
    if ( [string]::IsNullOrWhiteSpace( $pattern ) ) { $pattern = $App.File }
    if ( [string]::IsNullOrWhiteSpace( $pattern ) ) { return $null }
    if ( -not ( Test-Path -LiteralPath $script:SoftwareDir ) ) { return $null }

    # Never a half-finished download (Save-CPSDownload writes <file>.partial
    # and renames it when done), which a pattern ending in .* would match.
    $match = Get-ChildItem -LiteralPath $script:SoftwareDir -Filter $pattern -File -Recurse -ErrorAction SilentlyContinue |
             Where-Object { $_.Name -notlike '*.partial' } |
             Sort-Object -Property 'LastWriteTime' -Descending |
             Select-Object -First 1

    if ( $match ) { return $match.FullName }
    return $null
}

# Where recordings and CPS working files go on a deployed machine.
$script:CPSDataRoot   = 'C:\CPS'
$script:RecordingsDir = 'C:\CPS\Recordings'


function Test-CPSAppInstalled {
    <#
        .SYNOPSIS
        Reliably works out whether an application is already installed.

        .DESCRIPTION
        Checking for a file path alone is fragile: vendors move between
        Program Files and Program Files (x86) between versions, and rename
        their executables. When detection is wrong the consequences are worse
        than they look - the installer gets run a second time, and a second run
        against an existing install opens the "Modify / Repair / Uninstall"
        maintenance dialog, which sits there waiting for a human.

        So this checks three things, any one of which is enough:

          1. The Windows uninstall registry, matched on display name. This is
             the most reliable signal and works regardless of install location.
          2. A list of candidate file paths.
          3. A list of Windows services the product installs.
    #>
    [CmdletBinding()]
    param(
        [string[]] $DisplayNameLike = @(),
        [string[]] $Paths = @(),
        [string[]] $Services = @()
    )

    # --- 1. Uninstall registry, 64-bit and 32-bit views ---
    if ( $DisplayNameLike.Count -gt 0 ) {
        $roots = @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
        )
        foreach ( $root in $roots ) {
            $entries = Get-ItemProperty -Path $root -ErrorAction SilentlyContinue
            foreach ( $entry in $entries ) {
                $name = $entry.DisplayName
                if ( [string]::IsNullOrWhiteSpace( $name ) ) { continue }
                foreach ( $pattern in $DisplayNameLike ) {
                    if ( $name -like $pattern ) { return $true }
                }
            }
        }
    }

    # --- 2. File paths ---
    foreach ( $p in $Paths ) {
        if ( -not [string]::IsNullOrWhiteSpace( $p ) -and ( Test-Path -LiteralPath $p ) ) {
            return $true
        }
    }

    # --- 3. Services ---
    foreach ( $svc in $Services ) {
        if ( Get-Service -Name $svc -ErrorAction SilentlyContinue ) { return $true }
    }

    return $false
}


function Get-CPSAppCatalog {
    <#
        .SYNOPSIS
        Returns the full ordered list of deployable applications.
    #>
    [CmdletBinding()]
    param()

    # -----------------------------------------------------------------------
    # RUNTIME  - installed first, other things depend on it
    # -----------------------------------------------------------------------
    $apps = @()

    $apps += @{
        Key      = 'VCRedist'
        Name     = 'Visual C++ Runtime (x64)'
        Category = 'Runtime'
        Default  = $true
        SubHire  = $true
        File        = 'VC_redist.x64.exe'
        FilePattern = 'VC_redist*.x64.exe'
        Source   = @{ Type = 'Direct'; Url = 'https://aka.ms/vs/17/release/vc_redist.x64.exe' }
        Install  = @{ Type = 'exe'; Args = '/install /quiet /norestart' }
        Detect   = {
            $p = 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64'
            (Test-Path $p) -and ((Get-ItemProperty $p -ErrorAction SilentlyContinue).Installed -eq 1)
        }
        Notes    = 'Required by OBS Studio. Installs first. Safe to re-run.'
    }

    # -----------------------------------------------------------------------
    # CORE  - general-purpose software on every machine
    # -----------------------------------------------------------------------
    $apps += @{
        Key      = 'Chrome'
        Name     = 'Google Chrome'
        Category = 'Core'
        Default  = $true
        SubHire  = $true
        File        = 'GoogleChromeEnterprise64.msi'
        FilePattern = '*hrome*nterprise*.msi'
        Source   = @{ Type = 'Direct'; Url = 'https://dl.google.com/dl/chrome/install/googlechromestandaloneenterprise64.msi' }
        Install  = @{ Type = 'msi'; Args = '/qn /norestart' }
        Detect   = {
            Test-CPSAppInstalled -DisplayNameLike @( 'Google Chrome' ) `
                -Paths @( "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
                          "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe" )
        }
        Notes    = 'Chrome Enterprise MSI. Deliberately NOT fetched via winget - the winget manifest hash goes stale every time Google ships a build and the install then fails.'
    }

    $apps += @{
        Key      = 'Zoom'
        Name     = 'Zoom Workplace'
        Category = 'Core'
        Default  = $true
        SubHire  = $true
        File        = 'ZoomInstallerFull.msi'
        FilePattern = 'Zoom*.msi'
        Source   = @{ Type = 'Direct'; Url = 'https://zoom.us/client/latest/ZoomInstallerFull.msi?archType=x64' }
        Install  = @{ Type = 'msi'; Args = '/qn /norestart DisableZoomOnboarding=true DisableDiscoverWhatsNew=true' }
        Detect   = {
            Test-CPSAppInstalled -DisplayNameLike @( 'Zoom Workplace*', 'Zoom(64-bit)*', 'Zoom' ) `
                -Paths @( "$env:ProgramFiles\Zoom\bin\Zoom.exe",
                          "${env:ProgramFiles(x86)}\Zoom\bin\Zoom.exe" )
        }
        Notes    = 'Machine-wide IT admin MSI. Note: Zoom no longer supports disabling auto-update from the command line - that is now controlled by the Enterprise Auto Update Policy in the Zoom web portal.'
    }

    $apps += @{
        Key      = 'Dropbox'
        Name     = 'Dropbox'
        Category = 'Core'
        Default  = $true
        SubHire  = $true
        File        = 'DropboxEnterprise.msi'
        FilePattern = 'Dropbox*.msi'
        Source   = @{ Type = 'Direct'; Url = 'https://client.dropbox.com/desktop/desktop-dropbox/requestdownload?install_type=enterprise_install&platform=win&arch=x86_64' }
        Install  = @{ Type = 'msi'; Args = '/qn /norestart' }
        Detect   = {
            Test-CPSAppInstalled -DisplayNameLike @( 'Dropbox' ) `
                -Paths @( "$env:ProgramFiles\Dropbox\Client\Dropbox.exe",
                          "${env:ProgramFiles(x86)}\Dropbox\Client\Dropbox.exe" )
        }
        Notes    = 'Enterprise MSI - installs the client machine-wide without signing anyone in. Users sign in themselves on first launch.'
    }

    $apps += @{
        Key      = 'AcrobatReader'
        Name     = 'Adobe Acrobat Reader (64-bit)'
        Category = 'Core'
        Default  = $true
        SubHire  = $true
        File        = 'AcroRdrDC_x64_MUI.exe'
        FilePattern = 'AcroRdr*.exe'
        Source   = @{ Type = 'AdobeReader' }
        Install  = @{ Type = 'exe'; Args = '/sAll /rs /rps /msi /norestart /quiet EULA_ACCEPT=YES DISABLEDESKTOPSHORTCUT=1' }
        Detect   = {
            Test-CPSAppInstalled -DisplayNameLike @( 'Adobe Acrobat*' ) `
                -Paths @( "$env:ProgramFiles\Adobe\Acrobat DC\Acrobat\Acrobat.exe",
                          "${env:ProgramFiles(x86)}\Adobe\Acrobat DC\Acrobat\Acrobat.exe",
                          "$env:ProgramFiles\Adobe\Acrobat\Acrobat\Acrobat.exe" )
        }
        Notes    = 'Adobe publish no evergreen URL, so the refresh script resolves the current version from their API and builds the download link.'
    }

    $apps += @{
        Key      = 'Spotify'
        Name     = 'Spotify'
        Category = 'Core'
        Default  = $true
        SubHire  = $true

        # READ THIS BEFORE CHANGING ANY OF IT. Spotify does not deploy like
        # anything else in this catalogue and the obvious approach fails.
        #
        # 1. WHY /extract AND NOT /silent
        #    Spotify's installer is marked "elevationProhibited" - it REFUSES
        #    to run from an elevated session. Every install here runs as
        #    administrator, so /silent fails outright. /extract is the only
        #    switch that works elevated.
        #
        # 2. WHY THAT IS ACTUALLY WHAT WE WANT ANYWAY
        #    A normal /silent install goes to %APPDATA%\Spotify for the ONE
        #    account that ran it. On these laptops that would be CPS, and the
        #    Client account would have nothing. Extracting to Program Files
        #    puts it somewhere both accounts can run it from.
        #
        # 3. WHAT WE GIVE UP
        #    No uninstall registry entry (hence the file-path detection below),
        #    no Start menu entry (hence PostInstall), and no auto-update,
        #    because a standard user cannot write to Program Files. On a fleet
        #    that is offline at venues, a version that stays put until the next
        #    deliberate rebuild is the better behaviour.
        #
        # 4. THE FILENAME CHANGED IN 2026
        #    SpotifyFullSetup.exe still resolves but has been frozen since
        #    22 February 2026. Spotify split the full installer per
        #    architecture; SpotifyFullSetupX64.exe is the live one. Do not go
        #    back to the old name - it silently caches a stale build.
        #    SpotifySetup.exe is the ~1 MB web stub and is no use offline.
        File        = 'SpotifyFullSetupX64.exe'
        FilePattern = 'Spotify*Setup*.exe'
        Source   = @{ Type = 'Direct'; Url = 'https://download.scdn.co/SpotifyFullSetupX64.exe' }
        Install  = @{ Type = 'exe'; Args = '/extract "C:\Program Files\Spotify"' }

        # File path only. /extract writes NO uninstall registry entry in either
        # hive, so DisplayNameLike would never match and the app would be
        # reinstalled on every run.
        Detect   = {
            Test-CPSAppInstalled -Paths @( "$env:ProgramFiles\Spotify\Spotify.exe" )
        }

        # /extract unpacks the files and does nothing else, so the Start menu
        # entry has to be made by hand or nobody will find it.
        PostInstall = {
            New-CPSAllUsersShortcut -Target "$env:ProgramFiles\Spotify\Spotify.exe" -Name 'Spotify'
        }

        Notes    = 'Extracted to Program Files so both the CPS and Client accounts can run it - Spotify has no official machine-wide installer, and its normal install is per-user only. Auto-update will not work from Program Files, which is deliberate: the version is fixed until the next rebuild. NOTE ON LICENSING: a standard Spotify subscription is for personal, non-commercial use and does not cover playing music publicly at client events - Soundtrack (formerly Spotify for Business) is the product for that.'
    }

    $apps += @{
        Key      = 'Audacity'
        Name     = 'Audacity'
        Category = 'Core'
        Default  = $true
        SubHire  = $true
        # Audacity 4.0.0 changed BOTH the filename and the installer format.
        #
        #   3.x  audacity-win-3.7.5-64bit.exe    Inno Setup installer
        #   4.x  audacity-win-4.0.0-x86_64.msi   Windows Installer package
        #
        # The old AssetMatch of '*-64bit.exe' matched nothing from 4.0.0
        # onwards, so the refresh reported "could not work out a download link"
        # and quietly kept whatever was already on the stick.
        #
        # x86_64 specifically, NOT just *win*.msi - the same release also
        # publishes audacity-win-4.0.0-arm64.msi, which would install on none
        # of these laptops.
        #
        # If Audacity ever goes back to an .exe, this needs FilePattern,
        # AssetMatch and Install.Type changed together.
        File        = 'audacity-win-x64.msi'
        FilePattern = 'audacity*.msi'
        Source   = @{ Type = 'GitHubLatest'; Repo = 'audacity/audacity'; AssetMatch = '*win*x86_64.msi' }
        Install  = @{ Type = 'msi'; Args = '/qn /norestart' }
        Detect   = {
            Test-CPSAppInstalled -DisplayNameLike @( 'Audacity*' ) `
                -Paths @( "$env:ProgramFiles\Audacity\Audacity.exe",
                          "${env:ProgramFiles(x86)}\Audacity\Audacity.exe" )
        }
        Notes    = 'Pulled from the official GitHub releases. An MSI from 4.0.0 onwards; 3.x was an Inno Setup .exe.'
    }

    $apps += @{
        Key      = 'PdfToPowerPoint'
        Name     = 'PDF to PowerPoint'
        Category = 'Core'
        Default  = $true
        SubHire  = $true
        # Harry's own tool (github.com/helliott20/pdf2pptx): one self-contained
        # program (a PyInstaller build with PyMuPDF and python-pptx inside, so
        # it does not need PowerPoint or anything else installed). It has no
        # installer, so it is copied into Program Files instead.
        #
        # Every push to that repo's main branch rebuilds the release tagged
        # "latest" in place, so its version never changes name. AlwaysCheck
        # makes option 3, and a build that has internet, compare the stick's
        # copy with GitHub's SHA-256 every time instead of trusting its age,
        # and fetch it only when it differs. Offline, the stick's copy is used.
        #
        # A hand-copied 'PDF to PowerPoint.exe' anywhere under Software\ also
        # works (the newest file matching FilePattern is used).
        File        = 'PDF-to-PowerPoint-Windows.zip'
        FilePattern = 'PDF*to*PowerPoint*.*'
        Source   = @{ Type = 'GitHubLatest'; Repo = 'helliott20/pdf2pptx'; AssetMatch = '*Windows*.zip'; AlwaysCheck = $true }
        Install  = @{
            Type     = 'portable'
            ExeName  = 'PDF to PowerPoint.exe'
            Folder   = "$env:ProgramFiles\PDF to PowerPoint"
            Shortcut = 'PDF to PowerPoint'
        }
        Detect   = {
            Test-CPSAppInstalled -Paths @( "$env:ProgramFiles\PDF to PowerPoint\PDF to PowerPoint.exe" )
        }
        Notes    = 'Converts PDF slides into a PowerPoint file. A single program with no installer, so it is copied to C:\Program Files\PDF to PowerPoint with a Start menu entry for every account. Downloaded from its GitHub releases, checked for a new build every time there is internet. Takes a few seconds to open, because it unpacks itself each time it starts.'
    }

    $apps += @{
        Key      = 'VLC'
        Name     = 'VLC media player'
        Category = 'Core'
        Default  = $true
        SubHire  = $true
        # The default player for video and audio files (CPS-DefaultApps.xml).
        #
        # THE MSI, NOT THE .EXE. Both are official, but they register
        # different ProgIds for the same file type: the .exe uses "VLC.mp4",
        # the MSI "VLC.mp4.Document". CPS-DefaultApps.xml names the MSI's, so
        # changing to the .exe means changing every VLC line in that file too,
        # or Windows silently ignores them. The MSI installs its file
        # associations by default (feature FILEASSOCIATION).
        #
        # EarlyInstall: Windows applies CPS-DefaultApps.xml to an account at
        # its first sign-in, and only for apps already installed then. So on
        # a fresh build VLC is installed during Windows Setup, before the CPS
        # and Client accounts exist, by System\Install-CPSEarlyApps.ps1 (called
        # from the answer file). This entry then finds it installed and skips.
        #
        # VideoLAN have no evergreen link; their "last" folder always holds
        # just the newest build, with a .sha256 next to it, so AlwaysCheck
        # costs two tiny requests and only downloads when there is a new one.
        File        = 'vlc-win64.msi'
        FilePattern = 'vlc*win64*.msi'
        Source   = @{ Type = 'VideoLAN'; Platform = 'win64'; Extension = 'msi'; AlwaysCheck = $true }
        Install  = @{ Type = 'msi'; Args = '/qn /norestart' }
        EarlyInstall = $true
        Detect   = {
            Test-CPSAppInstalled -DisplayNameLike @( 'VLC media player*' ) `
                -Paths @( "$env:ProgramFiles\VideoLAN\VLC\vlc.exe" )
        }
        PostInstall = { Set-CPSVlcFirstRun }
        Notes    = 'Plays almost any video or audio file, and is set as the default for them. Installed during Windows Setup on a fresh build so the defaults reach both accounts. Its first-run privacy question and update pop-ups are turned off (a standard user cannot install updates anyway). Downloaded from VideoLAN, checked for a new build every time there is internet.'
    }

    # -----------------------------------------------------------------------
    # AV  - show-critical production software
    # -----------------------------------------------------------------------
    $apps += @{
        Key      = 'OBS'
        Name     = 'OBS Studio'
        Category = 'AV'
        Default  = $true
        SubHire  = $true
        File        = 'OBS-Studio-Windows-x64-Installer.exe'
        FilePattern = 'OBS-Studio*Installer.exe'
        Source   = @{ Type = 'GitHubLatest'; Repo = 'obsproject/obs-studio'; AssetMatch = '*Windows-x64-Installer.exe' }
        Install  = @{ Type = 'exe'; Args = '/S' }
        Detect   = {
            Test-CPSAppInstalled -DisplayNameLike @( 'OBS Studio*' ) `
                -Paths @( "$env:ProgramFiles\obs-studio\bin\64bit\obs64.exe" )
        }
        Notes    = 'NSIS installer. The CPS profile and scene collection are applied separately by the OBS Settings task.'
    }

    $apps += @{
        Key      = 'Slido'
        Name     = 'Slido for PowerPoint'
        Category = 'AV'
        Default  = $true
        SubHire  = $true
        File        = 'SlidoAdmin_x64.msi'
        FilePattern = 'Slido*.msi'
        Source   = @{ Type = 'Direct'; Url = 'https://www.slido.com/api/download?application=powerpoint-win-admin64' }
        Install  = @{ Type = 'msi'; Args = '/qn /norestart DISABLE_UPDATE_CHECKS=1' }
        Detect   = {
            Test-CPSAppInstalled -DisplayNameLike @( 'Slido*' ) `
                -Paths @( "${env:ProgramFiles(x86)}\Slido\Slido for Windows\Slido.exe",
                          "$env:ProgramFiles\Slido\Slido for Windows\Slido.exe" )
        }
        Notes    = 'Per-machine admin MSI (there is no standalone Slido desktop app - this is the PowerPoint add-in). Needs PowerPoint 2016+ and .NET 4.8. If your endpoint protection is aggressive, exclude CefSharp.BrowserSubprocess.exe.'
    }

    $apps += @{
        Key      = 'DanteController'
        Name     = 'Dante Controller'
        Category = 'AV'
        Default  = $true
        SubHire  = $true
        File        = 'DanteController.exe'
        FilePattern = 'DanteController*.exe'
        Source   = @{
            Type         = 'Manual'
            PageUrl      = 'https://my.audinate.com/support/downloads/dante-controller'
            Instructions = 'Sign in to your free Audinate account and download the Windows package. Drop the .exe anywhere under Software\ - the filename can keep its version number.'
        }
        Install  = @{
            Type     = 'exeTry'
            ArgsList = @('/S', '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART', '/s /v"/qn"', '/quiet')
        }
        Detect   = {
            Test-CPSAppInstalled `
                -DisplayNameLike @( 'Dante Controller*' ) `
                -Paths @(
                    "$env:ProgramFiles\Audinate\Dante Controller\DanteController.exe"
                    "${env:ProgramFiles(x86)}\Audinate\Dante Controller\DanteController.exe"
                    "$env:ProgramFiles\Audinate\Dante Controller\Dante Controller.exe"
                    "${env:ProgramFiles(x86)}\Audinate\Dante Controller\Dante Controller.exe"
                    "$env:ProgramFiles\Audinate\Dante Controller"
                    "${env:ProgramFiles(x86)}\Audinate\Dante Controller"
                )
        }
        Notes    = 'LOGIN WALL - must be downloaded by hand. Audinate do not document a silent switch, so the installer is tried with several common ones until the app appears. Installs the shared Dante Discovery and Dante Control and Monitoring services; do not remove those, other Dante apps depend on them.'
    }

    $apps += @{
        Key      = 'SennheiserWSM'
        Name     = 'Sennheiser Wireless Systems Manager'
        Category = 'AV'
        Default  = $true
        SubHire  = $true
        File        = 'SennheiserWSM.exe'
        FilePattern = '*WSM*.exe'
        Source   = @{
            Type         = 'Manual'
            PageUrl      = 'https://www.sennheiser.com/en-gb/catalog/products/software/wireless-systems-manager/wsm-111113'
            Instructions = 'Download the Windows installer from the Downloads section of that page and drop it anywhere under Software\. No account needed, but the link is a per-version GUID so it cannot be scripted. IMPORTANT: some browsers save it as .exe.bin - rename it back to .exe or it will not run.'
        }
        Install  = @{
            Type     = 'exeTry'
            ArgsList = @('/S', '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART', '/s /v"/qn"', '/quiet /norestart')
        }
        Detect   = {
            Test-CPSAppInstalled `
                -DisplayNameLike @( '*Wireless Systems Manager*', 'WSM *', 'Sennheiser WSM*' ) `
                -Paths @(
                    "$env:ProgramFiles\Sennheiser\Wireless Systems Manager"
                    "${env:ProgramFiles(x86)}\Sennheiser\Wireless Systems Manager"
                    "$env:ProgramFiles\Sennheiser\WSM"
                    "${env:ProgramFiles(x86)}\Sennheiser\WSM"
                )
        }
        Notes    = 'MANUAL DOWNLOAD - the download link is a per-version GUID, so it cannot be automated. Sennheiser do not document a silent switch; several are tried in turn.'
    }

    # -----------------------------------------------------------------------
    # AUDIO  - d&b system design and control
    # -----------------------------------------------------------------------
    $apps += @{
        Key      = 'ArrayCalc'
        Name     = 'd&b ArrayCalc'
        Category = 'Audio'
        Default  = $true
        SubHire  = $true
        File        = 'ArrayCalc.zip'
        FilePattern = 'ArrayCalc*.zip'
        Source   = @{ Type = 'DbAudio'; Product = 'ArrayCalc'; Major = 12; Minor = 4; Patch = 1 }
        # The archive contains no MSI - d&b ship SetupArrayCalc_V12_x64.exe,
        # which is their own bootstrapper, not Inno or NSIS. It rejects /S,
        # /VERYSILENT and /s /v"/qn" and prints its usage instead. Its own help
        # lists the switches it does take:
        #
        #     /q, /quiet          run in quiet mode      <- this is the one
        #     /v, /verbose        run in verbose mode
        #     /x, /extract        extract payload
        #     /msi <args>         extra arguments passed through to msiexec
        #     /l, /log-dir <dir>  where to write its logs
        #
        # MsiName is kept in case a future release goes back to shipping a
        # plain MSI - the installer tries an MSI first and only falls back to
        # the executable when there is not one.
        Install  = @{
            Type        = 'zipmsi'
            MsiName     = 'ArrayCalc.msi'
            Args        = '/qn /norestart'
            # {LogDir}: the bootstrapper writes its own log files into this
            # app's folder under C:\CPS\Logs\Deploy_<date>\.
            ExeArgsList = @( '/q /l "{LogDir}"', '/q', '/q /msi "/norestart"', '/quiet' )
        }
        Detect   = {
            Test-CPSAppInstalled -DisplayNameLike @( 'ArrayCalc*' ) `
                -Paths @( "$env:ProgramFiles\d&b audiotechnik\ArrayCalc",
                          "${env:ProgramFiles(x86)}\d&b audiotechnik\ArrayCalc" )
        }
        Notes    = 'Downloaded straight from the d&b update server - no login needed. Needs a Vulkan-capable GPU (V12.0.3 and later). Windows N editions need the Media Feature Pack installed first.'
    }

    $apps += @{
        Key      = 'R1'
        Name     = 'd&b R1 Remote Control'
        Category = 'Audio'
        Default  = $true
        SubHire  = $true
        File        = 'R1.zip'
        FilePattern = 'R1*.zip'
        Source   = @{ Type = 'DbAudio'; Product = 'R1'; Major = 3; Minor = 46; Patch = 0 }
        Install  = @{ Type = 'zipmsi'; MsiName = 'R1_V3.msi'; Args = '/qn /norestart' }
        Detect   = {
            Test-CPSAppInstalled -DisplayNameLike @( 'R1 V*', 'd&b*R1*' ) `
                -Paths @( "$env:ProgramFiles\d&b audiotechnik\R1",
                          "${env:ProgramFiles(x86)}\d&b audiotechnik\R1" )
        }
        Notes    = 'Downloaded straight from the d&b update server - no login needed. mDNSResponder.exe must be allowed through the firewall or device discovery fails; the deploy script adds that rule. CAN-only amps (D6/D12/E-PAC) still need the R60 USB-to-CAN interface driver, installed separately.'
    }

    $apps += @{
        Key      = 'FocusriteControl'
        Name     = 'Focusrite Control 2 + driver'
        Category = 'Audio'
        Default  = $true
        SubHire  = $true
        # ONE installer covers every Focusrite interface CPS is likely to plug
        # in: Focusrite Control 2 itself plus the Focusrite USB (and PCIe) ASIO
        # driver it carries inside. Focusrite Control 2 runs Scarlett 4th Gen,
        # Vocaster, and (since 2025) Scarlett 3rd Gen, Clarett USB, Clarett+
        # and the Scarlett 2nd Gen 6i6/18i8/18i20. The driver underneath is the
        # same for all of them, so even an interface the app does not manage
        # gets its ASIO driver from this.
        #
        # The original "Focusrite Control" (v1) is NOT installed: Focusrite say
        # it must be uninstalled before Focusrite Control 2 will talk to a
        # device, and v2 has replaced it for all of the above.
        #
        # The URL is Focusrite's own "latest" link (the one their download
        # page uses), so it always serves the current release under the same
        # name. AlwaysCheck: option 3 and an online build ask the server for
        # its size every time (one small request) and download only when it
        # differs from the stick's copy. Offline, the stick's copy is used.
        #
        # Inno Setup. /VERYSILENT also runs the bundled driver installer with
        # no window. An independent test install of 1.1232 (Nov 2026) went
        # through unattended in under 20 seconds and put the drivers on, so
        # there is no "Would you like to install this device software?"
        # prompt to answer. If a future release ever brings one back, the
        # timeout below stops it rather than hang the build, and the check in
        # PostInstall reports the missing driver. /LOG puts Inno's own log
        # beside this app's output log.
        File        = 'Focusrite-Control-2.exe'
        FilePattern = 'Focusrite*Control*2*.exe'
        Source   = @{ Type = 'Direct'; Url = 'https://releases.focusrite.com/com.focusrite.focusrite-control/latest/Focusrite-Control-2.exe'; AlwaysCheck = $true }
        Install  = @{
            Type = 'exe'
            Args = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /LOG="{LogDir}\Setup.log"'
            # Normally done in under a minute. Anything still running after
            # 15 is waiting on a dialog nobody will answer.
            TimeoutMinutes = 15
        }
        Detect   = {
            Test-CPSAppInstalled -DisplayNameLike @( 'Focusrite Control 2*' ) `
                -Paths @( "$env:ProgramFiles\Focusrite\Focusrite Control 2\Focusrite Control 2.exe" )
        }
        # The app can be there without its driver (the driver installer runs
        # as a separate step inside Inno's). Without the driver the interface
        # still works as a basic class-compliant device, but with no ASIO and
        # no mixer, so a missing driver is a warning, not a quiet OK.
        PostInstall = {
            $found = Get-CPSDriverPackages -Provider 'Focusrite*'
            if ( $found.Count -eq 0 ) {
                throw 'the Focusrite audio driver did not install: Focusrite Control 2 is there, but there is no Focusrite driver in Windows'' driver store. Run the installer from the stick by hand to see what it asks.'
            }
            Write-CPSLog ( '  Focusrite drivers in the driver store: ' + ( ( $found | ForEach-Object { '{0} {1}' -f $_.OriginalFileName, $_.Version } ) -join ', ' ) ) -Level 'INFO'
        }
        # Handback takes these driver packages out of Windows' driver store
        # after uninstalling the app, so nothing of ours is left behind.
        DriverProvider = 'Focusrite*'
        Notes    = 'Focusrite Control 2 and the Focusrite USB ASIO driver, for Scarlett (2nd Gen 6i6/18i8/18i20, 3rd and 4th Gen), Clarett USB, Clarett+ and Vocaster interfaces. Downloaded from Focusrite''s own "latest" link, checked for a new release every time there is internet. Installs silently with its driver; the build warns if the driver did not go on. Handback removes the app and its drivers.'
    }

    # -----------------------------------------------------------------------
    # OFFICE
    # -----------------------------------------------------------------------
    $apps += @{
        Key      = 'Office'
        Name     = 'Microsoft 365 Apps'
        Category = 'Office'
        Default  = $true
        SubHire  = $false     # off by default on someone else's laptop
        File        = 'setup.exe'
        FilePattern = 'setup.exe'
        Source   = @{ Type = 'Office' }
        Install  = @{ Type = 'office' }
        Detect   = {
            Test-CPSAppInstalled -DisplayNameLike @( 'Microsoft 365*', 'Microsoft Office*' ) `
                -Paths @( "$env:ProgramFiles\Microsoft Office\root\Office16\WINWORD.EXE",
                          "${env:ProgramFiles(x86)}\Microsoft Office\root\Office16\WINWORD.EXE" )
        }
        Notes    = 'Office Deployment Tool with a cached ~4GB payload on the USB. Configured for a personal Microsoft account (Microsoft 365 Personal/Family). Off by default for sub-hires - do not install Office on a machine you are giving back.'
    }

    return $apps
}


function Get-CPSTweakCatalog {
    <#
        .SYNOPSIS
        Returns the list of system configuration tasks, shown as the right-hand
        column of checkboxes in the deployment GUI.

        Each entry has an Action scriptblock. Deploy-CPS.ps1 runs it and records
        success or failure. Keeping them as data means the GUI builds itself.
    #>
    [CmdletBinding()]
    param()

    $tweaks = @()

    # FIRST. A fresh Windows install on the ProBooks has no Wi-Fi driver, so
    # with no internet this installs the drivers an earlier build's HPIA run
    # saved on the stick, so the Wi-Fi step after it can connect.
    $tweaks += @{
        Key     = 'HPSavedDrivers'
        Name    = 'Drivers saved on this stick (incl. Wi-Fi)'
        Default = $true
        SubHire = $false   # not our laptop - the hire company manage its drivers
        Notes   = 'HP and Lenovo laptops with no internet only; skipped otherwise. Installs the drivers saved on the stick on an earlier build of the same model, Wi-Fi included, so this laptop can get online. The first build of each model has none saved yet: use a network cable or phone tethering for that one.'
        Action  = {
            if ( -not ( Get-Command 'Install-CPSLaptopSavedDrivers' -ErrorAction SilentlyContinue ) ) {
                throw 'CPS-Drivers.ps1 is out of date on this stick - run menu option 8 to update it'
            }
            Install-CPSLaptopSavedDrivers
        }
    }

    # Before the drivers step, which needs the internet.
    $tweaks += @{
        Key     = 'Wifi'
        Name    = 'Wi-Fi networks from this stick'
        Default = $true
        SubHire = $true
        Notes   = 'Saves the Wi-Fi networks set on this USB stick (CPS MENU option 6) for every user, set to connect automatically, then connects to the first one in range so the steps after it have internet. Skipped if the stick has no networks or the machine has no Wi-Fi. Option 2 (clean a laptop) takes them off again.'
        Action  = { Install-CPSWifiNetworks }
    }

    # Early, so a restart prompt from a driver never lands half way through
    # the other settings, and so the log shows the hardware state up front.
    # Does nothing on a laptop that is not an HP or a Lenovo. The key is from
    # when it was HP only.
    $tweaks += @{
        Key     = 'HPDrivers'
        Name    = 'HP and Lenovo drivers'
        Default = $true
        SubHire = $false   # not our laptop - the hire company manage its drivers
        Notes   = 'HP and Lenovo laptops only; skipped on anything else. Runs the maker''s own driver tool silently (HP Image Assistant, or Lenovo.Client.Update) to install the drivers they recommend for this exact model (drivers only - no BIOS, firmware or extra software). Fixes the HP sound problem where audio only works after opening the Sound dialog. Needs internet; driver packs are kept on the USB so the next build of the same model is faster. Home models the maker''s tool does not cover get their drivers from Windows Update instead.'
        Action  = {
            if ( -not ( Get-Command 'Install-CPSLaptopDrivers' -ErrorAction SilentlyContinue ) ) {
                throw 'CPS-Drivers.ps1 is missing or out of date on this stick - run menu option 8 to update the stick'
            }
            $null = Install-CPSLaptopDrivers
        }
    }

    $tweaks += @{
        Key     = 'Power'
        Name    = 'Power settings (never sleep or blank)'
        Default = $true
        SubHire = $true
        Notes   = 'Display never turns off, machine never sleeps or hibernates, closing the lid does nothing, hard disks never spin down, USB selective suspend off, fast startup off. Applied on both battery and mains.'
        Action  = { Set-CPSPowerSettings }
    }

    $tweaks += @{
        Key     = 'NoScreensaver'
        Name    = 'Disable screen saver and lock screen timeout'
        Default = $true
        SubHire = $true
        Notes   = 'Stops the machine locking itself mid-show.'
        Action  = { Disable-CPSScreenSaver }
    }

    $tweaks += @{
        Key     = 'WindowsUpdate'
        Name    = 'Block Windows Update auto-restarts'
        Default = $true
        SubHire = $true
        Notes   = 'Updates still download, but Windows will never decide to restart on its own. Critical for anything left running during a show.'
        Action  = { Block-CPSUpdateReboots }
    }

    $tweaks += @{
        Key     = 'ObsSettings'
        Name    = 'Apply CPS OBS profile and scenes'
        Default = $true
        SubHire = $true
        Notes   = 'Installs the CPS OBS profile and scene collection for every user on the machine, with recordings pointed at C:\CPS\Recordings.'
        Action  = { Install-CPSObsSettings }
    }

    $tweaks += @{
        Key     = 'Wallpaper'
        Name    = 'CPS wallpaper and lock screen'
        Default = $true
        SubHire = $true
        Notes   = 'Sets the CPS branded background on the desktop and lock screen.'
        Action  = { Set-CPSWallpaper }
    }

    # MUST stay ABOVE the Accounts tweak. The associations only apply to an
    # account at its first logon, so they have to be in place before the CPS
    # and Client accounts are created, or those two accounts miss out.
    $tweaks += @{
        Key     = 'DefaultBrowser'
        Name    = 'Default apps (Chrome, Photos, VLC)'
        Default = $true
        SubHire = $true
        Notes   = 'Sets Chrome as the default browser and PDF viewer, Photos for pictures and VLC for video and audio (CPS-DefaultApps.xml), for accounts that have not logged on yet, including the CPS and Client accounts created below. Windows does not allow the default browser to be changed by script for an account that is already signed in - a kernel driver blocks it - so the account you run this from keeps its current default and has to be changed by hand if you care. On a fresh CPS build this is already handled during Windows Setup.'
        Action  = { Set-CPSDefaultBrowser }
    }

    $tweaks += @{
        Key     = 'Accounts'
        Name    = 'Create CPS and Client accounts'
        Default = $false   # a fresh build already has these from the unattend XML
        SubHire = $true    # but a sub-hire laptop does not
        Notes   = 'Creates the CPS administrator account and the restricted Client account. Skipped automatically if they already exist. Not needed on a fresh CPS build - the unattended install already made them.'
        Action  = { New-CPSAccounts }
    }

    $tweaks += @{
        Key     = 'Firewall'
        Name    = 'AV network firewall rules'
        Default = $true
        SubHire = $true
        Notes   = 'Allows mDNS/Bonjour discovery through the firewall so d&b R1 and Dante Controller can see devices on the show network.'
        Action  = { Set-CPSFirewallRules }
    }

    $tweaks += @{
        Key     = 'Debloat'
        Name    = 'Remove Windows bloatware'
        Default = $true
        SubHire = $false   # off by default - it is not your machine to strip
        Notes   = 'Removes Solitaire, all Xbox apps, Copilot, the Microsoft 365 Copilot tile, Clipchamp, Bing News and Weather, consumer Teams, LinkedIn, Feedback Hub and Tips - for every user and for future accounts - then stops Windows quietly reinstalling them. Deliberately KEEPS Get Help (the Windows troubleshooters live inside it on 24H2+) and Quick Assist (remote support), plus winget, the Store, Snipping Tool, Camera and Calculator.'
        Action  = { Remove-CPSBloat }
    }

    $tweaks += @{
        Key     = 'DisableAI'
        Name    = 'Disable Recall, Copilot and AI features'
        Default = $true
        SubHire = $true
        Notes   = 'Turns off Windows Recall, Copilot and Click-to-Do. Recall is the one that matters: it periodically screenshots everything on screen and keeps it locally, which is a real confidentiality problem on a laptop handling a client presentation.'
        Action  = { Disable-CPSAIFeatures }
    }

    # Before TaskbarPins: that restarts Explorer, which is when the account
    # running the build picks this up.
    $tweaks += @{
        Key     = 'TaskbarMainDisplay'
        Name    = 'Taskbar on the main display only'
        Default = $true
        SubHire = $true
        Notes   = 'Turns off "Show my taskbar on all displays" for the CPS and Client accounts and every account created later, so no taskbar appears across the bottom of the projector or LED wall. It is a normal setting, not a lock: it can be turned back on in Settings > Personalisation > Taskbar > Taskbar behaviours. Reset (menu option R) puts it back.'
        Action  = { Set-CPSTaskbarMainDisplayOnly }
    }

    $tweaks += @{
        Key     = 'TaskbarPins'
        Name    = 'Set up the taskbar (Explorer, Chrome, PowerPoint)'
        Default = $true
        SubHire = $true
        Notes   = 'Pins File Explorer, Google Chrome and PowerPoint, and clears the default Edge and Store pins. Seeds the layout rather than locking it, so you can still pin and unpin afterwards. Must run after Chrome and Office are installed, which is why it is last.'
        Action  = { Set-CPSTaskbarPins }
    }

    $tweaks += @{
        Key     = 'Folders'
        Name    = 'Create C:\CPS folder structure'
        Default = $true
        SubHire = $true
        Notes   = 'Creates C:\CPS\Recordings and C:\CPS\Logs, writable by all users.'
        Action  = { New-CPSFolders }
    }

    return $tweaks
}
