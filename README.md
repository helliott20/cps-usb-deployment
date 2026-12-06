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
├── Make a CPS stick.cmd      Makes a new stick from start to finish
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
        ├── New-CPSStick.ps1  Makes a new stick (behind Make a CPS stick.cmd and option 9)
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
- New sticks are made with **Make a CPS stick.cmd** (or menu option 9), which copies a working stick's settings, answer file and installers. Everything (scripts, version, settings) lives on the stick, so copies work immediately and update independently.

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

**The answer-file template.** `usb/CPS Unattended/System/autounattend.template.xml` is the real answer file with the admin password and Wi-Fi key replaced by `@@CPS_...@@` placeholders, so it can be public and ship with every release. Make or remake it from a real file with `tools\New-AnswerTemplate.ps1 -Path E:\autounattend.xml` (it refuses if any secret is left), run `tools\Test-Kit.ps1`, and commit it. `Make a CPS stick.cmd` also saves one to the Desktop whenever it copies a real answer file and the kit has no template yet.

**Changing the answer-file hooks:** edit `answer-file/scripts/`, then follow [`answer-file/Regenerate the answer file.md`](answer-file/Regenerate%20the%20answer%20file.md). Remember a stick only picks up hook changes when its `autounattend.xml` is regenerated - a release does not change it.

## Releasing

On GitHub: **Actions → Release → Run workflow → Run workflow.** That's all.

There is no version to type. The workflow looks at what changed since the last release and picks the next number itself, writes it into `System\VERSION`, turns the `## [Unreleased]` notes in `CHANGELOG.md` into that version's section, runs the checks, commits and tags it, and publishes `CPS-Unattended-x.y.z.zip`. Every stick picks it up the next time someone runs option 3 or 8.

How it picks the number:

| Change | When | Example |
|---|---|---|
| **major** | "BREAKING" appears in the changelog notes or a commit message - something people using the stick must do differently | 1.4.2 → 2.0.0 |
| **minor** | the notes have an `### Added` section, or a commit starts with Add / feat / New | 1.4.2 → 1.5.0 |
| **patch** | anything else - fixes and small changes | 1.4.2 → 1.4.3 |

The **Change** dropdown on the Run workflow form overrides it if you want a specific kind of bump. To preview the number without releasing: `pwsh tools/Prepare-Release.ps1 -DryRun`.

Prefer the command line? `tools\New-Release.ps1 -Version x.y.z` then `git push --follow-tags` does the same from your PC.

Versions follow `MAJOR.MINOR.PATCH`: patch for fixes, minor for additions, major when people using the stick have to do something differently (for example, regenerate the answer file).

---

## Making a stick from scratch

**The easy way:** plug a 32 GB or bigger USB stick into a Windows PC and run **`Make a CPS stick.cmd`**:

- **From a working CPS stick** (or choose **option 9** in its menu): the new stick gets that stick's settings (admin password, Wi-Fi networks, token), its `autounattend.xml` and its installers, so nothing has to be typed or downloaded twice.
- **With no stick to hand:** download `CPS-Unattended-x.y.z.zip` from the latest [release](../../releases/latest), unzip it anywhere on the PC and run `Make a CPS stick.cmd` from there. It opens the settings window for the admin password and Wi-Fi networks, and makes `autounattend.xml` from the kit's password-free template (see below).

It then:

1. Lists the USB disks. The PC's own drives, the stick it is running from, sticks under 32 GB and disks over 256 GB (backup drives) are never offered. Nothing is wiped until you type **ERASE**, and it re-checks it is the same stick just before.
2. If the stick **already has the Windows installer**, offers to keep it and only add or update the CPS files (the default - nothing is deleted).
3. Otherwise writes Windows 11 from an ISO on the PC (Downloads, Desktop, Documents, or next to the kit) or, if there is none, downloads it from Microsoft into Downloads (via [Fido](https://github.com/pbatard/Fido); if Microsoft refuses a scripted download, it opens Microsoft's download page and picks the ISO up from Downloads).
4. Copies the CPS kit, then updates it to the latest release.
5. Copies the settings and answer file (from the stick it runs from, from the stick being wiped, or from another CPS stick plugged in). With no answer file to copy, it fills in `System\autounattend.template.xml` with the new stick's admin password and the Wi-Fi key of the network the template names; with no template yet, it looks for one saved on the PC (Downloads, Desktop, Documents) or asks.
6. Copies the installers across if the source stick has them, then runs **option 3** and the **option 4** check.

A wiped stick gets two partitions: **CPS-BOOT** (2 GB, FAT32), which starts the Windows installer on any UEFI PC with Secure Boot on, and **CPS** (NTFS, the rest), which holds the full Windows installer, the kit, the installers and `autounattend.xml`. NTFS because `install.wim` and some installers are over FAT32's 4 GB limit; the answer file's Windows PE script finds `sources\install.wim` on any drive letter. A File Explorer copy of a stick does not include the boot partition, so make copies with the script.

**By hand,** if you need to: put Windows 11 install media on the stick (Media Creation Tool or Rufus), unzip the release onto its root (**copy into an existing `CPS Unattended` folder, never replace it**, or the installers in `Software\` are lost), put `autounattend.xml` at the root, open `CPS MENU.cmd` (the first time, a settings window asks for the admin password and Wi-Fi networks), then choose **3** and **4**.

---

## Licence

Proprietary - see [LICENSE](LICENSE). Internal tooling for CPS.
