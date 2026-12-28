# CPS Deployment — Handover

**For picking this up in a new chat.** Everything built, everything outstanding, and the reasoning behind the decisions that aren't obvious from the code.

> **December 2026: moved into GitHub.** The kit now lives in this repository and sticks update themselves from its releases (menu options 3 and 8). Secrets moved out of the scripts into a per-stick `System\CPS-Local.ps1`. See the "GitHub and self-update" section at the end; the rest of this document is the history up to that point, with file paths updated.

Last worked on: 10 August 2026.

---

## What this is

An unattended Windows 11 deployment kit for CPS, a live-events AV company. It does two jobs:

1. **Builds a new CPS show laptop** from a USB stick — Windows installs itself via a schneegans.de answer file, then a script installs all the software and applies CPS settings.
2. **Sets up sub-hire laptops** that arrive from external hire companies, and strips CPS off them again before they go back.

Built around a **two-stage model**: Stage 1 (`Refresh-Installers.ps1`) downloads installers onto the USB in the office; Stage 2 (`Deploy-CPS.ps1`) installs from that cache, fully offline, on site.

---

## Current state

### Done and working

- All 13 apps in the catalogue, downloading and installing
- The `Software\` folder is fully populated (~6.3 GB including a 3.1 GB cached Office payload)
- The answer file **has been regenerated** with both hook scripts and verified — all hooks confirmed present, valid XML
- Dante Controller's silent install is confirmed working with `/S`
- Checkbox picker, debloat, AI disable, taskbar pins, handback, network test, USB verifier
- `CPS MENU.cmd` is the single entry point

### Found by the first real sub-hire build (18 August)

A log from an actual machine turned up six things static analysis could not:

| Symptom in the log | Cause | Fixed |
|---|---|---|
| `Could not create 'Client' - Parameter set cannot be resolved` | `New-LocalUser -NoPassword` and `-PasswordNeverExpires` are in different parameter sets, so the Client account was NEVER created. The admin account has a password so it took the other branch and worked, which is why this went unnoticed. | Yes |
| All four exe firewall rules skipped as "not installed yet" for software that had just installed | Paths hardcoded to `Program Files (x86)`. Dante 4.x is 64-bit, and d&b put `mDNSResponder.exe` under a version-numbered folder. This is the cause of the "R1 or Dante see no devices" symptom in the troubleshooting table. | Yes - the executables are now searched for |
| `Could not get the wallpaper - The operation has timed out` on a machine with working internet | No cached copy on the USB, so it fell back to downloading from an image-sharing host on a 30-second timeout | Yes - 60s, two attempts, downloads to a temp file so a failure cannot overwrite a good wallpaper. **The real fix is menu option 3, which caches it.** |
| `d&b ArrayCalc - no MSI inside the archive` | ArrayCalc ships an executable in the zip, not an MSI | Yes - falls back to an exe, handles disguised extensions, and logs the archive contents when it still cannot find anything |
| Refresh re-downloaded all 6 GB | The skip window was 24 hours. Anything older was re-fetched regardless of whether it had changed. | Yes - `RefreshMaxAgeDays` (default 30), plus a server size check so an unchanged file is never re-downloaded |
| `No Software\OBS folder found` | Not a bug - that folder and `Software\Branding\` are populated by menu option 3 | Run the refresh |

**Still outstanding from that log:** the debloat step reports `could not remove <app> for all users` before succeeding per-user. That means the *provisioned* copy survives, so newly created accounts still get Solitaire, Xbox, Copilot and friends. Worth investigating - it matters most for the Client account.

---

### Outstanding

| # | Task | Notes |
|---|---|---|
| 0 | **REGENERATE THE ANSWER FILE - this is now required, not optional** | Both Schneegans scripts changed on 10 Aug. The current `autounattend.xml` still has the OLD ones, so a fresh build would not install Chrome, would not set the default browser, and would still tell people to run `Run-SubHire.cmd`. Follow `Regenerate the answer file.md` - it covers partitioning and both scripts in one trip. |
| 1 | **Copy the folder to the USB** | The USB still has the older scripts. **Copy the files INTO the existing folder — do not replace it.** `Software\` in Downloads is empty apart from the manifest; the 6.3 GB of installers only exist on the USB, and replacing the folder would wipe them. |
| 2 | **Move `autounattend.xml` to the USB root** | It's been created in the CPS folder, but Windows Setup only reads it from the **root of the drive**, one level up. `Test-CPSUSB.ps1` checks the drive root, so option 4 fails until it's moved. |
| 3 | **Verify** | Run `CPS MENU.cmd` → option 4 from the USB. |
| 4 | **Test Sennheiser WSM's silent install** | Still unproven — see Known Unknowns. |
| 5 | **Re-test OBS, power settings and handback** | Five bug fixes on 10 Aug touched all three. None has been run on real hardware yet. |

### Folder layout changed on 10 August

The kit was restructured so a non-technical user sees one file. Visible: `CPS MENU.cmd`, `README.md`, `autounattend.xml`, `Software\`. Everything else moved into a **hidden `System\` folder**.

Two things about that are worth knowing before you touch it:

- **`Deploy-CPS.ps1` at the top level is a hidden forwarder**, not the real script. The answer file's first-logon hook searches three fixed paths and `<drive>\CPS Unattended\Deploy-CPS.ps1` is one of them. Rather than change that hook and risk a build that installs Windows and no software, a stub sits where the hook expects and calls `System\Deploy-CPS.ps1`. **Do not delete it.**
- **Copying the folder with hidden items turned off leaves `System\` behind**, producing a folder that looks complete and does nothing. `CPS MENU.cmd` and `Test-CPSUSB.ps1` both check for this and say so.

`CPS MENU.cmd` re-applies the hidden attribute on every run, so it survives a copy to a freshly formatted stick.

`Start CPS.cmd` is an optional launcher for the USB root. It is a `.cmd` rather than a `.lnk` because a shortcut stores an absolute path and USB drive letters change between machines.

### Default browser

Chrome is now made the default browser, and it is more awkward than it sounds. Since Feb 2024 a kernel driver, **UCPD.sys**, blocks writes to the `http`/`https`/`.pdf` UserChoice keys, and the validating hash contains machine-specific entropy. Setting it by script is impossible by design.

The only supported route is an OEM associations XML (`System\CPS-DefaultApps.xml`) imported with DISM, which Windows applies **at each user's first logon** and only if the target app is already installed. That forces the ordering:

- **Fresh build:** the system script installs Chrome during the *specialize* pass, before either profile exists, then imports the XML. Both CPS and Client get Chrome. This is why Chrome is installed there and not with the other software.
- **Sub-hire:** no answer file runs, so the `DefaultBrowser` tweak does the import instead. It is ordered **before** the `Accounts` tweak so the CPS and Client accounts it creates pick it up. The hire company's own account, already signed in, cannot be changed.
- **Handback** puts Windows' own list back (kept by the sub-hire build as `System32\OEMDefaultAssociations.before-CPS.xml`), or removes ours if there is no copy, so returned laptops stop pushing Chrome at new accounts.
- **The import REPLACES Windows' own `OEMDefaultAssociations.xml`; it does not merge.** Windows' list is what gives a new account Photos for pictures and Media Player for video. Ours used to name only Chrome, so JPEGs had **no app at all** for CPS and Client (RJC, Dec 2026). The file now spells out every default CPS relies on: Photos for pictures (`AppX43hnxtbyyps62jhe9sqpdzxn1790zetc`, inbox and protected from debloat) and VLC for video and audio. Add any new file type there, not in Settings.
- **VLC is installed during Setup** for the same reason as Chrome, by `System\Install-CPSEarlyApps.ps1`, which the menu hooks into the stick's answer file next to `Add-CPSWifi.ps1` (`$CPSAnswerHooks` in `CPS-AnswerFile.ps1`), so existing sticks get it with no answer-file regeneration. It runs after schneegans' commands (so after Chrome), downloads the newest VLC with internet (SHA-256 checked) or uses the stick's copy, under a hard time limit. The MSI's ProgIds are `VLC.<ext>.Document`; the .exe's are `VLC.<ext>`, so do not switch installers without changing the XML.
- **PDFs open in Chrome** (Dec 2026, Harry's choice). Chrome's PDF ProgId is `ChromePDF`, not `ChromeHTML`. Acrobat was ruled out because it installs after the CPS account's first sign-in, so Windows would only ever apply it to Client.
- **The build checks the result** (`Test-CPSDefaultBrowser`). It reads the CPS account's real `http`/`https`/`.pdf` choice (`UserChoiceLatest`, then `UserChoice`) and warns with the reason if it is not Chrome, comparing when the profile, Chrome and the file arrived and copying Setup's `CPS-System.log` lines. Before this, Chrome's own "make me the default" prompt was the only sign of a failure.
- **Chrome's own prompt** is separate from Windows' default. On the 8 Dec build (Windows 11 26H2) Windows had ChromeHTML for http/https/.html and links opened in Chrome, yet Chrome still asked. The DefaultBrowser tweak sets Chrome policy `DefaultBrowserSettingEnabled = 0`; handback removes it. Setup's `CPS-System.log` had also logged "DISM returned  - NOT changed" because exit codes were read without holding the process handle; fixed.
- **Ruled out:** the "Set a default associations configuration file" policy re-applies at every sign-in but only on domain- or Entra-joined PCs; CPS laptops are workgroup machines. Registry/SetUserFTA hacks are blocked by UCPD.

### Done on 10 August

- `CPS MENU.cmd` written to disk (it was missing entirely), `Refresh-Installers.ps1` and `README.md` updated to the newer versions
- `autounattend.xml` created — byte-identical to `latest-unattended.xml`, XML valid, both hooks confirmed
- Five bugs found and fixed — see below

---

## Known unknowns — test these before relying on the kit

**Sennheiser WSM silent switch — SOLVED.** `/S` works. Confirmed on a real build, 18 August: `attempt 1 of 4: /S` then `'/S' worked`. No longer a mystery, and the ArgsList already tries it first.

**d&b ArrayCalc silent switch — SOLVED.** The zip contains no MSI; it holds `SetupArrayCalc_V12_x64.exe`, which is d&b's own bootstrapper and takes **`/q`**. It rejects `/S`, `/VERYSILENT` and `/s /v"/qn"` and prints its usage instead. Its full option list: `/q` quiet, `/v` verbose, `/x` extract, `/msi <args>` pass-through to msiexec, `/l <dir>` log directory, `/launch-app`. Now pinned via `ExeArgsList` in the catalogue, and `/q` has been added to the generic fallback list — it was missing entirely, which is why every attempt failed.

**Original note, kept for context.** Sennheiser don't document one. The script tries `/S`, `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART`, `/s /v"/qn"`, `/quiet /norestart` in turn and checks after each whether the app appeared. If none work it says so clearly. Dante Controller's equivalent turned out to be `/S` — WSM is likely similar but unconfirmed. **If you find the working switch, add it to `ArgsList` in `CPS-AppCatalog.ps1`.**

**Taskbar pins on 25H2.** A field report suggests only ~3 pins land reliably via the XML method. The kit pins exactly 3 (Explorer, Chrome, PowerPoint). Don't add more without testing.

**Office licensing.** Configured for `O365HomePremRetail` (Microsoft 365 Personal/Family) because CPS uses a personal Microsoft account. **Personal allows one signed-in device at a time; Family allows six.** Across a fleet this will start deactivating on the oldest machine. The fix is a Business Standard subscription and a one-line change to `OfficeProductId` in `CPS-Config.ps1`.

---

## HP drivers (December 2026)

CPS laptops are **HP ProBook 4 G1ah 14** (AMD). On a clean Windows install the sound only worked after opening the Sound dialog. That model's audio is HP SoftPaq "Realtek High-Definition (HD) Audio Driver" (sp174181 at the time), which bundles the **AMD Audio CoProcessor**, a **Fortemedia audio effects (APO)** driver and the Realtek driver; Windows' generic drivers leave that stack half set up. `CPS-Drivers.ps1` runs HP Image Assistant (Drivers category only) as the first system setting of a build, then restarts the audio services.

- HPIA needs internet, so this step is the one exception to offline builds. With no internet it fails visibly in the summary rather than silently.
- SoftPaqs are cached on the stick per HP platform ID, so stick clones carry them.
- HPIA supports HP business models only; consumer HPs get Windows Update drivers instead (exit code 4096).
- **Wi-Fi with no internet (Dec 2026).** A fresh Windows 11 install on the ProBook 4 G1ah has **no Wi-Fi driver**. HPIA's SoftPaqs are cached per platform on the stick; the first system setting of a build, when offline, unpacks those and installs them with `pnputil /add-driver /subdirs /install` before the Wi-Fi step. Harry chose this over keeping HP's 1.2 GB driver pack on the stick (briefly added, then removed): the first build of each model needs a cable or phone tethering.
- **`$WinPEDriver$` (Dec 2026).** Option 3 (Refresh-Installers) fetches each model's WLAN/Ethernet SoftPaqs from HP's reference file (`hpia.hpcloud.hp.com/ref/<plat>/...cab`) into `<stick root>\$WinPEDriver$\HP <plat>\<spid>\`, SHA256-checked, stale ones pruned. Models = the `HPModels` list (per-stick, in CPS-Local.ps1, edited on the option 6 "Laptop models" tab; default 8DF7 in CPS-Config.ps1) plus any `Software\HP\SoftPaqs\<plat>` folder; HPIA runs add new models automatically. Harry rejected a hard-coded model list: it must stay editable, including typing a code in by hand.
- Not done: putting the network drivers in `$WinPEDriver$` at the stick root so Windows Setup itself has Wi-Fi. Not needed while Wi-Fi is first used at first logon.

## Lenovo drivers and fast drivers (December 2026)

In-house laptops are HP or Lenovo. `CPS-Lenovo.ps1` mirrors the HP step with **Lenovo.Client.Update** (LCU, Lenovo's own signed PowerShell module from the PowerShell Gallery). Chosen over Thin Installer (needs a repository) and System Update (heavier, has its own UI and service).

- LCU runs in a child process (`Invoke-CPSLenovoUpdate.ps1`) with a time limit and writes JSON. Two passes, as Lenovo advise. Drivers only, reboot type 0 or 3 only.
- `Install-CPSLenovoDrivers` returns HPIA's codes, so menu option D treats both makes the same.
- Model key = machine type. Lists come from `download.lenovo.com/catalog/<type>_Win11.xml`; no list means the Windows Update fallback.
- Settings keys `HPDrivers` / `HPSavedDrivers` in the catalogue now cover both makes; the names were kept so nothing that refers to them breaks.
- CPS's Lenovo is the **ThinkPad E590** (types 20NB, 20NC; both default entries). Its Windows 11 list has 25 packages but no audio or Ethernet: Lenovo list those for Windows 10 only (Synaptics audio r0yac25w). The step therefore also asks Windows Update when a model's list has no Audio category. Firmware offered by Windows Update is skipped.
- **Not yet run on a real Lenovo.**

**Fast drivers** (`FastDrivers`, off by default) exists because the driver step was 14 of 24 minutes on the last logged ProBook build. What was found:

- HP's audio "installer" (sp174865) is only `pnputil /add-driver .\*.inf /subdirs /install` over 69 drivers for many models. Matching INF hardware IDs, and following `ComponentIDs` to the `SWC\` devices they create, picks 11 for the ProBook 4 G1ah. `amdacpbusext` is not one of them (its IDs are for other chip revisions).
- Windows Update installs an older audio set during the first session, which is what HP's package then has to replace. So drivers go on in the specialize pass (Setup restarts afterwards) and Windows Update's drivers are held until the end of the build (`ExcludeWUDriversInQualityUpdate`, `SearchOrderConfig`), with a scheduled task as a safety net.
- Audio is deliberately not in `$WinPEDriver$`: that loads into WinPE's memory, and the package is 590 MB unpacked.
- HPIA still runs, from a local copy of the saved packs. If the matched audio install fails, HP's full installer runs as before.
- **Not yet proven on hardware**: needs a second build of the same model with the box ticked. Compare times in the summary and check sound works at first sign-in before making it the default.

## Decisions worth not re-litigating

**Offline is the default.** `OnlineTopUp = $false`. Builds install from the USB and never download. This was changed after a build was observed pulling packages over the network — downloading belongs in Stage 1, in the office, not in a loading bay. Don't flip this back without a reason.

**Get Help and Quick Assist are deliberately NOT debloated.** On Windows 11 24H2+ the network, audio and printer troubleshooters live *inside* the Get Help app — removing it breaks them, which is exactly wrong for a laptop that turns up at a venue with a network fault. Quick Assist is the zero-install way to remote onto a machine.

**`DisableWindowsConsumerFeatures` doesn't work on Windows 11 Pro.** Microsoft restricted it to Enterprise/Education. It's set anyway (harmless), but the per-user `ContentDeliveryManager` values are what actually stop the Store reinstalling bloat on Pro. `SilentInstalledAppsEnabled = 0` is the important one.

**Chrome is fetched directly from Google, not winget.** The winget Chrome manifest hash goes stale every time Google ships a build and the install then fails outright.

**Taskbar uses the seeding method** (`LayoutXMLPath`), not the locking policy — so a technician can still pin and unpin normally.

**The wallpaper is set twice on purpose.** The answer file downloads it during setup (fails silently offline); the deploy script prefers a cached copy on the USB. Sub-hires never touch the answer file, so the deploy script is the only thing that brands them. Warehouse has WiFi so either works.

**d&b version probing is capped.** ArrayCalc and R1 download from `swupdate.dbaudio.com`, which publishes no "latest" link — so the script walks version numbers. Hard 45-second budget per app. Set `DbAudioVersionProbe = $false` to skip it and use the pinned versions (ArrayCalc 12.4.1, R1 3.46.0).

---

## Bugs already found and fixed — don't reintroduce these

| Bug | Cause | Fix |
|---|---|---|
| "No internet" on a working connection | Only tested `msftconnecttest.com`, commonly DNS-blocked | 5 endpoints + raw TCP fallback + proxy support |
| Refresh hung on ArrayCalc/R1 | Tried HTTPS first on an HTTP-only server; every probe burned a 15s timeout | Scheme order fixed, cached per host, hard time budget |
| Builds re-downloaded everything | BITS preserves the *server's* Last-Modified, so fresh files looked weeks old | Stamp download time; `refresh-manifest.json` records real fetch dates |
| Dante showed Modify/Repair/Uninstall dialog | Detection checked `Program Files (x86)`; Dante 4.x is 64-bit. Script thought it failed and ran the installer again | Detection now checks the uninstall registry by display name first |
| **A dialog could hang a build forever** | `Invoke-CPSInstaller` used `-Wait` with no timeout | Real timeout implemented, process killed and reported |
| OBS profile didn't appear | `global.ini` said `Profile=CPS`, but the profile is internally named `CPS OBS Settings` | Names now read from the files themselves |
| OBS recordings path broken | Backslash escaping produced `C:\\\\CPS\\\\Recordings` | Use `.Replace()` not `-replace`; all three output paths set |
| `$host` / `$profile` / `$args` collisions | PowerShell automatic variables | Renamed |
| Strict mode crashes | `Set-StrictMode -Latest` throws on any missing hashtable key | Removed from `Deploy-CPS.ps1` |
| **Never-sleep settings silently discarded** | `powercfg /change` and `SCHEME_CURRENT` write to the *active* scheme. The High performance switch ran at the END of `Set-CPSPowerSettings`, so every timeout and USB selective suspend went to Balanced and was then abandoned. Display blanked at 15 min and USB audio dropouts came back — with the log reporting all of it green | Scheme is now selected FIRST, at the top of the function, and `/setactive` checks `$LASTEXITCODE` |
| Write-protected USB not caught | `Out-File` raises a *non-terminating* error, and the script runs with `$ErrorActionPreference = 'Continue'`, so the `catch` never fired. A write-protected stick failed 6 GB of downloads one at a time | `-ErrorAction Stop` on the probe; `[System.IO.Directory]::CreateDirectory` instead of `New-Item -Path` (no `-LiteralPath` in 5.1, so `[` in a path broke it); real error message now printed |
| Zero-touch build never finished | `-Mode Build` runs without `-Unattended` and `ZeroTouch = $false`, so the end-of-run `ReadKey` was reached on every build and waited forever for a keypress | Bounded 120s wait, skipped entirely when output is redirected (which it is at first logon) |
| OBS profile ignored | `Set-Content -Encoding UTF8` **always** writes a BOM in PS 5.1. `<BOM>[General]` isn't a valid section header, so `FirstRun=true` was lost and the setup wizard appeared on site | `[System.IO.File]::WriteAllText` with `UTF8Encoding($false)`, matching what the taskbar XML already did. Read side now specifies `-Encoding UTF8` too |
| Handback wallpaper refresh did nothing | `& rundll32.exe user32.dll, UpdatePerUserSystemParameters` — PowerShell splits on the space into two arguments | Quoted as one token: `'user32.dll,UpdatePerUserSystemParameters'` |

---

## Handback: what it does and does not clean

New **section 6** strips the AI/Copilot/debloat *registry policies* from three places: HKLM, HKCU, and `C:\Users\Default\NTUSER.DAT`. The Default-profile one matters most — without it, every account the hire company creates afterwards silently inherits CPS settings.

Two things are **deliberately reported, not reversed** — both are logged so the next person knows:

- **Store apps.** `Remove-CPSBloat` uninstalls *and* de-provisions consumer apps. Reinstalling the right set blind isn't sensible.
- **Recall.** Removed as a Windows optional feature on Copilot+ hardware. Nothing distinguishes "CPS removed it" from "shipped without it", so the state is reported rather than judged.
- **`WSAIFabricSvc`** is left on Manual start. Manual is benign, and Microsoft don't document the shipped default.

Note the HKCU pass only cleans the account **running handback**. If the deploy was run from a different account, log into that one and run it again — the script says so in the log.

---

## File inventory

| File | Purpose | Edit it? |
|---|---|---|
| `CPS MENU.cmd` | **The only file to open.** Menu for everything. | No |
| `CPS-Config.ps1` | Defaults for every stick: zero-touch toggle, Office SKU, accounts, paths, AI/debloat options, update source | **In the repo**, then release |
| `CPS-Local.ps1` | Per-stick: admin password, GitHub token, overrides. Not in git | Via menu option 6 |
| `Update-CPSKit.ps1` | Self-update from GitHub releases | Rarely |
| `Setup-CPSStick.ps1`, `CPS-LocalSettings.ps1` | Option 6 settings screen and the code that edits `CPS-Local.ps1` | Rarely |
| `CPS-AppCatalog.ps1` | The 13 apps + 11 system tasks. Add apps here. | To add software |
| `Deploy-CPS.ps1` | Install engine + checkbox picker GUI | Rarely |
| `Refresh-Installers.ps1` | Stage 1 downloader | Rarely |
| `CPS-Download.ps1` | URL resolution, version probing, downloads | Rarely |
| `CPS-Tasks.ps1` | Power, OBS, wallpaper, accounts, firewall, debloat, AI, taskbar | Rarely |
| `Handback-CPS.ps1` | Strips CPS off a hire laptop | No |
| `Test-CPSUSB.ps1` | Verifies the USB will actually build | No |
| `Test-CPSNetwork.ps1` | Per-vendor connectivity test | No |
| `answer-file/scripts/` (repo only) | Two scripts pasted into the online answer-file editor | When the hooks change |
| `autounattend.xml` | The answer file. **Belongs at the USB ROOT, not here** | No |
| `answer-file/settings-url.redacted.txt` (repo only) | The schneegans settings URL with the password and Wi-Fi key replaced by `CHANGE_ME` | When regenerated |
| `README.md` | Full guide | — |

**Never double-click the `.ps1` files** — Windows opens them in Notepad.

---

## Environment facts

- Source: this repository. Before December 2026 the working copy was `C:\Users\Harry\Downloads\CPS Unattended` on `he-laptop`
- Builds happen in the warehouse, WiFi available
- Laptops are Windows 11 **Pro**
- Accounts: `CPS` (admin, password set per stick in `CPS-Local.ps1`, never in the repo) and `Client` (standard, no password)
- Wi-Fi profile `CPS Wi-Fi Network` is embedded in the answer file. Since December 2026 each stick also has its own list of networks (`WifiNetworks` in `CPS-Local.ps1`, set in option 6), which the "Wi-Fi networks from this stick" step adds on every build, sub-hire and reset, and handback removes
- Answer file settings URL is in a comment on **line 3** of `autounattend.xml`, and a redacted copy is in `answer-file/settings-url.redacted.txt`
- Manual downloads (login-walled): Dante Controller ✅ present, Sennheiser WSM ✅ present
- Recordings go to `C:\CPS\Recordings`; logs to `C:\CPS\Logs`

---

## If you're a new chat picking this up

The scripts are heavily commented — the *why* is in the code, not just the *what*. Start with `CPS-Config.ps1` for the knobs and `CPS-AppCatalog.ps1` for the structure.

Everything is Windows PowerShell 5.1 compatible (no PS7-only syntax) because it runs on stock Windows. Verify changes parse before delivering — a syntax error in a script that runs at first logon is discovered by a technician at a venue, not by you.

---

## GitHub and self-update (December 2026)

**Layout.** `usb/` in the repository is exactly what goes on the stick: `usb/Start CPS.cmd` at the drive root and `usb/CPS Unattended/` beside it. Everything else (`answer-file/`, `docs/`, `tools/`, `.github/`) is for maintaining the kit and never goes on a stick.

**Releases.** `tools/New-Release.ps1 -Version x.y.z` bumps `System\VERSION`, dates the CHANGELOG section, runs `tools/Test-Kit.ps1`, commits and tags. Pushing the tag runs `.github/workflows/release.yml`, which re-runs the checks in Windows PowerShell 5.1 and publishes `CPS-Unattended-x.y.z.zip` as a release.

**Self-update.** `System\Update-CPSKit.ps1` asks GitHub for the latest release, compares it with `System\VERSION`, downloads the zip, parses every `.ps1` in it, and only then copies files onto the stick. Things worth knowing before touching it:

- It never writes `Software\`, `CPS-Local.ps1` or `autounattend.xml`.
- **The running menu cannot be overwritten.** cmd.exe reads a batch file from disk as it executes, so the new menu is written as `CPS MENU.cmd.new` and the menu swaps it in from inside a parenthesised `if` block (which cmd has already read into memory) and then hands over to the new file without `call`. Do not "simplify" that into a plain copy.
- Hidden files must be set to Normal before `File.Copy` can overwrite them.
- Release asset downloads go through the API URL with the token, and the redirect to storage is followed **without** the token. That is what makes a private repository work.
- It records a SHA-256 of every file it installed in `System\kit-manifest.json`. That is how it knows (a) which files a newer version dropped, so they can be removed, and (b) whether `CPS-Config.ps1` was edited on the stick, in which case changed settings are copied into `CPS-Local.ps1` before the file is replaced.
- Replaced files go to a hidden `.previous-version\` folder.

**Secrets.** The admin password and GitHub token are only ever in `System\CPS-Local.ps1` on the stick. They are stored in plain text on purpose: the deploy needs the real password to create the account on a hire laptop, and there is nowhere to keep a decryption key that is not also on the stick. The stick is the thing to protect. `.gitignore`, `tools/Test-Kit.ps1` (in CI) and the optional pre-commit hook all stop secrets reaching GitHub.

**Also fixed in 1.0.0.** Menu option 3 never reported failed downloads: it tested the errorlevel after `call :countsoftware`, which resets it. The result is now captured first.
