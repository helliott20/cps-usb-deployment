# Changelog

All notable changes to the CPS USB deployment kit.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the kit uses [semantic versioning](https://semver.org/).

Add each change under **Unreleased** as you make it. `tools/New-Release.ps1` turns that section into the next version.

## [Unreleased]

### Added
- **HP drivers via HP Image Assistant.** New first system setting, "HP drivers (HP Image Assistant)", on by default for CPS builds and off for sub-hires. On an HP laptop it runs HPIA silently for the Drivers category only, keeps the downloaded driver packs on the stick per model (`Software\HP\SoftPaqs\<platform id>\`), restarts the Windows audio services afterwards, and logs every driver installed, any device still without a working driver, and the sound drivers with versions. Does nothing on other makes. Consumer HP models HPIA does not support fall back to drivers from Windows Update. Fixes the HP ProBook 4 G1ah sound that only worked after opening the Sound dialog (its AMD audio co-processor, Fortemedia and Realtek drivers come from HP's audio SoftPaq).
- Menu option 3 keeps HP Image Assistant itself current on the stick (`Software\HP\HPIA\`).
- New settings `HPDrivers`, `HPDriversCategory` and `HPDriversTimeoutMinutes`.

## [1.0.0] - 2026-12-06

First version from this repository. The kit itself is the August 2026 version described in `docs/HANDOVER.md`.

### Added
- **Reset a CPS laptop for the next job** (menu option R). Clears the last job's files from the CPS and Client accounts, the recordings (after confirmation), the recycle bin, temp files and recent-file lists, then puts the CPS wallpaper, power, OBS, folder, firewall and AI settings back. Never signs out of Office, Dropbox or Chrome, and never touches Dropbox or OneDrive folders or anything behind a junction.
- **Self-update from GitHub.** Menu option 3 now fetches the latest released scripts before downloading software; new option 8 updates the scripts alone. Never touches the installers, the stick's settings or the answer file, refuses a release with a script that does not parse, and keeps the replaced files in a hidden `.previous-version` folder.
- **Per-stick settings** in `System\CPS-Local.ps1`, edited through menu option 6. Holds the admin password and (for a private repository) the GitHub token. Never committed, never replaced by an update, copied along with the stick.
- First-run prompt for the admin password on a stick with no settings yet.
- Kit version shown at the top of the menu.
- Release packaging, CI checks in Windows PowerShell 5.1, secret scanning, and a pre-commit hook.

### Changed
- The admin password is no longer written into `CPS-Config.ps1` or `CPS-Tasks.ps1`. If a stick has none set, creating accounts on a hire laptop stops with a clear message instead of using a built-in default.
- Menu option 6 opens the stick's settings screen rather than `CPS-Config.ps1`, which is now replaced by every update.
- The answer-file hook scripts, handover notes and answer-file guide moved off the stick into the repository (`answer-file/`, `docs/`).

### Fixed
- Menu option 3 never reported failed downloads: it checked the result after recounting the software, which reset it.
