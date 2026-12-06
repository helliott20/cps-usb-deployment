# Changelog

All notable changes to the CPS USB deployment kit.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the kit uses [semantic versioning](https://semver.org/).

Add each change under **Unreleased** as you make it. `tools/New-Release.ps1` turns that section into the next version.

## [Unreleased]

### Added
- **Reset a CPS laptop for the next job** (menu option R). Clears the last job's files from the CPS and Client accounts, the recordings (after confirmation), the recycle bin, temp files and recent-file lists, then puts the CPS wallpaper, power, OBS, folder, firewall and AI settings back. Never signs out of Office, Dropbox or Chrome, and never touches Dropbox or OneDrive folders or anything behind a junction.

## [1.0.0] - 2026-12-06

First version from this repository. The kit itself is the August 2026 version described in `docs/HANDOVER.md`.

### Added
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
