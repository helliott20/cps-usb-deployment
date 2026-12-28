# Changelog

All notable changes to the CPS USB deployment kit.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the kit uses [semantic versioning](https://semver.org/).

Add each change under **Unreleased** as you make it. The Release workflow (Actions → Release → Run workflow) turns that section into the next version and picks the number: an `### Added` section means a minor release, the word BREAKING a major one, anything else a patch.

## [Unreleased]

## [1.6.0] - 2026-12-28

### Added
- **Lenovo laptops get their drivers from Lenovo's own tool**, the way HP laptops do from HP Image Assistant. The build's driver step (now "HP and Lenovo drivers") and menu option D work on both. It uses Lenovo.Client.Update, Lenovo's signed PowerShell module: drivers only, never BIOS, firmware or apps. Packages are kept on the stick for the next build of the same model, and are used when a build starts with no internet. Option 3 keeps the tool up to date and puts each listed Lenovo's Wi-Fi and Ethernet drivers in `$WinPEDriver$`. A Lenovo with no list gets its drivers from Windows Update, and so does the sound on one whose Windows 11 list has no sound driver, such as the ThinkPad E590, which is on the list of models from the start. BIOS and firmware that Windows Update offers as "drivers" are left alone. New settings `LenovoDrivers` (on), `LenovoModels`, `LenovoDriversTimeoutMinutes`.
- **Fast drivers, a test method, off by default** (`FastDrivers`, option 6, "Builds and updates"). From the second build of a model, Windows Setup installs the drivers saved on the stick that match that laptop, and Windows Update is kept from installing its own until the build has finished. The normal driver step still runs as the final check, skips the HP audio package when all of it is already on, and falls back to HP's full installer if anything is missing. The menu adds the call to the stick's `autounattend.xml` by itself; it does nothing while the setting is off.
- **VLC is installed and is the default for video and audio.** New catalogue app `VLC` (the official MSI). Option 3 keeps the newest build on the stick from VideoLAN's own server, checked against VideoLAN's SHA-256 (new source type `VideoLAN`). Like Chrome, VLC has to be on the laptop before the CPS and Client accounts first sign in, or Windows will not make it their default, so a fresh build installs it **during Windows Setup** with the new `System\Install-CPSEarlyApps.ps1`: with internet it downloads the newest VLC (checked against the SHA-256), otherwise it installs the stick's copy, and it can never hold Setup up. The menu adds the call to the stick's `autounattend.xml` by itself, next to the Wi-Fi one, so no answer file needs regenerating; option 4 checks it. The build then finds VLC installed and skips it; sub-hires install it with the other software. VLC's first-run privacy question and update pop-ups are turned off for every account. Any app can be installed this early with `EarlyInstall = $true` in `CPS-AppCatalog.ps1`.
- **Focusrite Control 2 and the Focusrite audio driver are on the build list** (Audio, on for builds and sub-hires). One installer covers Scarlett 2nd Gen 6i6/18i8/18i20, 3rd and 4th Gen, Clarett USB, Clarett+ and Vocaster interfaces, with the Focusrite USB ASIO driver inside. Option 3 downloads it from Focusrite's own "latest" link and, like a build with internet, asks the server for its size every time, downloading only when there is a new release; offline, the stick's copy is used. It installs silently with one line on screen and its own log (plus Inno Setup's log, `FocusriteControl\Setup.log`), stops after 15 minutes if anything ever waits on a dialog, and the line turns into a warning if the driver did not reach Windows' driver store. Handback with `-RemoveSoftware` uninstalls it and removes Focusrite's driver packages from the driver store.

### Changed
- Option 6's "HP laptops" tab is now "Laptop models" and holds HP and Lenovo models in one list, each added by typing its code or with **Add this laptop**.
- **A build with internet no longer re-downloads an unchanged installer from an evergreen link** once the stick's copy is over 30 days old. It now asks the server for the file's size first, as option 3 does, and keeps the stick's copy when it matches.
- A step's line now shows a warning when an app installed but its after-install step failed (a Start menu entry, a driver check), instead of a plain OK with the warning underneath.
- Handback skips an uninstall entry that an earlier uninstaller already removed, and runs Inno Setup uninstallers with `/SUPPRESSMSGBOXES /NORESTART`, so a message box cannot leave it waiting.

### Fixed
- **JPEGs had no app to open them** (laptop RJC: "no programme associated"). Root cause: `dism /import-defaultappassociations` REPLACES Windows' own default-apps list (`C:\Windows\System32\OEMDefaultAssociations.xml`, which is what gives a new account Photos for pictures) rather than adding to it, and `CPS-DefaultApps.xml` only named Chrome. It now also sets Photos for pictures (.jpg, .jpeg, .png, .gif, .bmp, .tif, .webp, .heic and the rest) and VLC for common video and audio types, and the build's "Default apps" step warns if the CPS account did not get them. Accounts made before the fix keep their defaults: rebuild, or choose Photos once. The settings task is now called "Default apps (Chrome, Photos, VLC)".
- **Handback left new accounts with no default apps at all.** It removed the associations file, which also took away Windows' own defaults. A sub-hire build now keeps a copy of Windows' list before replacing it, and handback puts that copy back (or removes ours, as before, if there is no copy).

## [1.5.0] - 2026-12-08

### Added
- **PDF to PowerPoint is on the build list.** Option 3 downloads it from the `latest` release of helliott20/pdf2pptx. That release is rebuilt in place on every push, so option 3, and a build that has internet, compare the stick's copy with GitHub's SHA-256 every time and fetch it only when there is a new build; offline, the stick's copy is used. It has no installer (it is one self-contained program), so the build copies it to `C:\Program Files\PDF to PowerPoint\` and adds a Start menu entry for every account, with one line on screen and its own log like the other apps. Handback with `-RemoveSoftware` removes it again. New install type `portable` in `CPS-AppCatalog.ps1` for any other program like it, and `AlwaysCheck` for any GitHub release rebuilt under the same tag.
- **Taskbar on the main display only.** "Show my taskbar on all displays" is now off by default, so no taskbar sits across the bottom of the projector or LED wall. New settings task `TaskbarMainDisplay` (on for builds and sub-hires) sets it for the account running the build, the CPS and Client accounts (loading their settings if they are not signed in), and the Default profile, so accounts created later start with it too. Reset (menu option R) puts it back for both accounts, and handback removes it so the owner gets Windows' default. It is a setting, not a lock: staff can turn it back on in Settings.

### Changed
- **GitHub downloads are compared by SHA-256.** Where GitHub publishes a release file's checksum (OBS, Audacity, PDF to PowerPoint), option 3 compares it with the stick's copy instead of comparing sizes, so a new build is never missed and an unchanged one is never downloaded again.
- Half-finished downloads (`*.partial`) are never picked up as an installer.
- **PDFs open in Chrome.** `CPS-DefaultApps.xml` now sets `.pdf` to Chrome (`ChromePDF`) as well as web links and `.htm`/`.html`, the same way and at the same time as the default browser. PDFs used to open in Edge, because nothing set them.

### Fixed
- **A build no longer leaves Edge as the default browser without saying so.** The "Make Chrome the default browser" step now checks what Windows actually uses for web links and PDFs on the account running the build. If it is not Chrome, the step shows a warning with the reason (Chrome not installed, installed only after the account's first sign-in, or changed afterwards) and copies what Windows Setup's system script reported into the build log. Before, the only sign was Chrome asking to be made the default.
- **Chrome kept asking to be made the default browser** even though Windows already had it as the default (links, http, https and .html all went to Chrome). That prompt is Chrome's own, separate from Windows' setting. The "Make Chrome the default browser" step now sets Google's machine policy `DefaultBrowserSettingEnabled = 0`, so Chrome never asks. Handback removes it again.
- **Setup's log said the default browser was NOT set when it was.** The answer file's System script, the build's default browser step and handback read Chrome's and DISM's exit codes after the process had gone, got nothing back, and logged "DISM returned  - default browser NOT changed". They now keep hold of the process so the real exit code is logged. The System script fix reaches a stick when its answer file is regenerated.

## [1.4.2] - 2026-12-08

### Changed
- Install HP's audio SoftPaq for the model in the HP drivers step (#19)
- Read the updater's exit code properly in the build's stick update (#18)

### Fixed
- **HP ProBook sound: install HP's own audio driver set.** Sound diagnostics from two builds show Windows Update puts an older, incomplete mix of the ProBook's sound drivers on (AMD audio co-processor 6.0.3.122 without its extension, Fortemedia effects 6124), and HP Image Assistant skips HP's audio SoftPaq because the Realtek part has the same version. The speakers' Realtek/Fortemedia setting then stays uninitialised until the Sound panel is opened. The HP drivers step now installs the audio SoftPaq HP list for the model (sp174865 for the ProBook 4 G1ah) with HP's installer, keeps it on the USB for offline builds, and takes a sound snapshot after it. Sound snapshots now include the Realtek and Fortemedia registry settings.
- **"Stick update failed" when the stick was already up to date.** The build's update check read the updater's exit code too late, got nothing back, and took that as a failure. It now reads it properly, so an up-to-date stick is logged as such and a real update carries on with the new scripts.

## [1.4.1] - 2026-12-08

### Fixed
- **Windows Setup could freeze on the stick's Wi-Fi step** after "Wi-Fi '...' added". The check for "are we online yet" used Windows' network list, which can block indefinitely that early in Setup. During Setup the step now only adds the networks and asks Windows to connect, never waits, and runs under a hard 90-second limit after which it is stopped and Setup carries on. The online check everywhere is now a plain 3-second connection test that cannot hang.

## [1.4.0] - 2026-12-08

### Added
- **A fresh build updates the stick first.** When a new Windows build starts and the laptop has internet (Windows Setup's Wi-Fi, a cable, or the stick's Wi-Fi networks, which it tries if needed), it runs the same update as menu option 8 before anything else, then carries on with the new scripts. The stick keeps the update, so later builds and copies of it get it too. It only replaces the kit's own files: never `Software\`, `CPS-Local.ps1` or `autounattend.xml`, and it fixes the answer file's Wi-Fi line for the next build. No internet, or GitHub not answering within 5 minutes: it builds with the scripts already on the stick. Turn it off with `AutoUpdate = $false`. Sub-hires (option 1) do not do this.

## [1.3.1] - 2026-12-08

### Fixed
- **Windows Setup still asked for the Wi-Fi password.** The answer file only got the call to `Add-CPSWifi.ps1` when someone pressed Save in option 6, so an answer file that reached the stick any other way (copied, re-downloaded, or saved before 1.2.2) never had it, and Setup only knew `CPS Wi-Fi Network`. Now the menu adds the call itself whenever the stick's `autounattend.xml` lacks it (new `System\Repair-CPSAnswerFile.ps1`), option 4 adds it instead of only warning, and the answer file's System script (`answer-file/scripts/1 - System script.ps1`) runs `Add-CPSWifi.ps1` too, so a newly generated answer file has it built in.

## [1.3.0] - 2026-12-08

### Changed
- **HP sound bug: evidence instead of a workaround.** The "wake sound" logon task is gone. To find the real cause of the ProBook sound that only starts after opening the Sound panel, the HP drivers step now takes read-only snapshots of the sound setup (endpoint registry, default device, devices and drivers, services, pending restart, events) before and after HP's drivers go on, and at the first five logons. `C:\CPS\Sound-Check.cmd`, run while the laptop is silent, takes a snapshot, asks you to open the Sound panel, takes another, shows what changed and zips it all to `C:\CPS\Logs\SoundDiag_<date>.zip`.

## [1.2.2] - 2026-12-06

### Fixed
- **Installs no longer overlap, and the progress bar names the right app.** Some installers (d&b ArrayCalc's bootstrapper) hand over to a second copy of themselves or to Windows Installer and exit straight away. The build used to move on at that point, so the bar said "Microsoft 365 Apps (12 of 12)" while ArrayCalc was still installing, and two MSI installs at once can fail with code 1618. Each install now waits for its whole family of installer processes and for Windows Installer to go idle. The bar counts finished apps, and shows what is running and for how long.
- **Installer output stays off the screen.** Text an installer prints (ArrayCalc's `[Info] [eventlog/msi]` lines) now goes to `C:\CPS\Logs\Deploy_<date>\<App>.log`, with the command and the exit code; MSI installs also get a full `<App>.msi.log`, and Microsoft 365's logs go in the same folder.
- **Readable build screen and log.** One line per app and per setting: number, name, OK / SKIP / WARN / FAIL, time taken, result, with any warning shown underneath it. The log opens with a summary (computer, mode, kit version, every result with its time, and what needs attention with where to look) and repeats it at the end.
- **Windows Setup now joins the stick's own Wi-Fi networks**, not only the one built into the answer file, so it no longer stops at "Let's connect you to a network" asking for a password. Saving the option 6 window (and making a stick with option 9) adds one call to `System\Add-CPSWifi.ps1` to the specialize pass of the stick's `autounattend.xml`; that script adds the networks from `CPS-Local.ps1` before the network screen. The passwords stay in `CPS-Local.ps1`, so changing a network later needs nothing else. Option 4 warns if the answer file does not have the call yet. Log: `C:\CPS\Logs\CPS-SetupWifi.log`.

## [1.2.1] - 2026-12-06

### Fixed
- **Wi-Fi drivers for setup: "the driver list did not unpack".** Option 3 now tries three ways to unpack HP's driver list for each model (expand.exe, extrac32.exe, then Windows' own cab view), and if all fail it says what each one reported.

## [1.2.0] - 2026-12-06

### Added
- **Builds get Wi-Fi with no internet on HP models built before.** A fresh Windows install on the ProBook 4 G1ah has no Wi-Fi driver. A new first system setting, "HP drivers saved on this stick (incl. Wi-Fi)", installs the drivers HP Image Assistant saved on the stick during an earlier build of the same model, before the Wi-Fi step, when there is no internet. Menu option D does the same. The first build of each model still needs a cable or phone tethering.
- **Wi-Fi during Windows Setup, from the stick.** Menu option 3 now downloads the Wi-Fi and network drivers for each HP model the stick knows about, straight from HP's list for that model, and unpacks them into `$WinPEDriver$` at the stick's root, where Windows Setup picks them up itself. New **HP laptops** tab in the settings window (option 6) lists those models: type a model code in with **Add...**, use **Add this laptop** on the laptop itself, or remove one. A build also adds a new HP model to the list by itself the first time it runs HP Image Assistant on it. The ProBook 4 G1ah 14 (8DF7) is there to start with.

## [1.1.0] - 2026-12-06

### Added
- **The answer file can be made, not just copied.** The kit can carry a password-free template of `autounattend.xml` (`System\autounattend.template.xml`, made with `tools\New-AnswerTemplate.ps1`). With no answer file to copy, `Make a CPS stick.cmd` fills it in with the new stick's admin password and Wi-Fi key from its settings, opening the settings window if either is missing. Without a template it looks for an answer file saved on the PC before asking, and saves a template to the Desktop from the one it uses.

## [1.0.0] - 2026-12-06

First version from this repository. The kit itself is the August 2026 version described in `docs/HANDOVER.md`.

### Added
- **Menu option D: check the drivers on an HP laptop.** For a laptop that is already set up. Asks HP Image Assistant what is missing or out of date, lists it with any device that has no working driver, and asks before installing. Logs to `C:\CPS\Logs\Drivers_<date>.log`.
- **Make a new stick from start to finish** (`Make a CPS stick.cmd` at the stick's root, or new menu option 9). Lists only USB disks (never the PC's own drives or the stick it runs from, nothing under 32 GB or over 256 GB), wipes nothing until you type ERASE and re-checks the disk first. Keeps the Windows installer if the stick already has one; otherwise writes Windows 11 from an ISO already on the PC, or downloads it from Microsoft (opening Microsoft's page if a scripted download is refused). Wiped sticks get a 2 GB FAT32 boot partition and an NTFS partition for everything else, so files over 4 GB are fine and the stick stays writable. Then copies the kit and updates it to the latest release, copies the settings, answer file and installers from the source stick (or asks), and runs option 3 and option 4.
- **HP drivers via HP Image Assistant.** New first system setting, "HP drivers (HP Image Assistant)", on by default for CPS builds and off for sub-hires. On an HP laptop it runs HPIA silently for the Drivers category only, keeps the downloaded driver packs on the stick per model (`Software\HP\SoftPaqs\<platform id>\`), restarts the Windows audio services afterwards, and logs every driver installed, any device still without a working driver, and the sound drivers with versions. Does nothing on other makes. Consumer HP models HPIA does not support fall back to drivers from Windows Update. Fixes the HP ProBook 4 G1ah sound that only worked after opening the Sound dialog (its AMD audio co-processor, Fortemedia and Realtek drivers come from HP's audio SoftPaq).
- Menu option 3 keeps HP Image Assistant itself current on the stick (`Software\HP\HPIA\`).
- New settings `HPDrivers`, `HPDriversCategory` and `HPDriversTimeoutMinutes`.
- **Several Wi-Fi networks per stick.** New setting `WifiNetworks` in the stick's `CPS-Local.ps1`, and a new first system setting, "Wi-Fi networks from this stick", on for builds, sub-hires and resets. It saves each enabled network on the laptop for all users (WPA2, WPA3 or open, hidden or not), set to connect automatically, then joins the first one in range so the HP drivers step has internet. Skipped on a machine with no Wi-Fi. The networks it adds are written to `C:\CPS\wifi-networks.txt`.
- **Settings window for menu option 6** (and a new stick's first run). Tabs for Wi-Fi networks (add, edit, remove, reorder, switch off), the admin password and GitHub token, and the common build options (zero touch, picker countdown, HP drivers, online top-up, release or test updates). Only settings that were changed are saved. Falls back to the text menu if the window cannot open (`Setup-CPSStick.ps1 -Console`).
- **Release button picks the version itself.** Actions → Release → Run workflow no longer asks for a version: it works out the next one from the changelog and commits, updates `System\VERSION` and the changelog, then tags and publishes.
- **Reset a CPS laptop for the next job** (menu option R). Clears the last job's files from the CPS and Client accounts, the recordings (after confirmation), the recycle bin, temp files and recent-file lists, then puts the CPS wallpaper, power, OBS, folder, firewall and AI settings back. Never signs out of Office, Dropbox or Chrome, and never touches Dropbox or OneDrive folders or anything behind a junction.
- **Self-update from GitHub.** Menu option 3 now fetches the latest released scripts before downloading software; new option 8 updates the scripts alone. Never touches the installers, the stick's settings or the answer file, refuses a release with a script that does not parse, and keeps the replaced files in a hidden `.previous-version` folder.
- **Per-stick settings** in `System\CPS-Local.ps1`, edited through menu option 6. Holds the admin password and (for a private repository) the GitHub token. Never committed, never replaced by an update, copied along with the stick.
- First-run prompt for the admin password on a stick with no settings yet.
- Kit version shown at the top of the menu.
- Release packaging, CI checks in Windows PowerShell 5.1, secret scanning, and a pre-commit hook.

### Changed
- The self-update also keeps `Make a CPS stick.cmd` at the stick's root up to date, adding it to sticks that have `Start CPS.cmd` there.
- Cleaning a laptop (option 2) removes every Wi-Fi network the kit added, not just `CPS Wi-Fi Network`.
- `CPS-Local.ps1` is edited with PowerShell's own parser, so a setting written over several lines by hand is replaced whole, and the file is only written if the result still loads. Curly quotes in a password are now escaped too.
- The admin password is no longer written into `CPS-Config.ps1` or `CPS-Tasks.ps1`. If a stick has none set, creating accounts on a hire laptop stops with a clear message instead of using a built-in default.
- Menu option 6 opens the stick's settings screen rather than `CPS-Config.ps1`, which is now replaced by every update.
- The answer-file hook scripts, handover notes and answer-file guide moved off the stick into the repository (`answer-file/`, `docs/`).

### Fixed
- Menu option 3 never reported failed downloads: it checked the result after recounting the software, which reset it.
