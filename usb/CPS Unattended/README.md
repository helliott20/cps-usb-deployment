# CPS Windows Deployment

Builds a CPS show laptop from scratch, or sets up a sub-hire laptop that's come in from an external hire company.

---

## Just open `CPS MENU.cmd`

That's the only file you need. Everything runs from there:

```
  ON A LAPTOP
    1   Set up this laptop
    2   Prepare this laptop to go back
    R   Reset a CPS laptop for the next job
    D   Check the drivers on an HP or Lenovo laptop

  IN THE OFFICE
    3   Download the latest installers
    4   Check this USB is ready to build from
    5   Check what this network can reach
    8   Update just the CPS scripts

    6   Settings for this stick
    7   Open the guide
```

It shows you the folder it's running from, which version of the scripts the stick has, and how many installers are staged — so if you're in the wrong copy of the folder, you'll see it before you start.

**Everything else in this folder is machinery. Don't double-click the `.ps1` files** — Windows opens them in Notepad rather than running them.

### The three jobs, in order

| When | Do this |
|---|---|
| **Once, in the office** | Menu → **3**. Gets the latest scripts from GitHub, then downloads ~6 GB of software. |
| **Every so often** | Menu → **3** again. Picks up new scripts and new software versions. |
| **Every new laptop** | Boot from the USB. It builds itself. |
| **A hire laptop arrives** | Plug USB in, Menu → **1**. |
| **A hire laptop leaves** | Menu → **2**. Copy recordings off first. |
| **A CPS laptop is back from a job** | Menu → **R**. Copy recordings off first. |
| **An HP or Lenovo laptop's sound or another device is playing up** | Menu → **D**. Needs internet. |

### The one rule

**Run the menu from the USB stick, not from a copy in Downloads.** The scripts work relative to where they sit, so running the refresh from the wrong folder downloads 6 GB into the wrong place. The menu warns you if it looks wrong.

---

## The idea in one paragraph

Getting installers and installing them are separated into two stages. **Stage 1** runs in the office with internet and fills the `Software\` folder on the USB with the current version of everything. **Stage 2** runs on the laptop and installs from that folder — no internet needed. So you get "always the latest version" without the build depending on venue Wi-Fi, which is the thing that actually goes wrong on site.

If the laptop *does* happen to have internet, Stage 2 quietly checks for anything newer and uses it. If not, it uses the USB copies and says so.

---

## What's in the folder

What you see when you open the folder:

| Item | What it's for |
|---|---|
| **`CPS MENU.cmd`** | **The only thing you need to open.** Everything runs from here. |
| `README.md` | This guide. |
| `autounattend.xml` | The answer file. **Belongs at the USB root**, one level up - it is staged here so it is easy to find. |
| `Software\` | Where the installers live. About 6 GB once filled. |

Everything else lives in a **hidden `System\` folder**: the scripts and the settings. It is hidden on purpose so nobody double-clicks a `.ps1` by accident and gets Notepad, or worse, edits one.

To change settings, use **`CPS MENU.cmd` option 6**. To look inside, turn on **View > Show > Hidden items** in File Explorer.

| Inside `System\` | What it's for |
|---|---|
| `CPS-Local.ps1` | **This stick's own settings**: the admin password, the Wi-Fi networks, the GitHub token, and anything this stick does differently. Edited through menu option 6. Never uploaded, never replaced by an update, copied along with the stick. |
| `CPS-Config.ps1` | The default settings, with an explanation of each. **Replaced by every update** - change a setting with option 6 instead. |
| `VERSION` | Which version of the scripts this stick has. |
| `Update-CPSKit.ps1` | Fetches newer scripts from GitHub (menu options 3 and 8). |
| `Setup-CPSStick.ps1`, `CPS-LocalSettings.ps1` | The settings window behind option 6, and the code that reads and writes `CPS-Local.ps1`. |
| `CPS-AppCatalog.ps1` | The list of apps and settings tasks. Add a new one by copying a block. |
| `Deploy-CPS.ps1` | The install engine and the picker window. |
| `Refresh-Installers.ps1` | The downloader. |
| `CPS-Download.ps1` | Shared download logic (version resolution, evergreen URLs). |
| `CPS-Tasks.ps1` | Power settings, OBS config, wallpaper, accounts, firewall, AI, default apps. |
| `CPS-Drivers.ps1` | HP drivers via HP Image Assistant, with a Windows Update fallback. |
| `CPS-Lenovo.ps1`, `Invoke-CPSLenovoUpdate.ps1` | The same for Lenovo, via Lenovo's own Lenovo.Client.Update. |
| `CPS-FastDrivers.ps1`, `Install-CPSSetupDrivers.ps1` | The fast drivers test method (off by default). |
| `Check-CPSDrivers.ps1` | Checks and updates an already set up HP laptop's drivers (option D). |
| `Handback-CPS.ps1` | The clean-up logic for hire laptops going back (option 2). |
| `Reset-CPSLaptop.ps1` | Resets a CPS laptop for the next job (option R). |
| `CPS-DefaultApps.xml` | The default apps: Chrome for the web and PDFs, Photos for pictures, VLC for video and audio. It replaces Windows' own list, so anything not in it has no default. Read the comment inside before changing it. |
| `Install-CPSEarlyApps.ps1` | Run by the answer file during Windows Setup: installs VLC (newest from VideoLAN with internet, else the stick's copy) before any account exists, so it is the default for both accounts. Log: `C:\CPS\Logs\CPS-SetupApps.log`. |
| `Test-CPSUSB.ps1`, `Test-CPSNetwork.ps1` | The two checkers behind menu options 4 and 5. |
| `New-CPSStick.ps1` | Makes a new stick from this one (option 9, or `Make a CPS stick.cmd` at the root of the stick). |
| `Run-*.cmd` | Old direct entry points. Superseded by the menu; kept so nothing referencing them breaks. |

The answer-file scripts, the handover notes and the developer docs live in the GitHub repository rather than on the stick.

There is also a **hidden `Deploy-CPS.ps1` at the top level**. It is a short forwarder that calls the real one in `System\`. It exists because the answer file's first-logon hook looks for that exact path - **do not delete it.**

Put the whole `CPS Unattended` folder in the root of the USB stick, alongside the Windows install files.

> **Copying the folder?** Turn on **View > Show > Hidden items** in File Explorer first. With hidden items off, Explorer leaves `System\` behind and you get a folder that looks complete and does nothing. `CPS MENU.cmd` checks for this and tells you if it happened.

---

## Making another stick

Plug a 32 GB or bigger USB stick into a Windows PC with this stick, open **`CPS MENU.cmd`** and choose **option 9** (or double-click **`Make a CPS stick.cmd`** at the root of this stick). It writes the Windows 11 installer, the latest scripts, this stick's settings and answer file and its software onto the new stick, then runs the check. You pick the new stick from a list and nothing is wiped until you type **ERASE**. If the new stick already has Windows on it, it can keep it.

A stick made this way has a small **CPS-BOOT** drive as well as the main **CPS** drive. CPS-BOOT only starts the Windows installer: leave it alone. Everything else, including this menu, is on CPS. Use option 9 rather than copying in File Explorer, which leaves the boot drive behind.

---

## First-time setup

### 1. Fill the USB

Plug the stick into an office PC with decent internet, open **`CPS MENU.cmd`** and choose **option 3**.

First run takes 20–40 minutes, mostly the 4 GB Office payload. After that it's a few minutes — anything downloaded in the last 24 hours is skipped.

It'll tell you at the end if anything failed. A failure isn't fatal: that app just keeps its previous version.

### 2. Check the manual downloads

Two apps can't be automated, and both are already in your folder:

| App | Why it's manual | Where |
|---|---|---|
| **Dante Controller** | Audinate require an account to download | [my.audinate.com](https://my.audinate.com/support/downloads/dante-controller) |
| **Sennheiser WSM** | Download link is a per-version GUID generated by the page | [sennheiser.com](https://www.sennheiser.com/en-gb/catalog/products/software/wireless-systems-manager/wsm-111113) |

**PDF to PowerPoint** comes from the `latest` release of [helliott20/pdf2pptx](https://github.com/helliott20/pdf2pptx/releases/tag/latest), which is rebuilt in place on every push. So option 3, and a build that has internet, compare the stick's copy with GitHub's SHA-256 every time and download it only when there is a new build; offline, the stick's copy is used. It has no installer: the build copies it to `C:\Program Files\PDF to PowerPoint\` and adds a Start menu entry for every account, and handback with `-RemoveSoftware` takes both away again.

Drop the `.exe` anywhere under `Software\` — the script searches the whole tree and doesn't care about folder names or version numbers in the filename.

> **Watch out:** some browsers save the Sennheiser installer as `.exe.bin`. Rename it back to `.exe` or it won't run. (Yours was already like this — I've renamed it.)

Everything else — including **d&b ArrayCalc and R1**, which I'd assumed were behind a login wall — downloads automatically. They come straight off d&b's update server and contain proper MSIs.

### 3. Build the answer file

See the next section.

---

## Keeping the stick up to date

The scripts live on GitHub. **Menu option 3** checks for a newer version of them first, installs it if there is one, and then downloads the software as before. **Option 8** does just the scripts, in under a minute.

- It only replaces the scripts, the menu and this guide. **The installers in `Software\`, this stick's settings and `autounattend.xml` are never touched.**
- No internet, or GitHub unreachable? It says so and carries on with the scripts already on the stick.
- If the menu itself changed, it restarts itself once - that is expected.
- The files it replaced are kept in a hidden `.previous-version` folder, in case a new version ever needs undoing.

**Making more sticks:** copy a stick that is already set up, with hidden items showing. The copy gets the scripts, the software and the settings, and works straight away. Each stick updates itself independently.

**A brand new stick** (no settings yet) asks for the CPS admin password the first time the menu opens. Press Enter to skip if you do not know it - everything except creating accounts on hire laptops works without it.

---

## Putting this into the Schneegans answer file

You'll use the online editor rather than hand-editing XML, so you can regenerate later without losing anything.

The files for this are in the GitHub repository, in the `answer-file` folder - not on the stick.

**1.** Open your existing configuration. Your current `autounattend.xml` has the full settings URL embedded in a comment on its third line - copy the long `https://schneegans.de/windows/unattend-generator/?LanguageMode=...` link and paste it into your browser. That restores every setting you'd already chosen. If you do not have the file to hand, use `answer-file/settings-url.redacted.txt` from the repository and type the admin password and Wi-Fi key back in where it says `CHANGE_ME`.

**2.** Scroll down to the **Scripts** section. It sits after the user accounts settings and before the AppLocker section.

**3.** Find **`System` scripts** ("These scripts will run in the system context, before user accounts are created").

- Set the script type dropdown to **`ps1`**
- Paste in the entire contents of `answer-file/scripts/1 - System script.ps1`

This applies the power settings and Windows Update rules early, so that even if something goes wrong later you're not left with a laptop that sleeps mid-show. It also installs Chrome and makes it the default browser - that has to happen here, before any user profile exists, or Windows will not permit it. The reasoning is in the comments in the script.

**4.** Find **`FirstLogon` scripts** ("These scripts will run when the first user logs on").

- Set the script type dropdown to **`ps1`**
- Paste in the entire contents of `answer-file/scripts/2 - FirstLogon script.ps1`

This is the one that installs your software. It searches every drive letter for `Deploy-CPS.ps1`, so it doesn't matter what letter the USB comes up as.

**5.** Click **Download answer file** and save `autounattend.xml` to the root of your USB stick.

**6.** Copy the whole `CPS Unattended` folder onto the same stick.

The stick then looks like:

```
E:\
├── autounattend.xml          <- from the generator
├── sources\                  <- Windows install files
├── boot\
├── Start CPS.cmd             <- optional launcher, opens the menu
└── CPS Unattended\
    ├── CPS MENU.cmd          <- the only file to open
    ├── README.md
    ├── Deploy-CPS.ps1        <- hidden forwarder, do not delete
    ├── System\               <- hidden, all the machinery
    └── Software\             <- the installers
```

---

## Zero touch vs the picker

The default is set in `System\CPS-Config.ps1`:

```powershell
ZeroTouch = $false
```

To change it on one stick, open **`CPS MENU.cmd` option 6**, tick **Zero touch** on the **Builds and updates** tab and choose **Save**. To change it for every stick, change the default in the GitHub repository and publish a release.

| Setting | What happens on a fresh Windows build |
|---|---|
| `$false` *(current)* | The picker appears with everything ticked and a 90-second countdown. Untick anything you don't want for that machine, or walk away and it starts on its own. |
| `$true` | No picker. Installs everything and finishes on its own. Properly unattended. |

The countdown stops the moment you click anything, so you won't get the build starting under you mid-tick.

Change the countdown length with `PickerTimeoutSeconds`. Set it to `0` to wait forever.

**Choosing option 1 from the menu always shows the picker**, regardless of this setting.

---

## Day-to-day use

### Building a new CPS laptop

Boot from the USB. Windows installs, you type the computer name when prompted, and at first logon the picker appears. Tick, Start, done.

### Setting up a sub-hire laptop

1. Plug the USB into the hire laptop
2. Open `CPS Unattended`
3. Choose **option 1**. Windows asks for administrator permission.
4. Tick what that job needs, press Start

The sub-hire defaults are deliberately different from a full build: **Office is off** (don't install Office on a machine you're giving back) and **Create CPS and Client accounts is on** (a hire laptop won't have them).

Click any line in the window to see what it does in the panel at the bottom.

### Giving a sub-hire laptop back

1. **Copy any recordings off `C:\CPS\Recordings` first**
2. Double-click **`CPS MENU.cmd`** and choose **option 2**

It removes the CPS accounts and profiles, wallpaper and lock screen, power and update settings, firewall rules, the OBS profile, `C:\CPS`, and the saved CPS Wi-Fi password.

It counts the recordings first and makes you type `DELETE` to confirm if it finds any. It leaves the software installed unless you run it with `-RemoveSoftware`.

### Resetting a CPS laptop after a job

1. **Copy any recordings off `C:\CPS\Recordings` first**
2. Open **`CPS MENU.cmd`** and choose **R**

In the CPS and Client accounts it empties Desktop (keeping shortcuts), Documents, Downloads, Pictures, Videos and Music, the recycle bin, temp files, and the recent-files lists in Windows, Word, Excel and PowerPoint. It shows you the recordings and asks you to type `DELETE` before removing them. Then it puts back the wallpaper and lock screen (for both accounts), the taskbar on the main display only (for both accounts), power settings, OBS profile and scenes, the `C:\CPS` folders, firewall rules and AI settings.

**It does not sign anything out.** Office, Dropbox, Chrome and every app's settings are left alone, as is installed software. **Dropbox and OneDrive folders are never touched**, even if they sit inside Documents - deleting synced files would delete them from the cloud too.

Other accounts on the laptop are never touched. Which accounts are reset, and which settings are put back, are `ResetAccounts` and `ResetTasks` in the settings.

To see what it would delete without deleting anything:

```powershell
.\Reset-CPSLaptop.ps1 -WhatIf
```

---

## Before you trust it on a job

Two things need one live test, because neither Audinate nor Sennheiser document a silent install switch.

The script handles this by trying several common switches in turn and checking after each whether the app actually appeared — but you want to know it worked *before* you're relying on it.

**Build one test machine and check:**

1. Dante Controller is in Start menu, and the *Dante Discovery* and *Dante Control and Monitoring* services are running
2. Sennheiser WSM opens

If either failed, the deployment window will say so explicitly. Install it by hand, note which switch works, and add it to the `ArgsList` in `CPS-AppCatalog.ps1`. It'll then work silently on every machine after that.

**Also worth checking on that first machine:**

- Office activates when you sign in (see the note below)
- OBS opens with the CPS scenes and records to `C:\CPS\Recordings`
- The machine doesn't sleep after 20 minutes untouched

---

## Things worth knowing

### Office and your personal Microsoft account

You said normal personal Microsoft account, so it's configured as `O365HomePremRetail` (Microsoft 365 Personal/Family).

Be aware of the licensing limit: **Personal allows one signed-in device at a time; Family allows six.** Across a fleet of show laptops that will get tight, and Office will start deactivating on the oldest machine. If that becomes a problem, a Microsoft 365 Business Standard subscription is the proper answer — change `OfficeProductId` (in the repository for every stick, or with option 6 for one) and re-run the refresh.

Office installs but won't activate until someone signs in. That's expected.

### Zoom auto-updates

Zoom **removed** the ability to disable auto-update from the installer command line. Most guides online still list `ZoomAutoUpdate=false` — that no longer does anything. It's now controlled by the Enterprise Auto Update Policy in the Zoom web portal. Worth locking down there if you don't want Zoom updating itself before a show.

### Your OBS scene collection

The scenes reference **Blackmagic Web Presenter** hardware by USB device path. On a machine without that kit plugged in, the sources will show as missing — that's normal, not a broken deployment. They'll bind when the hardware's connected.

Your `basic.ini` had recordings pointing at `C:\Users\cpshi\Videos`, which only exists on one machine. All three output paths (simple, advanced and FFmpeg) are now rewritten to `C:\CPS\Recordings`, which exists on every build and is writable by the non-admin Client account.

### The wallpaper is set twice, on purpose

Your answer file already sets the wallpaper, and so does the deploy script. That's deliberate, not an oversight:

- **The answer file downloads the image from postimg.cc during Windows setup.** On a build with no internet that fails silently and you get no branding at all.
- **The deploy script prefers a cached copy** at `Software\Branding\Wallpaper.jpg`, which menu option 3 now downloads for you. So branding works offline.
- **Sub-hire laptops never touch the answer file**, so the deploy script is the only thing that brands them.

On a fresh build with internet, both run and you get the same result — it's just set twice, which costs nothing.

If you'd rather not have the duplication on fresh builds, untick "CPS wallpaper and lock screen" in the picker. Just don't do that on an offline build.

### VLC

The default player for video and audio. Like Chrome it has to be installed **before** the CPS and Client accounts first sign in, or Windows will not make it their default, so on a fresh build it is installed during Windows Setup by `System\Install-CPSEarlyApps.ps1` (the menu adds the call to the stick's answer file by itself; no need to regenerate it). With internet that downloads the newest build from VideoLAN and checks it against VideoLAN's SHA-256; without, it installs the stick's copy from option 3. The build then finds it installed and skips it. Sub-hires install it with the other software, before the CPS and Client accounts are made. VLC's first-run privacy question and update pop-ups are turned off. The MSI is used, not the .exe, because `CPS-DefaultApps.xml` names the MSI's file types (`VLC.mp4.Document`).

### Chrome

Deliberately downloaded directly from Google rather than through winget. The winget Chrome package hash goes stale every time Google ships a build, and the install then fails outright — a well-known and long-standing issue.

### Wi-Fi networks

Each stick carries its own list of Wi-Fi networks, set in **`CPS MENU.cmd` option 6 → Wi-Fi networks**: **Add** a network (its name exactly as Windows shows it, the security type and the password), and use **Move up / Move down** to set the order. Untick a network to keep it on the list but leave it off laptops.

- The first system setting, **Wi-Fi networks from this stick**, saves every ticked network on the laptop for all users, set to connect automatically, and joins the first one in range so the HP drivers step after it has internet. It runs on builds, sub-hires and resets (option R).
- **Clean a laptop (option 2) removes them again**: the networks the build wrote down in `C:\CPS\wifi-networks.txt`, every network on the stick doing the clean-up, and the old `CPS Wi-Fi Network`.
- The passwords are kept in plain text in `System\CPS-Local.ps1` on the stick (laptops need the real password), never on GitHub. **Copies of the stick get the list too**, so take a home network off (or untick it) before a stick is copied for staff.
- **Windows Setup joins them too**, before its "connect you to a network" screen. Choosing **Save** in option 6 adds a call to `System\Add-CPSWifi.ps1` to the stick's `autounattend.xml` (once; the passwords stay in `CPS-Local.ps1`). Option 4 warns if a stick's answer file does not have it yet. Setup's log is `C:\CPS\Logs\CPS-SetupWifi.log`. The menu adds a second call the same way, to `System\Install-CPSEarlyApps.ps1`, which installs VLC during Setup (see VLC below).
- The answer file's own `CPS Wi-Fi Network` still works as before. If the same name is on the stick's list it simply replaces it.
- Security: **WPA2 / WPA3** suits almost every network, including mixed WPA2/WPA3 routers. Pick **WPA3 only** for a WPA3-only network, or **Open** for one with no password.

### HP and Lenovo laptops and drivers

**Wi-Fi first.** A fresh Windows install on the ProBooks has no Wi-Fi driver. HP Image Assistant saves every driver it downloads on the stick (`Software\HP\SoftPaqs\<model>\`), so the very first setting, **Drivers saved on this stick (incl. Wi-Fi)**, installs those when a build starts with no internet, and the Wi-Fi step after it can then connect. **The first build of each model has nothing saved yet**, so give that one a network cable or a phone's USB tethering. Every build after that, from this stick and its copies, gets Wi-Fi by itself.

**Wi-Fi driver in Windows Setup.** Menu option 3 also puts each known HP model's Wi-Fi and network drivers in `$WinPEDriver$` at the stick's root, downloaded from HP's own list for that model, so Windows Setup installs them itself. The models are in the settings window (option 6), **Laptop models** tab: **Add HP...** to type in HP's 4-character model code (e.g. `8DF7`, shown as "platform" in a build log), **Add this laptop** when you are on the laptop, **Remove** to drop one. A build adds a new HP model by itself the first time it runs on one; run option 3 afterwards to fetch its drivers.

On an HP, the **HP and Lenovo drivers** setting (straight after Wi-Fi), runs HP's own driver tool silently and installs the drivers HP recommend for that exact model. On a Lenovo it runs Lenovo's (below); on any other make it does nothing. It exists because a plain Windows install on some HP models gets sound that only works after you open the Windows Sound dialog; HP's audio drivers fix that.

- **It needs internet**, unlike the rest of the build: which drivers a laptop needs depends on its exact hardware. Without internet it is skipped and shows as failed in the summary. Add the network to the stick (option 6), then open the menu, untick everything except "Wi-Fi networks from this stick" and "HP and Lenovo drivers" and run it again. On a laptop that is already set up, use **menu option D** instead.
- **Menu option D** checks the drivers on a laptop that is already set up: it lists anything missing or out of date, then asks before installing. Use it when a laptop comes back with sound trouble, or after a big Windows update. Its log is `C:\CPS\Logs\Drivers_<date>.log`.
- **Drivers only.** No BIOS, firmware or HP software. Change `HPDriversCategory` if you ever want more.
- **Driver packs are kept on the stick** in `Software\HP\SoftPaqs\<model id>\`, so the second build of the same model is quicker. Menu option 3 keeps the tool itself (`Software\HP\HPIA\`) up to date.
- **HP's business models only** (EliteBook, ProBook, ZBook). On a consumer HP (Pavilion, Envy, Victus, HP 15) HP Image Assistant reports "not supported" and the step gets drivers from Windows Update instead.
- Off by default for sub-hires. Turn it off everywhere with `HPDrivers = $false`.

The log lists every driver it installed, any device still without a working driver, and the sound drivers with their versions. HP Image Assistant's own report is in `C:\CPS\Logs\HPIA_<date>\`.

**Lenovo laptops** get the same treatment from Lenovo's own driver tool, [Lenovo.Client.Update](https://docs.lenovocdrt.com/guides/lcu/):

- Same tick box, same menu option D, same need for internet. Drivers only: BIOS, firmware, Lenovo's apps and anything that restarts the laptop by itself are left alone, and listed in the log.
- Packages are kept in `Software\Lenovo\Packages\<machine type>\` for the next build, and used by themselves when a build starts with no internet. Option 3 keeps the tool on the stick (`Software\Lenovo\`).
- **Models** go by Lenovo's "machine type", the first four characters of the model number on the label underneath (`21HM` in `21HMCTO1WW`). Add them on the **Laptop models** tab with **Add Lenovo...** or **Add this laptop**, then run option 3 to put their Wi-Fi drivers in `$WinPEDriver$`. A build adds a new model by itself.
- The ThinkPad E590 (`20NB` and `20NC`) is on the list already.
- A Lenovo that Lenovo have no list for gets its drivers from Windows Update. So does the sound on a model whose Windows 11 list has no sound driver, such as the E590.
- Turn it off with `LenovoDrivers = $false`. Lenovo's log is `C:\CPS\Logs\Lenovo_<date>.log`.

**Fast drivers (test, off by default).** Option 6, **Builds and updates** tab. From the second build of a model, Windows Setup itself installs the drivers saved on the stick, but only the ones for that laptop, and Windows Update is kept from installing its own drivers until the build has finished. The normal driver step still runs afterwards, skips what is already right and fixes anything that is not. The first build of a model is a normal one. Log: `C:\CPS\Logs\CPS-SetupDrivers.log`. To go back, untick it.

### d&b ArrayCalc

Needs a **Vulkan-capable GPU** from V12.0.3 onwards. Older or low-end laptops may need to stay on V11.8.1 — change the version in `CPS-AppCatalog.ps1` if you hit that.

---

## Adding a new app later

In the GitHub repository, open `usb/CPS Unattended/System/CPS-AppCatalog.ps1`, copy an existing block, change the fields, and publish a release. Every stick picks it up at its next update. The picker builds itself from this list, so a new app appears automatically with no other changes.

For anything with a stable download link:

```powershell
$apps += @{
    Key         = 'MyApp'
    Name        = 'My Application'
    Category    = 'AV'              # Runtime, Core, AV, Audio, Office
    Default     = $true             # ticked on a full build
    SubHire     = $true             # ticked on a sub-hire
    File        = 'MyApp.msi'
    FilePattern = 'MyApp*.msi'
    Source      = @{ Type = 'Direct'; Url = 'https://example.com/latest.msi' }
    Install     = @{ Type = 'msi'; Args = '/qn /norestart' }
    Detect      = { Test-Path "$env:ProgramFiles\MyApp\MyApp.exe" }
    Notes       = 'Shown in the picker when you click this line.'
}
```

Source types available: `Direct`, `GitHubLatest`, `AdobeReader`, `DbAudio`, `Manual`, `Office`.
Install types: `msi`, `exe`, `exeTry`, `zipmsi`, `office`, `portable` (no installer: copy one program into Program Files with a Start menu entry).

---

## If something goes wrong

**Logs are at `C:\CPS\Logs\Deploy_<date>.log`.** The summary is at the top (and again at the bottom): every app and setting with OK / SKIP / WARN / FAIL, how long it took, and a "these need attention" list. Below it is every step in order; search for an app's name to find its part.

Each app's installer writes into its own file in the folder next to the log, `C:\CPS\Logs\Deploy_<date>\`: `<App>.log` is what the installer printed (and its exit code), `<App>.msi.log` is Windows Installer's own detailed log, and Microsoft 365's setup logs are there too. On screen you only see one line per app.

| Symptom | Cause |
|---|---|
| "Could not confirm an internet connection" when you know you're online | Run **`Test-CPSNetwork.ps1`** — it tests every vendor individually and tells you what's actually blocked. Then use `.\Refresh-Installers.ps1 -SkipInternetCheck`. Usually DNS filtering, a proxy, or endpoint protection inspecting HTTPS. |
| A build downloads software instead of using the USB copies | It only does that if an installer is **missing**, or older than `OnlineTopUpMaxAgeDays` (30) according to `Software\refresh-manifest.json`. If it's downloading things you know are on the stick, the manifest is missing — re-run menu option 3 to regenerate it, or set `OnlineTopUp = $false` for purely offline builds. |
| Refresh sits for ages on ArrayCalc or R1 | d&b publish no "latest" link, so the script tries version numbers to find the newest. It's capped at 45 seconds each and shows what it's trying. To skip it entirely, set `DbAudioVersionProbe = $false` (option 6 → 3) — it then downloads the exact version pinned in `CPS-AppCatalog.ps1`. |
| "COULD NOT FIND THE CPS DEPLOYMENT USB" at first logon | Stick was pulled during setup. Plug it back in, open `CPS MENU.cmd` and choose option 1. A note is left on the desktop. |
| App shows `[NOT ON USB]` in the picker | Run menu option 3, or it's one of the two manual downloads. |
| Office fails during refresh | Almost always the wrong `OfficeProductId` setting. |
| "GitHub rejected the token" during an update | The token on this stick has expired. Make a new one and set it with option 6 → 2. Only applies if the repository is private. |
| "Could not reach GitHub" during an update | No internet, or GitHub is blocked on this network. The stick keeps working with the scripts it has; try again elsewhere. |
| "Could not create 'CPS' - no admin password is set" | This stick has no admin password saved. Option 6 → 1. |
| "Installed but not detected" | The install probably worked; the detection path in the catalogue is wrong. Check by hand. |
| Nothing happens on double-click | Open `CPS MENU.cmd`, not the scripts. It asks for admin itself. |
| HP laptop: sound only works after opening the Sound dialog | The HP audio drivers are missing or were replaced. Menu option D, with internet. If it still happens, send Harry the `Deploy_<date>.log` and the `HPIA_<date>` folder from `C:\CPS\Logs`. |
| "HP drivers: no internet" | HP Image Assistant needs the internet. Connect to Wi-Fi and use menu option D. |
| R1 or Dante see no devices | Firewall. Make sure the "AV network firewall rules" box was ticked. |
| The folder looks empty apart from the menu | That is correct - the scripts are in a hidden `System\` folder. |
| Menu says the System folder is missing | It was copied with hidden items turned off. Turn them on and copy again. |
| Pictures, video or music open in the wrong app, or "no app associated" (JPEGs on RJC, Dec 2026) | `CPS-DefaultApps.xml` replaces Windows' own list of defaults, so a file type it leaves out gets no default for new accounts. It now names Photos for pictures and VLC for video and audio, and the build's "Default apps" line warns if the CPS account did not get them. A laptop built before the fix keeps its accounts' defaults: pick Photos once (right-click a JPEG > Open with > Choose another app > Always), or rebuild. |
| Chrome is not the default browser on the CPS account (Chrome asks to be made the default) | The build log's "Default apps (Chrome, Photos, VLC)" line says why, and copies what Windows Setup's system script reported (`C:\Windows\Setup\Scripts\CPS-System.log`). Usually Setup could not find the stick or install Chrome, or the answer file's System script is an old one. Windows cannot be made to change it by script for an account that has already signed in, so fix the cause and rebuild, or choose Chrome once in Settings > Apps > Default apps. |

**Useful command-line options:**

```powershell
.\Deploy-CPS.ps1 -Mode SubHire -WhatIf         # dry run, changes nothing
.\Deploy-CPS.ps1 -Apps Chrome,Zoom             # just these two
.\Deploy-CPS.ps1 -Mode Build -Unattended       # no picker, this once
.\Refresh-Installers.ps1 -SkipOffice           # skip the slow 4GB bit
.\Refresh-Installers.ps1 -Only ArrayCalc,R1    # refresh just these
.\Handback-CPS.ps1 -WhatIf                     # see what handback would remove
```
