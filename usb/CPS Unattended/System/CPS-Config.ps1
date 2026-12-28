<#
    CPS-Config.ps1
    --------------
    The DEFAULT settings for every CPS stick. This file comes from GitHub
    and is REPLACED every time the stick updates itself, so do not edit it on
    a stick - your change would be lost at the next update.

    TO CHANGE A SETTING ON ONE STICK
    --------------------------------
    Use CPS MENU.cmd option 6. Your changes go into CPS-Local.ps1, next to
    this file. That file is never uploaded to GitHub and never touched by an
    update. Any key below can be copied into it to override the default.

    TO CHANGE A SETTING FOR EVERY STICK
    -----------------------------------
    Change it here, in the GitHub repository, and publish a new release.

    SECRETS (the admin password, the GitHub token) must ONLY ever go in
    CPS-Local.ps1. Leave them empty here.
#>

param(
    # Return the defaults only, ignoring CPS-Local.ps1. Used by the updater to
    # tell a setting someone changed apart from one that was always that way.
    [switch] $DefaultsOnly
)

$CPSConfig = @{

    # =======================================================================
    # ZERO TOUCH
    # =======================================================================
    # Controls whether the Windows build stops to ask you what to install.
    #
    #   $true   Truly zero touch. During a fresh Windows install the deploy
    #           script runs silently and installs everything marked Default
    #           in the catalogue. Nobody has to be at the laptop.
    #
    #   $false  During a fresh Windows install you get the checkbox picker,
    #           so you can untick things for that particular machine. If
    #           nobody touches it, it starts on its own after
    #           PickerTimeoutSeconds with everything default ticked - so it
    #           still finishes unattended if you walk away.
    #
    # NOTE: this only affects the WINDOWS BUILD. Running the script by hand
    # on a sub-hire laptop always shows the picker.
    ZeroTouch = $false

    # How long the picker waits before starting on its own, during a Windows
    # build. Set to 0 to wait forever (never auto-start).
    PickerTimeoutSeconds = 90


    # =======================================================================
    # ONLINE TOP-UP
    # =======================================================================
    # Whether a build may use the internet AT ALL.
    #
    #   $false  OFFLINE. Installs only from the USB. Never downloads anything.
    #           Fast, predictable, and works in a loading bay with no signal.
    #           Anything not on the stick is skipped and reported at the end.
    #           *** THIS IS THE DEFAULT AND IS ALMOST CERTAINLY WHAT YOU WANT. ***
    #
    #   $true   Allows a build to download an installer that is MISSING from
    #           the USB, or one older than OnlineTopUpMaxAgeDays. Useful if you
    #           have not run a refresh in a long time and are building at a
    #           desk with good internet. Makes builds slower and less
    #           predictable.
    #
    # Downloading belongs in Stage 1 (menu option 3, in the office). A build
    # should install what is already on the stick and nothing else.
    OnlineTopUp = $false

    # Only relevant when OnlineTopUp is $true. How old a cached installer has
    # to be before a build bothers looking for a newer one.
    OnlineTopUpMaxAgeDays = 30

    # How long a cached installer is considered current by the REFRESH (menu
    # option 3), in days.
    #
    # This used to be hardcoded to 24 hours, which meant that refreshing a USB
    # that was last filled a fortnight ago re-downloaded all 6 GB even though
    # every file was perfectly good. Installers for this software change every
    # few months, not every day.
    #
    # Anything YOUNGER than this is kept with no network check at all. Anything
    # OLDER gets one small request asking the server how big the file is; if it
    # matches what is already on the USB, nothing is downloaded.
    #
    # Set it to 0 to size-check everything on every refresh - slower to start,
    # but it never keeps a stale file. Use -Force to re-download regardless.
    RefreshMaxAgeDays = 30

    # Seconds to wait when testing for internet before giving up.
    OnlineTestTimeoutSeconds = 5


    # =======================================================================
    # d&b VERSION CHECKING
    # =======================================================================
    # ArrayCalc and R1 download automatically from d&b's update server, but
    # d&b publish no "latest" link - every URL contains an exact version
    # number. So to find the newest release the script has to guess version
    # numbers and see which ones exist.
    #
    #   $true   Check for a newer version than the one pinned in
    #           CPS-AppCatalog.ps1. Adds roughly 30-45 seconds per app.
    #
    #   $false  Do not check. Just download the exact version pinned in
    #           CPS-AppCatalog.ps1. Fast and completely predictable.
    #           You then bump the version by hand in the catalogue when d&b
    #           release something - which for ArrayCalc and R1 is roughly
    #           twice a year, so this is not much of a chore.
    #
    # Set this to $false if the refresh feels slow or the d&b server is
    # being unreliable.
    DbAudioVersionProbe = $true

    # Hard ceiling on that search, per app. Whatever has been found by the
    # time this runs out gets used, so it can never hang.
    DbAudioProbeSeconds = 45


    # =======================================================================
    # WI-FI NETWORKS
    # =======================================================================
    # The Wi-Fi networks the "Wi-Fi networks from this stick" step saves on a
    # laptop. Laptops join them automatically, trying them in this order.
    #
    # The passwords are secrets, so the list is deliberately EMPTY here. Set
    # it per stick with CPS MENU.cmd option 6, which saves it in
    # CPS-Local.ps1. Written out by hand it looks like this:
    #
    #   WifiNetworks = @(
    #       @{ Name = 'CPS Wi-Fi Network'; Password = 'CHANGE_ME'; Security = 'WPA2'; Hidden = $false; Enabled = $true }
    #       @{ Name = 'My home network'; Password = 'CHANGE_ME'; Security = 'WPA2'; Hidden = $false; Enabled = $true }
    #   )
    #
    #   Name      the network name (SSID), exactly as it appears in Windows
    #   Security  'WPA2' (almost every network, including WPA2/WPA3 mixed),
    #             'WPA3' (WPA3-only networks) or 'Open' (no password)
    #   Hidden    $true if the network does not broadcast its name
    #   Enabled   $false keeps it in the list but leaves it off laptops
    #
    # A fresh CPS build also gets "CPS Wi-Fi Network" from the answer file
    # during Windows Setup. That still works as before; a network here with
    # the same name simply replaces it.
    WifiNetworks = @()


    # =======================================================================
    # DRIVERS: HP LAPTOPS (HP IMAGE ASSISTANT)
    # =======================================================================
    # The "HP and Lenovo drivers" step of a build. On an HP laptop it runs HP Image
    # Assistant silently and installs the drivers HP recommend for that exact
    # model. (Lenovo laptops: next section.)
    #
    # This is the one part of a build that uses the internet even though
    # OnlineTopUp is off: which drivers a laptop needs depends on the exact
    # hardware, and HP's tool has to look that up. With no internet the step
    # says so and is skipped; tick only "HP and Lenovo drivers" and run it again once the
    # laptop is on Wi-Fi.
    #
    # Driver packs it downloads are kept on the USB in Software\HP\SoftPaqs\,
    # one folder per model, so the next build of that model is quicker.
    HPDrivers = $true

    # What HPIA installs. 'Drivers' only is deliberate: BIOS and firmware
    # updates can restart the laptop mid-build, and 'Software' adds HP's own
    # apps. Comma-separate to add more, e.g. 'Drivers,Firmware'.
    HPDriversCategory = 'Drivers'

    # Give up on HPIA after this long. A first run on a model with nothing
    # cached usually takes 5-20 minutes.
    HPDriversTimeoutMinutes = 45

    # The HP laptop models CPS uses. Edit the list in CPS MENU option 6
    # ("Laptop models" tab), which also has a button to add the laptop you are
    # sitting at. A build adds a new model here by itself the first time it
    # runs HP Image Assistant on one.
    #
    # For each model, menu option 3 puts its Wi-Fi and Ethernet drivers in the
    # $WinPEDriver$ folder at the root of the stick. Windows Setup installs
    # them, so a fresh install has Wi-Fi from the start - it has no driver for
    # the ProBooks' Wi-Fi otherwise. A few tens of MB per model.
    #
    # Id is HP's 4-character platform ID: the build log prints it
    # ("platform 8DF7"), or on the laptop run (Get-CimInstance Win32_BaseBoard).Product
    HPModels = @(
        @{ Id = '8DF7'; Name = 'HP ProBook 4 G1ah 14 inch' }
    )


    # =======================================================================
    # DRIVERS: LENOVO LAPTOPS (LENOVO.CLIENT.UPDATE)
    # =======================================================================
    # The same step on a Lenovo, with Lenovo's own driver tool. Drivers only;
    # BIOS, firmware and Lenovo's apps are left alone. Packages it downloads
    # are kept in Software\Lenovo\Packages\, one folder per model.
    LenovoDrivers = $true

    # Give up on it after this long.
    LenovoDriversTimeoutMinutes = 45

    # The Lenovo models CPS uses, for their Wi-Fi drivers in Windows Setup.
    # Works exactly like HPModels above: edit it in CPS MENU option 6, and a
    # build adds a new model by itself.
    #
    # Id is Lenovo's "machine type": the first four characters of the model
    # number on the label underneath, e.g. 21HM for a 21HMCTO1WW.
    # The E590 was sold under two, so both are here.
    LenovoModels = @(
        @{ Id = '20NB'; Name = 'ThinkPad E590' }
        @{ Id = '20NC'; Name = 'ThinkPad E590' }
    )


    # =======================================================================
    # FAST DRIVERS (TEST)
    # =======================================================================
    # A quicker way to do the drivers, for HP and Lenovo, being tested. Off
    # unless switched on for a stick in CPS MENU option 6.
    #
    # On the second and later builds of a model, Windows Setup installs the
    # drivers saved on the stick (only those for that laptop), and Windows
    # Update is kept from installing its own until the build has finished. The
    # normal driver step still runs and puts right anything that is missing.
    # Log: C:\CPS\Logs\CPS-SetupDrivers.log. See CPS-FastDrivers.ps1.
    FastDrivers = $false


    # =======================================================================
    # PATHS ON THE DEPLOYED MACHINE
    # =======================================================================
    CPSDataRoot   = 'C:\CPS'
    RecordingsDir = 'C:\CPS\Recordings'
    LogDir        = 'C:\CPS\Logs'


    # =======================================================================
    # ACCOUNTS
    # =======================================================================
    # Used only by the "Create CPS and Client accounts" task, which is for
    # sub-hire laptops. A fresh CPS build already creates these from the
    # answer file, so the task is skipped there.
    #
    # These must match the accounts in your unattend answer file.
    #
    # The admin password is deliberately EMPTY here. It is a secret, so it
    # lives in CPS-Local.ps1 on each stick and is set with CPS MENU.cmd
    # option 6. If it is not set, the accounts task stops and says so rather
    # than creating an admin account with no password.
    AdminAccountName     = 'CPS'
    AdminAccountPassword = ''
    ClientAccountName    = 'Client'
    ClientAccountPassword = ''          # empty = no password


    # =======================================================================
    # BRANDING
    # =======================================================================
    WallpaperUrl = 'https://i.postimg.cc/ZKn5vZnH/CPS-Wallpaper-2023-copy.jpg'

    # If you would rather not depend on that image staying online, put a copy
    # of the wallpaper at Software\Branding\Wallpaper.jpg on the USB and the
    # deploy script will prefer the local file.
    WallpaperLocalName = 'Wallpaper.jpg'


    # =======================================================================
    # MICROSOFT 365
    # =======================================================================
    # Product ID for the Office Deployment Tool.
    #
    #   O365HomePremRetail    Microsoft 365 Personal / Family  <-- CPS uses this
    #   O365BusinessRetail    Microsoft 365 Business Standard / Premium
    #   O365ProPlusRetail     Microsoft 365 E3 / E5
    #
    # If Office installs fine but will not activate, this is almost always
    # the setting that is wrong.
    OfficeProductId = 'O365HomePremRetail'
    OfficeChannel   = 'Current'
    OfficeLanguage  = 'en-GB'
    OfficeEdition   = '64'

    # Apps to leave out of the Office install.
    OfficeExcludeApps = @( 'Groove', 'Lync', 'Access', 'Publisher', 'Bing', 'OneDrive' )


    # =======================================================================
    # OBS
    # =======================================================================
    ObsProfileName    = 'CPS'
    ObsSceneCollectionName = 'CPS'
    # Where OBS writes recordings. Same on every machine so footage is easy
    # to find after a show, regardless of which account was logged in.
    ObsRecordingPath  = 'C:\CPS\Recordings'


    # =======================================================================
    # POWER
    # =======================================================================
    # Try to switch to the High Performance power scheme as well as applying
    # the never-sleep timeouts. On some modern laptops only Balanced exists,
    # in which case this is skipped without complaint.
    UseHighPerformanceScheme = $true


    # =======================================================================
    # RESET FOR THE NEXT JOB  (menu option R)
    # =======================================================================
    # Which accounts have their files wiped. Leave empty to use the two
    # accounts above (AdminAccountName and ClientAccountName). Any other
    # account on the laptop is never touched.
    ResetAccounts = @()

    # Which settings tasks are put back afterwards, by Key from
    # Get-CPSTweakCatalog in CPS-AppCatalog.ps1.
    ResetTasks = @( 'Wifi', 'Folders', 'Power', 'NoScreensaver', 'WindowsUpdate', 'Wallpaper', 'TaskbarMainDisplay', 'ObsSettings', 'Firewall', 'DisableAI' )


    # =======================================================================
    # SELF-UPDATE FROM GITHUB
    # =======================================================================
    # When the stick is updated (menu option 3, or option 8 for the scripts
    # alone), it first fetches the latest version of these scripts from
    # GitHub, then downloads the software as before.
    #
    # Only the scripts and small files are replaced. The installers in
    # Software\, CPS-Local.ps1 and autounattend.xml are never touched.
    #
    # If there is no internet, or GitHub cannot be reached, it says so and
    # carries on with the scripts already on the stick. It never blocks the
    # software download.
    #
    # A fresh Windows build also does this first, when the laptop has
    # internet, and then carries on with the new scripts. $false stops that
    # too.
    AutoUpdate    = $true

    # owner/name of the GitHub repository the scripts come from.
    UpdateRepo    = 'helliott20/cps-usb-deployment'

    #   'release'  Use the latest published release.  <-- normal use
    #   'main'     Use whatever is on the branch below right now, released
    #              or not. For testing changes before they are released.
    UpdateChannel = 'release'
    UpdateBranch  = 'main'

    # Only needed if the repository is PRIVATE. A fine-grained GitHub token
    # with read-only access to Contents on that one repository.
    # SET IT IN CPS-Local.ps1 (menu option 6), NEVER HERE.
    GitHubToken   = ''
}

# ---------------------------------------------------------------------------
# Apply this stick's own settings from CPS-Local.ps1, if it has any.
# ---------------------------------------------------------------------------
# A broken CPS-Local.ps1 must never stop a build, so any error is reported and
# the defaults are used instead.
if ( -not $DefaultsOnly ) {
    $localPath = Join-Path ( Split-Path -Parent $PSCommandPath ) 'CPS-Local.ps1'
    if ( Test-Path -LiteralPath $localPath ) {
        try {
            $local = & $localPath
            if ( $local -is [hashtable] ) {
                foreach ( $key in @( $local.Keys ) ) { $CPSConfig[$key] = $local[$key] }
            } else {
                Write-Warning 'CPS-Local.ps1 did not return a settings table - using the defaults.'
            }
        } catch {
            Write-Warning "CPS-Local.ps1 has an error and was ignored: $( $_.Exception.Message )"
        }
    }
}

# Make it available to whatever dot-sources this file.
$CPSConfig
