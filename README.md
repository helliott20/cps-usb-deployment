# CPS USB Deployment

An unattended Windows 11 deployment kit for CPS show laptops, run from a USB stick.

- **Builds a new CPS laptop** from bare metal: Windows installs itself from a [schneegans.de](https://schneegans.de/windows/unattend-generator/) answer file, then the kit installs the software and applies CPS settings.
- **Sets up sub-hire laptops** that arrive from hire companies, and strips CPS off them again before they go back.
- **Keeps itself up to date**: each stick pulls the latest scripts from this repository's releases, then downloads the latest installers.

Everything is Windows PowerShell 5.1 and plain `cmd`, so it runs on a stock Windows install with nothing added.

---

## Repository layout

```
usb/                          What goes on the stick, exactly as laid out there
├── Start CPS.cmd             Optional launcher for the drive root
└── CPS Unattended/
    ├── CPS MENU.cmd          The only thing anyone opens
    ├── README.md             The guide for people using the stick
    ├── Deploy-CPS.ps1        Forwarder the answer file's first-logon hook looks for
    ├── Software/             Installers land here (not in git; ~6 GB)
    └── System/               All the machinery (hidden on the stick)
        ├── VERSION           The kit version - set by tools/New-Release.ps1
        ├── CPS-Config.ps1    Default settings for every stick
        ├── CPS-AppCatalog.ps1  The apps and settings tasks - add apps here
        ├── Update-CPSKit.ps1 Self-update from GitHub releases
        └── ...
answer-file/                  The two hook scripts and the (redacted) generator URL
docs/HANDOVER.md              Design history, decisions and known issues - read this first
tools/                        Test, build, release and git-hook scripts
.github/workflows/            CI checks and the release build
```

The user guide for the stick itself is [`usb/CPS Unattended/README.md`](usb/CPS%20Unattended/README.md).

---

## How a stick stays up to date

```
CPS MENU.cmd  ->  option 3 "UPDATE this stick"
                    1. Update-CPSKit.ps1       latest release on GitHub newer than System\VERSION?
                                               -> download zip, check every script parses, install
                    2. Refresh-Installers.ps1  download any installer that has changed
              ->  option 8 "Update just the CPS scripts"  (step 1 only)
```

- Only the kit's own files are replaced. **`Software\`, `System\CPS-Local.ps1` and `autounattend.xml` are never touched.**
- No internet or no GitHub: it says so and carries on with what's on the stick.
- Sticks are made by copying a working stick. Everything (scripts, version, settings) lives on the stick, so copies work immediately and update independently.

### Settings and secrets

| File | Holds | In git? | Changed by |
|---|---|---|---|
| `System/CPS-Config.ps1` | Defaults for every stick, documented inline | Yes | Editing it here and releasing |
| `System/CPS-Local.ps1` | This stick's admin password, GitHub token, Wi-Fi networks, and any overrides | **Never** | Menu option 6 on the stick (a settings window) |

The admin password and the Wi-Fi passwords must never be committed. Three things guard that: `.gitignore`, `tools/Test-Kit.ps1` (runs in CI on every push and fails on anything that looks like a secret), and an optional pre-commit hook:

```powershell
powershell -ExecutionPolicy Bypass -File tools\Install-Hooks.ps1
```

### Private repository?

If this repository is private, each stick needs a token to download releases:

1. GitHub → **Settings → Developer settings → Fine-grained personal access tokens → Generate new token**
2. Repository access: **only this repository**. Permissions: **Contents → Read-only**. Nothing else.
3. On a stick: **CPS MENU.cmd → 6 → 2**, paste it. Copies made from that stick inherit it.

When the token expires, updates stop with "GitHub rejected the token". Make a new one and repeat step 3 on the master stick, then re-copy (or set it on each stick).

A public repository needs no token.

---

## Making a change

1. Edit the files under `usb/` (or `answer-file/`). Add a line under `## [Unreleased]` in [`CHANGELOG.md`](CHANGELOG.md).
2. Run the checks (Windows PowerShell):
   ```powershell
   powershell -ExecutionPolicy Bypass -File tools\Test-Kit.ps1
   ```
3. Commit and push to `main` (or open a pull request). The **Check** workflow runs the same tests in Windows PowerShell 5.1.

To try unreleased changes on a test stick, choose **Latest test version (main branch)** on the **Builds and updates** tab of option 6 and run option 8. It installs whatever is on `main`. Switch it back to **Released versions** to return to releases.

**Adding an app:** copy a block in `usb/CPS Unattended/System/CPS-AppCatalog.ps1` - the picker builds itself from that list. Details in the stick guide.

**Changing the answer-file hooks:** edit `answer-file/scripts/`, then follow [`answer-file/Regenerate the answer file.md`](answer-file/Regenerate%20the%20answer%20file.md). Remember a stick only picks up hook changes when its `autounattend.xml` is regenerated - a release does not change it.

## Releasing

```powershell
powershell -ExecutionPolicy Bypass -File tools\New-Release.ps1 -Version 1.1.0
git push --follow-tags
```

`New-Release.ps1` sets `System\VERSION`, dates the changelog section, runs the checks, commits and tags. Pushing the tag runs the **Release** workflow, which builds `CPS-Unattended-1.1.0.zip` and publishes it. Every stick picks it up the next time someone runs option 3 or 8.

**No PC with git to hand?** Once `System\VERSION` and `CHANGELOG.md` on `main` say the new version, go to **Actions → Release → Run workflow** on GitHub and enter the version (e.g. `1.1.0`). It runs the same checks, creates the tag and publishes the release.

Versions follow `MAJOR.MINOR.PATCH`: patch for fixes, minor for additions, major when people using the stick have to do something differently (for example, regenerate the answer file).

---

## Making a stick from scratch

1. Put Windows 11 install media on the stick (Media Creation Tool or Rufus).
2. Download `CPS-Unattended-x.y.z.zip` from the latest [release](../../releases/latest) and unzip it onto the root of the stick. **If the stick already has a `CPS Unattended` folder, copy into it - never replace it**, or the installers in `Software\` are lost.
3. Put `autounattend.xml` at the root of the stick (generate it as described in `answer-file/`).
4. Open `CPS Unattended\CPS MENU.cmd`. The first time, a settings window opens: set the admin password on the **Passwords** tab and add the Wi-Fi networks on the **Wi-Fi networks** tab, then **Save**. (Option 6 opens the same window later.) Then choose **3** to fill the stick.
5. Choose **4** to check the stick is ready.

Or just copy a stick that is already working, with **View → Show → Hidden items** turned on.

---

## Licence

Proprietary - see [LICENSE](LICENSE). Internal tooling for CPS.
