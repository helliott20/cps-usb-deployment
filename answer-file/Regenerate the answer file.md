# Regenerating the answer file

**Covers two changes at once:** automatic disk partitioning, and the updated hook scripts (Chrome as default browser, plus corrected on-screen instructions after the folder restructure).

**What this changes:**
1. At the moment Windows Setup stops and asks you where to install. After this, it wipes the internal drive and installs itself with no questions.
2. The embedded hook scripts are currently the 6 August versions. Until you do this, a fresh build will **not** install Chrome during setup and will **not** set it as the default browser, and the "USB not found" message still points at a file that now lives in a hidden folder.

**This is no longer optional.** Step 8 is the part that picks up the script changes - do not skip it.

**Time:** about ten minutes at a computer, plus one test build.

Written 10 August 2026.

---

## Before you start

Two things worth knowing, because they are the parts that bite.

**This wipes a disk.** It is meant to — but the whole risk sits in *which* disk. Your USB stick is both the Windows installer and the carrier for 6.3 GB of software. On most laptops the internal drive is disk 0 and the USB is disk 1, but that is not guaranteed. If a machine numbers them the other way round, Setup wipes your deployment stick.

Step 6 below is the mitigation, and it is not optional. It makes Setup **halt** rather than wipe if the target does not look like an internal drive.

**Your Windows edition setting is about to disappear.** `Firmware` — "use the product key stored in BIOS/UEFI" — only exists on the interactive branch you are leaving. The automatic branch has a different setting that has no firmware option, so you have to name the edition. Step 5 covers it. OEM activation still works afterwards.

---

## Steps

### 1. Open your existing settings

Copy the URL from the comment on **line 3** of your current `autounattend.xml` and paste it into your browser. If you do not have that file, use `settings-url.redacted.txt` in this folder instead, and type the admin password and the Wi-Fi key back in where it says `CHANGE_ME` before downloading.

It is about 19,000 characters long — that is normal. It restores every setting you have already chosen, so you are only changing the partitioning.

Never commit the downloaded `autounattend.xml` to the repository - it contains the password and the Wi-Fi key.

### 2. Find the "Windows PE stage" row

Scroll to **Windows PE stage:**. This is where partitioning now lives — it used to be its own section, and the page will tell you it was recently moved.

You are currently on the first of three options:

- [x] Run the Windows PE stage interactively  ← currently selected
- [ ] Generate a .cmd script to handle the Windows PE stage:
- [ ] Provide your own .cmd script to handle the Windows PE stage:

### 3. Select "Generate a .cmd script to handle the Windows PE stage:"

Several new sub-sections appear underneath. Work through them in order.

### 4. Under "Partitioning and formatting", choose the first option

> **Let Windows Setup wipe, partition and format your hard drive using these settings:**

Then set:

| Setting | Value | Why |
|---|---|---|
| **Select target disk** | `0` | The default. Step 6 is what makes this safe. |
| **Choose partition layout** | **Automatic** | Detects BIOS vs UEFI and picks MBR or GPT. Your laptops are UEFI, so this resolves to GPT — but Automatic survives an odd machine. |
| **Configure system partition** | `300` MB | The default, and correct for an EFI System Partition. No reason to change it. |
| **Choose how to install Windows RE** | **Install on recovery partition**, `1000` MB | Keeps reset and startup repair working on site without a USB. |

### 5. Under "Windows image to install", pick the edition

This is the group that replaces your old `Firmware` setting.

Choose **Select image for this edition:** and set the dropdown to **Pro**.

Your fleet is Windows 11 Pro (see `HANDOVER.md`), and the edition has to match the firmware key for OEM activation to work.

Do **not** pick "Select image interactively" — that reintroduces a prompt, which defeats the point.

### 6. "Verify disk numbers" — do not skip this

This is the section that stops Setup wiping your USB stick.

Choose **Make these assertions about the target disk:** and tick:

- [x] **Assert that the target disk reports its media type as *Fixed hard disk*** — a USB stick reports *Removable*, so this alone rules it out
- [x] **Assert that the target disk is connected to a SATA, SCSI, SAS or NVMe controller** — a USB stick is on a USB controller
- [x] **Assert that the target disk has a capacity between `60` and `8000` GiB**

**Leave "Assert that there are no partitions on the target disk" UNTICKED.** Every rebuild and every sub-hire laptop arrives with existing partitions, so ticking it would halt every single build.

On the capacity range: the page defaults to 100–4000 GiB. Widen it to **60–8000**. A 128 GB laptop reports about 119 GiB and would fail a minimum of 100; 8000 leaves room for anything large.

If the assertions fail, Setup stops with:

> Disk assertion failed. Windows Setup will halt to avoid potential data loss.

That is the behaviour you want. A halted build is a five-minute problem. A wiped USB stick is a rebuilt kit.

### 7. Leave the checkboxes alone

In the same "Generate a .cmd script" branch there are extra checkboxes. For your first build:

| Checkbox | Set to | Why |
|---|---|---|
| Pause before disk is partitioned and formatted | **unticked** | You chose fully automatic. Tick it temporarily if you ever want to eyeball the disk choice on a new laptop model. |
| Pause before Windows Setup reboots | **unticked** | Same reason. |
| Disable Windows Defender | **unticked** | Leave Defender alone. |
| Disable 8.3 file names | **unticked** | Some older AV software still expects them. |
| Apply Windows image in compact mode | **unticked** | Saves disk but slower, and these are not small drives. |
| Skip integrity check when applying image | your call | Ticking it drops `/CheckIntegrity /Verify` and speeds imaging up. Reasonable on a known-good USB. |

### 8. Check nothing else moved

Before downloading, scroll up and confirm these survived the URL restore:

- **Scripts → System scripts** — **replace the contents entirely** with `answer-file/scripts/1 - System script.ps1` (from the repository). Type **ps1**. This is the version that installs Chrome and sets it as the default browser; the one restored from your saved URL is the old one.
- **Scripts → FirstLogon scripts** — **replace the contents entirely** with `answer-file/scripts/2 - FirstLogon script.ps1`. Type **ps1**.
- Accounts still show `CPS` (Administrators) and `Client` (Users)
- Wi-Fi still shows `CPS Wi-Fi Network` (only one network fits here; any others go on the stick with menu option 6, and the System script adds them during Setup)

Paste both from `answer-file/scripts/` in the repository — file 1 into System scripts, file 2 into FirstLogon scripts.

### 9. Download and place it

Click **Download answer file**. It saves as `autounattend.xml`.

Put it at the **root of the USB stick** — the same level as `sources\`, `boot\` and `efi\`. Not inside the CPS folder. Windows Setup does not look anywhere else.

Overwrite the existing one.

### 9b. Update the kit's template

So new sticks get the new answer file too, make the password-free template from it and commit it:

```
powershell -ExecutionPolicy Bypass -File tools\New-AnswerTemplate.ps1 -Path E:\autounattend.xml
powershell -ExecutionPolicy Bypass -File tools\Test-Kit.ps1
git add "usb/CPS Unattended/System/autounattend.template.xml"
```

### 10. Verify before you trust it

Run `CPS MENU.cmd` → option **4** from the USB. It checks the answer file is at the drive root and still contains the deployment hook.

Then keep the old file. Rename the current `autounattend.xml` on the USB to `autounattend-OLD-interactive.xml` before copying the new one over, so you can fall back in thirty seconds if the first build misbehaves.

---

## Test it properly

**Test on a laptop you are willing to lose the contents of.** The first build with this change is the one that finds out whether disk 0 is what you think it is.

Watch for:

1. Setup does not ask about partitions
2. It installs to the internal drive, not the USB
3. After first logon, the CPS deployment runs as normal
4. `C:\CPS\Logs\CPS-FirstLogon.log` exists and looks sane
5. Windows activates (Settings → System → Activation) — this confirms the Pro edition matched the firmware key
6. **Chrome is installed and is the default browser on BOTH the CPS and Client accounts.** Check Settings → Apps → Default apps on each. If Chrome is installed but Edge is still default, the System script did not get pasted in at step 8 — check `C:\Windows\Setup\Scripts\CPS-System.log` for the Chrome and DISM lines.

If Setup halts with the disk assertion message, that is the safety net working. Check which disk is which by pressing **Shift+F10** at the Setup screen and running `diskpart` then `list disk`, then set the target disk number accordingly.

---

## Updating the handover afterwards

Once this is working, edit `docs/HANDOVER.md`:

- Note that the answer file now partitions automatically, targets disk 0, and asserts on media type and controller
- Refresh `settings-url.redacted.txt` — regenerating produces a **new** URL that includes the partitioning settings, so the copy in this folder will be out of date the moment you download. Copy the new URL from line 3 of the new `autounattend.xml`, and replace the value after `AccountPassword0=` and inside `keyMaterial%3E...%3C` with `CHANGE_ME` before committing. `tools/Test-Kit.ps1` refuses the commit in CI if you forget.

That last point matters. The URL in `settings-url.redacted.txt` is a snapshot from before this change.
