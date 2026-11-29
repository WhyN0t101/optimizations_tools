# FocusedTweaks: the full walkthrough

FocusedTweaks removes Windows bloat and tunes the system for performance, smoothness and privacy. The README is the short version; `docs/OPTIONS.md` in the repository lists every option (the release zip does not hold it; `-ListOptions` prints the same list).

Do sections 1 to 7 in order; sections 8 to 11 are for when you need them. Everything runs in **Windows PowerShell 5.1** (not cmd; PowerShell 7 works too) from the folder you unzipped, so start local files with `.\`. The script asks for administrator rights itself.

> **Read first**
> - The performance profiles weaken security: Spectre and Meltdown mitigations, core isolation and UAC go off (section 4).
> - `-Revert` undoes most changes, not all: removed apps, installed packages and deleted files stay gone (section 9).
> - Always do a dry run first, and take a backup or snapshot if you can (section 6).
> - Do not run it on a work or school PC, and use `laptop.json` on a laptop (section 4).

## 1. Before you start

| Check | Why |
|---|---|
| Windows 10 2004 or later, or Windows 11 | Older builds are untested. On Windows 10 security updates come only through ESU (Extended Security Updates); `PauseUpdates` and `SecurityUpdatesOnly` delay those too. |
| A PC you manage yourself | A PC joined to a domain or Entra ID, enrolled in MDM or under domain Group Policy is refused: its policies fight these changes. `-AllowManaged` runs anyway and can break company policy, VPN or compliance. |
| No restart pending, Windows Update idle | Restart first and let updates finish. Windows can undo values changed while it installs. |
| System Protection on for C: (optional) | The script makes a restore point (a rollback of system settings, not your files) first. Fresh Windows 11 installs often have it off; turn it on or add `-Enable EnableSystemRestore`. Without it the script asks before going on (type `YES`; `-SkipRestorePoint` leaves the restore point out, so avoid it on a first run). `-Revert` works either way. |
| Sign out of OneDrive if you want it gone | `RemoveOneDrive` keeps OneDrive while an account is signed in. |
| Tamper Protection off (Windows Security, Virus and threat protection settings) | It may ignore the quiet Defender settings. Asked only when `DefenderQuiet` (on by default) or `-Defender Disable` is in the run, and not with `-Force`. The script opens the page and waits (Enter checks again, three tries); type `SKIP` to go on anyway. |
| Other antivirus or endpoint software | It may flag the TrustedInstaller step the script uses for protected values. `-NoTrustedInstaller` avoids the step; what needs it is left out and shown as `MISMATCH`. |
| Time and internet | Removal and winget installs can take a while; the NVIDIA driver and PresentMon are downloads. |

## 2. Download and verify

1. From the repository's Releases page, download `FocusedTweaks.zip` and `FocusedTweaks.ps1.sha256`. Unzip the zip, for example to `C:\Tools\FocusedTweaks`, and put the `.sha256` file in the same folder.
2. Open **Windows PowerShell** in that folder (in Explorer, type `powershell` in the address bar) and compare the hashes:

```powershell
(Get-FileHash .\FocusedTweaks.ps1).Hash
```

```powershell
Get-Content .\FocusedTweaks.ps1.sha256
```

   Case does not matter, and the `.sha256` file adds the file name after the hash. A match detects a damaged download only, not tampering. With the GitHub CLI you can also prove the release workflow built it (newer releases only):

```powershell
gh attestation verify .\FocusedTweaks.ps1 --repo WhyN0t101/optimizations_tools
```

3. Allow scripts for this window only (repeat in every new window):

```powershell
Set-ExecutionPolicy -Scope Process Bypass
```

## 3. Measure first (optional, recommended on a desktop)

Measure before, so you can see what changed. System benchmark:

```powershell
.\tools\Measure-Performance.ps1 -BenchmarkBaseline before
```

Game frame times with PresentMon (average FPS, lows, stutters). Start the game and go to a scene you can repeat (a built-in benchmark is best). Replace the process name (Task Manager, Details tab) and pick a label:

```powershell
.\tools\Measure-Performance.ps1 -FrameProcess Cyberpunk2077.exe -FrameLabel 1440p-high
```

The first seconds are warm-up and not counted; it refuses to run in a virtual machine. Use the same scene, settings and label later.

## 4. Choose the settings

### 4.1 Profiles

| Machine | Profile | What it means |
|---|---|---|
| Gaming or work desktop, maximum performance | `profiles\desktop-max.json` | The defaults (4.2) plus the Best power mode. |
| Gaming desktop | `profiles\gaming.json` | The desktop defaults with the Best power mode, plus lower network latency (`TcpLatency`), no device wake-ups (`DeviceWakeOff`) and no lock screen (`LockScreenOff`). |
| Laptop | `profiles\laptop.json` | Keeps mitigations, core isolation, UAC, Windows Hello, the power mode and Windows Update (no pause); skips the timer service; trims Lenovo and Intel helper services (`VendorServices` never touches thermal, power, Fn key, audio or display services). On any battery PC the script also skips the custom power plan unless `-ForcePowerPlanOnLaptop`. For a laptop NVIDIA GPU add `-NvidiaDownload -NvidiaNotebook`. |
| Privacy first | `profiles\privacy.json` | Keeps UAC, mitigations, core isolation, Windows Update, driver updates and the Defender and update tasks; Defender stays on with cloud sample submission off. Adds `NoRecentDocsHistory`; no custom power plan. |
| Gaming with Vanguard, the Store and Xbox | `profiles\my-gaming.json` | The `gaming.json` choices except `TcpLatency`, with stronger service changes: **`ServiceMode Delete` and `SvcAggressive`**. Services and tasks are deleted, not disabled (exported first; `-Revert` restores them), and push notifications, data usage and AutoPlay stop. Also turns on `DisableHibernate` and `NvidiaReBar`, and keeps core isolation, Delivery Optimization and the Xbox Game Save task. |

No profile was tested against any anti-cheat. If a launcher complains after a run, `-Revert -Only <Option>` undoes the likely cause.

### 4.2 What the defaults do

The defaults (and `desktop-max.json`) aim at maximum performance and less bloat:

- **Security trade-offs:** Spectre and Meltdown mitigations off, core isolation off, UAC off. Defender stays on by default (`-Defender Keep`); `DefenderQuiet` only turns off cloud reporting and sample submission, and `-Defender Disable` turns real-time protection off (only if another product protects you).
- **Performance:** a tuned High Performance plan, the 0.5 ms timer service (Windows 11, no battery), GPU scheduling, power saving off.
- **Removal and privacy:** consumer apps, Quick Assist, OneDrive and legacy features removed; Copilot and Windows AI off; Edge kept out of the background; telemetry off and blocked; about 50 background services disabled.
- **Scheduled tasks:** deleted, except time sync, SSD retrim, TPM, BitLocker, Defender, System Restore, certificate and browser update tasks, which are never deleted. Keep one more with `-TaskKeep`.
- **Startup:** entries cleared (see 4.4).
- **Updates:** paused with automatic checks off for `-PauseDays` (365); see section 8.

Every option and its default: `-ListOptions`. Whether `-Revert` undoes each one: `docs/OPTIONS.md` in the repository.

### 4.3 Going further than the defaults

These are off because each costs something you might use. Add the ones you accept with `-Enable`, or put them in your own profile:

| Option | What you give up |
|---|---|
| `SvcAggressive` | Notifications, the data usage page, AutoPlay, and scanners or camera import through WIA |
| `RemoveEdge` | The Edge browser (WebView2 stays). Only where Windows allows it (device region in the EEA) and only when another browser is the default |
| `-ServiceMode Delete` | Services are deleted instead of disabled; a Windows update may register one again |
| `DisableHibernate` | Hibernation and Fast Startup |
| `MpoOff` | Can fix flicker; can break some HDR setups |
| `DeviceWakeOff` | Keyboard and mouse no longer wake the PC |
| `HypervisorFeatures` | WSL 2, Hyper-V, Windows Sandbox |
| `NvidiaReBar` | Resizable BAR forced for every game: helps some, slows others |
| `WriteCacheFlushOff` | A power cut can lose data |
| `NvmeNativeDriver` | Experimental (Windows 11 24H2 or later): disk tools and BitLocker may misbehave |

Undo them with `-Revert -Only <Option>`, except `NvidiaReBar` (only a full `-Revert` undoes it) and `-ServiceMode Delete` (use a service option such as `SvcBackground`, or a full `-Revert`). `RemoveEdge`: reinstall with winget. More options are off by default and listed in `-ListOptions` (Bluetooth, printing and radio services, right click menu cleanups, `ReservedStorageOff`, `BlockFeatureUpgrades` and others).

### 4.4 Startup entries

List the names (this changes nothing), then keep the ones you want:

```powershell
.\FocusedTweaks.ps1 -StartupReview
```

```powershell
.\FocusedTweaks.ps1 -StartupKeep Steam,Discord
```

### 4.5 A profile of your own

Copy `profiles\desktop-max.json` to `my-pc.json` and edit it, for example:

```json
{
  "Enable": ["SvcAggressive", "DisableHibernate"],
  "Skip": ["RemoveOneDrive"],
  "ServiceMode": "Delete",
  "StartupKeep": ["Steam", "Discord"],
  "TaskMode": "Delete",
  "Defender": "Keep",
  "PowerProfile": "High",
  "PowerMode": "Best",
  "PauseDays": 365
}
```

`profiles\example.json` shows the format. Accepted keys: `Enable`, `Skip`, `Only`, `SkipRegGroup`, `TaskKeep`, `StartupKeep`, `TaskMode`, `ServiceMode`, `Defender`, `PowerProfile`, `PowerMode`, `PauseDays`. Any other name is refused (exit code 5). Anything on the command line wins over the profile.

## 5. NVIDIA driver (optional, NVIDIA GPUs only)

The script can install a stripped NVIDIA driver in the same run (no NVIDIA App, telemetry or HD Audio unless you ask). Without an NVIDIA GPU the step is skipped with a warning.

| Parameter | Effect |
|---|---|
| `-NvidiaDownload` | Download the newest WHQL desktop driver NVIDIA lists |
| `-NvidiaVersion 576.80` | A specific version (also starts the download by itself) |
| `-NvidiaInstaller C:\path\driver.exe` | Use your own download; it must carry a valid NVIDIA Corporation signature |
| `-NvidiaNotebook` | The notebook driver (laptop GPUs) |
| `-NvidiaApp` | Also install the NVIDIA App (GeForce Experience when `-NvidiaVersion` names a driver before 566.36) |
| `-NvidiaHdAudio` | Also install HD Audio: **needed for sound through HDMI or DisplayPort** (monitor or TV speakers) |
| `-NvidiaNoClean` | Keep your current NVIDIA settings (the default clean install resets them) |

In order: winget installs 7-Zip and, on NVIDIA PCs, NVIDIA Profile Inspector (both in `Packages`, with the runtimes and Firefox); the installer's signature is checked; the driver is installed silently; telemetry files are removed and NVIDIA's update and telemetry tasks are disabled (`NvidiaTelemetryStrip`; the files come back only by reinstalling the driver, the tasks with `-Revert`); then a low latency profile is imported (`NvidiaProfile`; `-Revert` restores your previous settings). DDU (a driver cleaner) is not included: if the old driver is broken, clean it with DDU in Safe Mode first. Restart before gaming.

## 6. Dry run, then the real run

A dry run prints every change and changes nothing on the system (no questions, no restore point, no driver download; it still creates the state folder and its log):

```powershell
.\FocusedTweaks.ps1 -ProfilePath .\profiles\desktop-max.json -NvidiaDownload -DryRun
```

Drop what you do not want with `-Skip`, then run it for real:

```powershell
.\FocusedTweaks.ps1 -ProfilePath .\profiles\desktop-max.json -NvidiaDownload
```

In order you see: the plan (what each security trade-off weakens), the pre flight checks with a reason for each warning, one question (type `YES`, in capitals), the restore point (a second `YES` question if it fails), the Tamper Protection wait if it applies (section 1), then each step with `Completed` or `Failed`. The run ends with the health check and `Finished without errors` or the number of failures. `-Force` skips every question and the Tamper wait: not on a first run.

**Restart Windows** when it is done. Services, policies, mitigations and the power plan fully apply only after that.

Everything goes to `C:\ProgramData\FocusedTweaks` (administrators only): `run-<time>.log`, `journal.jsonl` (every change with its option, value before and after, and OK, MISMATCH or FAILED), `state.json` (what `-Revert` needs; the version before it is `state.json.bak`) and the benchmark and frame-time results. Keep this folder: `-Revert` needs it. A custom `-StateDir` must be passed again with later runs. Running the script again keeps the baseline of the first run, so `-Revert` still goes back to before your first run.

## 7. After the restart

```powershell
.\FocusedTweaks.ps1 -HealthCheck
```

PASS is fine, INFO is a note, WARN says what differs, FAIL means a check failed (for example a service you asked to keep is disabled) and the exit code is 1: undo that option (section 9).

Measure again with the same label as before:

```powershell
.\tools\Measure-Performance.ps1 -BenchmarkBaseline before
```

```powershell
.\tools\Measure-Performance.ps1 -FrameProcess Cyberpunk2077.exe -FrameLabel 1440p-high
```

The second run of each prints a before and after table ("within noise" when the ranges overlap).

## 8. After a Windows update

Big updates set values back and reinstall removed apps. `-HealthCheck` says when an update installed after your run. Preview, then apply:

```powershell
.\FocusedTweaks.ps1 -Reapply -DryRun
```

```powershell
.\FocusedTweaks.ps1 -Reapply
```

It puts back only what drifted, using the options of your last run (so `-Only` does not apply; leave some out with `-Skip`). It never touches startup entries, Start pins, shortcuts or software you installed since. A real run refuses (exit code 3) while a restart is pending or an update is installing: restart, let Windows finish, run again. It does remove again an app, OneDrive or Edge that the first run removed and that is back, because it cannot tell whether Windows or you reinstalled it: if you did, add `-Skip Debloat` (or `RemoveOneDrive`, `RemoveEdge`). The `ReapplyTask` option registers a task that runs `-Reapply` ten minutes after you sign in.

**A new NVIDIA driver.** Install only the driver and the profile again:

```powershell
.\FocusedTweaks.ps1 -Only NvidiaProfile,NvidiaTelemetryStrip -NvidiaDownload
```

`-Only` leaves `Packages` off, so 7-Zip must already be installed. `-Reapply` never reinstalls a driver.

**Updates.** With the defaults, updates are paused for `-PauseDays` (365); a one-off task then removes the automatic check block, or `-Revert` does it earlier. `SecurityUpdatesOnly` never expires: it stays until `-Revert` (or never apply it: `-Skip SecurityUpdatesOnly`). Checking by hand still works, and Defender definitions keep arriving.

**A deleted scheduled task** comes back with:

```powershell
.\FocusedTweaks.ps1 -RestoreTask '\Microsoft\Windows\Application Experience\*'
```

## 9. Undoing

| Command | Undoes |
|---|---|
| `.\FocusedTweaks.ps1 -Revert -Only SvcBackground` | Only those options (comma list), from the journal. A value another option also set is kept and named. |
| `.\FocusedTweaks.ps1 -Revert` | Everything the journal recorded, back to the state before your first run, then a revert check. |
| `.\FocusedTweaks.ps1 -RestoreTask '<path wildcard>'` | Only those deleted or disabled tasks. |

Restart after a revert.

**Not undone by `-Revert`:** removed apps (`Debloat`), Quick Assist and Edge (reinstall them); OneDrive (the policy is undone, the program comes back with `winget install Microsoft.OneDrive`); installed packages (`Packages`, `ToolPackages`); deleted temp files, update cache and superseded update files; the Connected Devices Platform cache; the fault tolerant heap reset; the NVIDIA telemetry strip files (reinstall the driver); System Protection, if the script turned it on. After a full `-Revert` without failures the state and journal are archived as `state.reverted-<time>.json` and `journal.reverted-<time>.jsonl`. The restore point from the start of the run is the last resort.

## 10. When something goes wrong

| Message | What to do |
|---|---|
| `Refused by the pre flight check(s) Managed` | The PC is managed by an organisation. Use a PC you manage, or `-AllowManaged` if you accept the conflicts. |
| `A restart is pending` / `Windows servicing is installing something right now` | Restart, wait for Windows Update, run again. `-Reapply` refuses (exit code 3) until then. |
| `Restore point NOT created` | System Protection is off. Turn it on, answer `YES`, or use `-Enable EnableSystemRestore`. |
| `winget not found in this session` | Update App Installer from the Microsoft Store, open a new elevated window. |
| `OneDrive kept: an account is signed in` | Unlink OneDrive (Settings, Account, Unlink this PC) and run again, or skip `RemoveOneDrive`. |
| `Edge kept: ...` | Set another browser as default; Windows does not allow removal outside the EEA. |
| `MISMATCH` in the journal or the run log | A value did not hold: Windows or security software protected it. Expected with `-NoTrustedInstaller`; run again without it to make those changes. The switch is not saved, so repeat your choice on `-Reapply` and `-Revert`. |
| `The saved state ... cannot be read` (exit code 4) | Nothing was changed. Neither `state.json` nor `state.json.bak` could be read; the message names the folder and each file's problem. Keep the folder. |
| Something broke after the run | `-HealthCheck` names it; `-Revert -Only <Option>` undoes that option. |

Exit codes: 0 ok, 1 failures or a failed health check, 2 cancelled, 3 refused (also `-Json` without administrator rights), 4 state unreadable, 5 invalid options. For unattended use add `-Json -Force` from an elevated window (without `-Force` a real run exits with 2); the console prints one JSON result object. `-SkipCheck <name>` skips one pre flight check, for example `-SkipCheck PendingReboot`; the refusal names the checks.

## 11. Tools

In `tools\`, read only: `Explain-Processes.ps1` (Keep, Manual or Remove advice per process) and `Test-Mouse.ps1` (pointer settings, real polling rate). `ToolPackages` (on; `-Skip ToolPackages` switches it off) installs CPU-Z (hardware details), WizTree (disk usage) and Autoruns (startup entries). For temperatures and throttling use HWiNFO (`winget install -e --id REALiX.HWiNFO`).
