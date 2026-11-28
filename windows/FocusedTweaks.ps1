#Requires -Version 5.1
<#
.SYNOPSIS
    Focused Windows 10/11 tweak script derived from MIT licensed projects, credited in NOTICE.md. Development build; releases carry their tag here.

.DESCRIPTION
    A stripped down set of tweaks, with every risky item exposed as a
    named option. Defaults aim for maximum performance with Windows still usable: things are removed or left
    alone, never half done. Left alone by default because removing them gains nothing or costs speed: SSD
    retrim (Optimize Drives service, Defrag tasks, automatic maintenance), time sync, TPM and BitLocker tasks,
    display scaling, hide Lock, hide Sleep, hibernation, and the Bluetooth, printing and radio services.
    Machine profiles (-ProfilePath) relax the defaults, for example a laptop keeping Spectre mitigations.

    Everything that changes the registry, hosts file, services, scheduled tasks, power plan and mode,
    hibernation, memory compression, sleep study logs, account password age, optional features, the NVIDIA
    driver settings and Defender is recorded first, and the state is saved after every step, so -Revert can
    restore it even after an interrupted run.

    Not reversible by -Revert: app debloat, Quick Assist removal, software installed by winget or NVIDIA, NVIDIA
    driver files removed by the telemetry strip, the fault tolerant heap reset, the Connected Devices Platform
    cache, the temp and update cache cleanup, and System Protection once switched on.

    SpectreMeltdownOff, CoreIsolation and the TimerResolution service are on by default: they trade security
    or battery for speed. Switch them off with -Skip. The former DepOff option is gone (no speed gain, and it needed
    Secure Boot off); -Revert still restores DEP for state files from runs that used it.

    Not ported from upstream (they edit per app settings.dat hives or are cosmetic): Store and App Actions
    settings, calendar expansion, priority notification blob, terminal and console colours, Task Manager
    always on top, DDU and Safe Mode driver cleaning.

    Use -Only A,B to run just those options (for example -Only ClearStartPins,RemoveQuickAssist).
    Use -ListOptions to see every option and its default, -ListRegGroups to see the registry groups.
    Use -HealthCheck at any time (ideally after a restart) to verify the result against the options you chose;
    add -HealthCheckLaunch to also open Settings, Store, Photos, Paint and Xbox and confirm they start.
    Use -Skip Name1,Name2 to switch options off and -Enable Name1,Name2 to switch them on.

    Started without administrator rights (right click, Run with PowerShell), the script asks for elevation and runs
    again in a new elevated window with the same parameters.

    Use -ProfilePath file.json to keep a set of choices in a file (see profiles\example.json). Parameters given on
    the command line win over the profile. Starter profiles: desktop-max.json, laptop.json, privacy.json.

    Use -Revert to undo a run, or -RestoreTask <task path wildcards> to bring back only some deleted or disabled tasks.

    Unattended: -Json prints one result object and nothing else on the console (the log file still gets everything);
    a real run with -Json needs -Force, since it cannot answer questions. Exit codes: 0 ok, 1 failures (or a failed
    health check), 2 cancelled, 3 pre flight refused (also: not elevated with -Json), 4 state unreadable,
    5 invalid options (a profile that cannot be used, an unknown option name, modes that do not go together).
    tools\Explain-Processes.ps1 explains what is running and why, without changing anything.

.EXAMPLE
    .\FocusedTweaks.ps1 -ListOptions

.EXAMPLE
    .\FocusedTweaks.ps1 -ProfilePath .\profiles\laptop.json -DryRun

.EXAMPLE
    .\FocusedTweaks.ps1 -RestoreTask '\Microsoft\Windows\Application Experience\*'

.EXAMPLE
    .\FocusedTweaks.ps1 -DryRun

.EXAMPLE
    .\FocusedTweaks.ps1 -Skip Uac,RunKeys -Enable MpoOff -PauseDays 30

.EXAMPLE
    .\FocusedTweaks.ps1 -NvidiaDownload -NvidiaApp

.EXAMPLE
    .\FocusedTweaks.ps1 -HealthCheck -HealthCheckLaunch

.EXAMPLE
    .\FocusedTweaks.ps1 -Revert
#>
[CmdletBinding()]
param(
    [switch]$Revert,
    [string[]]$RestoreTask = @(),
    [switch]$DryRun,
    [switch]$Force,
    [switch]$ListOptions,
    [switch]$ListRegGroups,
    [switch]$HealthCheck,
    [switch]$HealthCheckLaunch,
    [switch]$Reapply,
    [string[]]$Skip = @(),
    [string[]]$Enable = @(),
    [string[]]$Only = @(),
    [string[]]$SkipRegGroup = @(),
    [ValidateSet('Delete', 'Disable', 'None')][string]$TaskMode = 'Delete',
    [ValidateSet('Disable', 'Delete')][string]$ServiceMode = 'Disable',
    [string[]]$TaskKeep = @(),
    [string[]]$StartupKeep = @(),
    [ValidateSet('Keep', 'Disable', 'Enable')][string]$Defender = 'Keep',
    [ValidateSet('Off', 'Medium', 'High')][string]$PowerProfile = 'High',
    [ValidateSet('Keep', 'Balanced', 'Best')][string]$PowerMode = 'Keep',
    [string]$NvidiaInstaller,
    [switch]$NvidiaDownload,
    [string]$NvidiaVersion,
    [switch]$NvidiaNotebook,
    [switch]$NvidiaApp,
    [switch]$NvidiaHdAudio,
    [switch]$NvidiaNoClean,
    [switch]$SkipRestorePoint,
    [switch]$NoTrustedInstaller,
    [switch]$ForcePowerPlanOnLaptop,
    [ValidateRange(1, 730)][int]$PauseDays = 365,
    [string]$ProfilePath,
    # Moved to tools\Measure-Performance.ps1; kept only to say so.
    [switch]$Benchmark,
    [switch]$FrameBenchmark,
    [switch]$StartupReview,
    [switch]$AllowManaged,
    [string[]]$SkipCheck = @(),
    [switch]$Json,
    [string]$StateDir = (Join-Path $env:ProgramData 'FocusedTweaks')
)

# Needs administrator rights, but a '#Requires -RunAsAdministrator' line would stop the script before any code runs, so
# right click, Run with PowerShell could never work. Instead start again elevated, with the same parameters.
# -ListOptions and -ListRegGroups only print, so they run without elevation.
if (-not ($ListOptions -or $ListRegGroups)) {
    $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        if (-not $PSCommandPath) { throw 'This script needs administrator rights. Start PowerShell as administrator and run it from a file.' }
        # An unattended caller cannot accept an elevation prompt and would never see the result of the new window.
        if ($Json) {
            ConvertTo-Json -InputObject ([ordered]@{ ExitCode = 3; Result = 'pre flight refused'; Reason = 'Administrator rights are needed. Start the -Json run from an elevated PowerShell.' })
            exit 3
        }
        $quote = { param($s) "'" + ([string]$s -replace "'", "''") + "'" }
        $forwarded = foreach ($entry in $PSBoundParameters.GetEnumerator()) {
            if ($entry.Value -is [switch]) { if ($entry.Value.IsPresent) { "-$($entry.Key)" } }
            elseif (@($entry.Value).Count -gt 0) { "-$($entry.Key) " + ((@($entry.Value) | ForEach-Object { & $quote $_ }) -join ',') }
        }
        $command = "Set-Location -LiteralPath $(& $quote $PWD.ProviderPath); & $(& $quote $PSCommandPath) $(@($forwarded) -join ' ')"
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
        Write-Host 'Administrator rights are needed. Accept the prompt to continue in an elevated window.'
        try {
            Start-Process -FilePath (Get-Process -Id $PID).Path -Verb RunAs -ErrorAction Stop `
                -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-EncodedCommand', $encoded
        }
        catch { throw "Could not start the script as administrator: $($_.Exception.Message)" }
        exit 0
    }
}

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# The run in progress, in one place: which mode it is in (dry run, reapply, after an apply), its counters and the step
# it is at. Functions read and change it here instead of each keeping a script-level variable of its own.
$Ctx = [pscustomobject]@{
    DryRun        = [bool]$DryRun
    Reapply       = $false
    DryRunCount   = 0
    PostApply     = $false
    SoftRuntime   = $false
    AppliedAt     = $null
    StopRun       = $false
    ShellDirty    = $false
    Failures      = 0
    Warnings      = 0
    TiCount       = 0
    TiSkipped     = 0       # changes left out because -NoTrustedInstaller forbids the helper they need
    JournalOption = ''      # option the current change belongs to, written into each journal line
    StepId        = 0
    StepName      = ''
    StepEvents    = [System.Collections.Generic.List[object]]::new()
}

#region Options ---------------------------------------------------------------------------
# Name = default state, description, evidence tier, source. Defaults mirror upstream unless noted. The tier says what
# backs the option's effect (docs/AUDIT.md C-3); it is information only and never decides a default:
# Measured (a measurement on real hardware), Documented (a vendor page describes the mechanism; the size of the
# effect is not measured here), Folklore (repeated without a measurement), n/a (not about speed).
$OptionInfo = [ordered]@{
    Packages              = @($true, 'winget: runtimes, Firefox, 7-Zip, and NVIDIA Profile Inspector when an NVIDIA GPU is present', 'n/a', '')
    ToolPackages          = @($true, 'winget: CPU-Z, WizTree and Autoruns. A download that fails is a warning, not a failure', 'n/a', '')
    Debloat               = @($true, 'Remove consumer apps (keep list protects Store, Xbox, Edge, Paint, Photos and more), and stop Windows Update installing the new Outlook again', 'Folklore', '')
    Registry              = @($true, '482 items in 192 groups upstream; 394 items in 145 groups run under this option, the others have their own option below', 'Folklore', '')
    Uac                   = @($true, 'Disable User Account Control (EnableLUA 0) and LUA file virtualization', 'Folklore', '')
    RunKeys               = @($true, 'Delete the startup entries in the HKCU and HKLM Run keys, except those named with -StartupKeep and Windows Security (-StartupReview lists the names)', 'Documented', 'https://learn.microsoft.com/en-us/windows/win32/setupapi/run-and-runonce-registry-keys')
    PrivacyDenials        = @($true, 'Deny app access to camera, location, radios, files and more, and reset the consent database', 'n/a', '')
    CoreIsolation         = @($true, 'Disable core isolation (VBS, HVCI, Credential Guard). Faster, but kernel memory loses its hypervisor protection', 'Documented', 'https://support.microsoft.com/en-us/windows/security/windows-security/device-security-in-the-windows-security-app')
    HideLockOption        = @($false, 'Hide Lock in the Start power menu. Off, you excluded it', 'n/a', '')
    HideSleepOption       = @($false, 'Hide Sleep in the Start power menu. Off, you excluded it', 'n/a', '')
    RegHibernateOff       = @($false, 'HibernateEnabled 0 in the registry. Off, you excluded it', 'n/a', '')
    TaskbarEndTask        = @($true, 'Add End task to the right click menu of taskbar apps (Windows 11, upstream registry group)', 'n/a', '')
    DisableHibernate      = @($false, 'powercfg /hibernate off (also removes Fast Startup). Upstream does this with its power plan', 'n/a', '')
    MsiMode               = @($true, 'Enable MSI interrupts for display adapters', 'Folklore', '')
    MemoryCompression     = @($true, 'Disable memory compression when RAM is 32 GB or more', 'Folklore', '')
    SleepStudy            = @($true, 'Turn off Sleep Study and power diagnostic event logs', 'Folklore', '')
    PasswordExpiry        = @($true, 'Local passwords never expire (Windows 11 only)', 'n/a', '')
    FaultTolerantHeap     = @($true, 'Reset the fault tolerant heap (not reversible)', 'Folklore', '')
    NotificationSettings  = @($true, 'Turn off notifications for every app listed under Notifications settings', 'n/a', '')
    RestartExplorer       = @($true, 'Refresh user settings and restart Explorer at the end', 'n/a', '')
    TelemetryPolicy       = @($true, 'Telemetry, CEIP, app compatibility and advertising policy plus DiagTrack services', 'Folklore', '')
    TelemetryHosts        = @($true, 'Block 30 Microsoft telemetry domains in the hosts file', 'Folklore', '')
    BiometricsPolicy      = @($true, 'Policy that disables biometrics (Windows Hello fingerprint and face)', 'n/a', '')
    CrossDeviceResumeOff  = @($true, 'Turn off Resume (continue phone activities on the PC) for your account: stops CrossDeviceResume.exe starting with Explorer. Windows may start it again after an update', 'Folklore', '')
    Cdp                   = @($true, 'Disable the Connected Devices Platform services and clear its cache', 'Folklore', '')
    SvcOther              = @($true, 'Disable misc services: location, maps, Netlogon, tablet input, wallet and more', 'Folklore', '')
    SvcExtra              = @($true, 'Disable contact and user data sync, SSDP discovery, Storage Spaces and the built-in VPN client (RasMan, SstpSvc), plus the retail demo, Media Player network sharing and the old NVIDIA telemetry container', 'Folklore', '')
    SvcBackground         = @($true, 'Disable background helpers: Mail and Calendar sync, Program Compatibility Assistant, link tracking, app inventory, IP Helper (IPv6 tunnels; WSL localhost forwarding uses it), file sharing from this PC (Server) and clipboard history (Win+V)', 'Folklore', '')
    SvcAggressive         = @($false, 'Also disable push notifications (no toasts; Store and Teams alerts stop), data usage (its Settings page and metered settings stop working) and Shell Hardware Detection (no AutoPlay; scanners and camera import through WIA stop). Off: each costs a visible feature', 'Folklore', '')
    VendorServices        = @($false, 'Laptops: disable Lenovo Vantage and its installer, and presence sensing (Lenovo, ELAN, Intel); set Lenovo standby, camera effects installer and Intel reporting, tuning telemetry and graphics panel services to Manual. Keeps thermal, power, Fn key, audio and display services. On in laptop.json', 'Folklore', '')
    SvcDefrag             = @($false, 'Disable the Optimize Drives service. Off: without it SSDs get no retrim and slow down over time', 'Folklore', '')
    SvcBiometrics         = @($true, 'Disable the Windows Biometric Service', 'Folklore', '')
    SvcSmartCard          = @($true, 'Disable smart card services', 'Folklore', '')
    SvcDiagnostics        = @($true, 'Disable diagnostic policy and Wdi services (troubleshooters), Windows Error Reporting and the diagnostics hub collectors (Visual Studio profiling)', 'Folklore', '')
    SvcBluetooth          = @($false, 'Disable Bluetooth services. Off, you asked to keep Bluetooth', 'Folklore', '')
    SvcPrinting           = @($false, 'Disable print spooler services. Off, you asked to keep printing', 'Folklore', '')
    SvcDeliveryOpt        = @($true, 'Disable Delivery Optimization (peer to peer update sharing in the background)', 'Documented', 'https://learn.microsoft.com/en-us/windows/deployment/do/waas-delivery-optimization')
    SvcRadio              = @($false, 'Disable Radio Management (airplane mode and radio toggles). Off, it supports Bluetooth', 'Folklore', '')
    DriverExclusion       = @($true, 'Exclude drivers from Windows Update and stop device metadata downloads', 'n/a', '')
    SecurityUpdatesOnly   = @($true, 'Upstream update block: long deferrals plus excluded update classifications', 'n/a', '')
    PauseUpdates          = @($true, 'Pause updates for -PauseDays and turn off automatic update checks for the same time (NoAutoUpdate policy, removed again by a one-off task when the pause ends; Check for updates still works); update services to Manual', 'Documented', 'https://learn.microsoft.com/en-us/windows/deployment/update/waas-wu-settings')
    PauseStopsUpdateTasks = @($true, 'While pausing, also disable the Update Orchestrator, WaaSMedic and Windows Update tasks', 'n/a', '')
    KeepDefinitionUpdates = @($true, 'Leave Defender definition updates out of the excluded classifications, so Defender keeps current signatures', 'n/a', '')
    RazerAsusHosts        = @($true, 'Block Razer and ASUS software download servers in the hosts file', 'n/a', '')
    MouseAccel            = @($true, 'Turn off mouse acceleration using the profile for your display scaling', 'n/a', '')
    ClearDesktopIcons     = @($true, 'Hide Recycle Bin, This PC and other system icons and move shortcuts off the desktop (restorable)', 'n/a', '')
    HideAllDesktopIcons   = @($false, 'Also hide every other desktop icon (files stay on disk). Same as View, Show desktop icons', 'n/a', '')
    EnableSystemRestore   = @($false, 'If the restore point fails, turn System Protection on for the system drive and retry', 'n/a', '')
    ClearStartPins        = @($true, 'Clear all pinned apps from the Start menu (Windows 11, current user, layout is backed up)', 'n/a', '')
    ForceDpi100           = @($false, 'Force 100% display scaling and drop per-monitor scaling (upstream groups). Off: no speed gain, and it skews the mouse profile', 'Folklore', '')
    NoAutoMaintenance     = @($false, 'Turn off Windows automatic maintenance (upstream group). Off: it runs SSD retrim, and only when idle', 'Folklore', '')
    NoRecentDocsHistory   = @($false, 'Set the NoRecentDocsHistory policy (no recent files anywhere). Also stops pinning to and unpinning from Quick Access', 'n/a', '')
    RemoveQuickAssist     = @($true, 'Remove Quick Assist (Windows capability, package and app). Not reversible by -Revert', 'n/a', '')
    RemoveOneDrive        = @($true, 'Uninstall OneDrive and block it by policy. Skipped while an account is signed in; files in the OneDrive folder stay on disk. Not reversible by -Revert', 'n/a', '')
    RemoveEdge            = @($false, 'Uninstall the Edge browser, keeping WebView2 and its updater (apps need them). Only where Windows allows it (device region in the EEA); refused while Edge is the default browser. Not reversible by -Revert', 'n/a', '')
    EdgeBackground        = @($true, 'Stop Edge running in the background: no startup boost, no background apps once it is closed (policy; Edge then says it is managed)', 'Documented', 'https://learn.microsoft.com/en-us/deployedge/microsoft-edge-policies#startupboostenabled')
    LegacyFeatures        = @($true, 'Turn off the optional features SMB 1.0, PowerShell 2.0, Recall, Work Folders and Windows Media Player Legacy. Needs a restart', 'n/a', '')
    HypervisorFeatures    = @($false, 'Turn off Hyper-V, Virtual Machine Platform, Windows Hypervisor Platform, WSL and Windows Sandbox. Off: VMs and WSL need them. Needs a restart', 'Folklore', '')
    WindowsAIOff          = @($true, 'Copilot and Windows AI off for your account too (the upstream group sets machine values; Microsoft documents some as per user), the Edge sidebar with Copilot hidden, and no Copilot window opening by itself at sign in (policy)', 'n/a', 'https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-windowsai')
    TelemetryExtra        = @($true, 'More telemetry off by policy: error reporting, typing, inking and speech data, the advertising ID for your account, feedback prompts, feature trials, tips, Cortana and cloud results in search, location, NVIDIA, Office and Visual Studio telemetry, cloud configuration downloads, Spotlight, automatic map downloads, Find My Device and cross-device experiences (values for software that is not installed do nothing)', 'n/a', '')
    BrowserPolicies       = @($true, 'Edge, Chrome, Brave and Firefox: ads, recommendations, telemetry and AI features (Copilot, Gemini) off by policy. A browser with policies says it is managed by your organisation', 'n/a', '')
    DefenderQuiet         = @($true, 'Keep Defender on but turn off cloud reporting, sample submission, infection reports, notifications, and its own telemetry and remote experiments (policy)', 'n/a', '')
    NetAdapterPower       = @($true, 'Turn off power saving on physical network adapters (allow-off and wake flags, green Ethernet, ultra low power)', 'Documented', 'https://learn.microsoft.com/en-us/windows-hardware/drivers/network/standardized-inf-keywords-for-power-management')
    NetAdapterEee         = @($true, 'Turn off Energy Efficient Ethernet on physical network adapters that expose it', 'Documented', 'https://learn.microsoft.com/en-us/windows-hardware/drivers/network/standardized-inf-keywords-for-power-management')
    SvcHostGrouping       = @($true, 'Let services share svchost.exe processes again, as Windows 10 did, instead of one process each: fewer processes and a little less memory. A service that crashes can take the ones it shares with it. Needs a restart', 'Documented', 'https://learn.microsoft.com/en-us/windows/application-management/svchost-service-refactoring')
    Short8dot3Off         = @($true, 'Stop creating 8.3 short file names on NTFS volumes (names that exist stay). A very old installer that needs short names can fail. Needs a restart', 'Documented', 'https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/fsutil-8dot3name')
    TcpLatency            = @($false, 'Turn off delayed acknowledgements and Nagle on physical network adapters (TcpAckFrequency, TCPNoDelay): a few milliseconds less for small TCP messages, slightly more overhead on bulk transfers. Needs a restart', 'Folklore', '')
    ReservedStorageOff    = @($false, 'Turn off reserved storage (about 7 GB that Windows keeps free for updates) with DISM. Frees disk space, not speed; -Revert turns it back on', 'n/a', '')
    ComponentCleanup      = @($false, 'Delete superseded update files from the component store (DISM /StartComponentCleanup, no /ResetBase). Frees 1 to 5 GB, takes minutes. Not reversible', 'n/a', '')
    ReapplyTask           = @($false, 'Register a task that runs -Reapply ten minutes after you sign in, so what Windows undid after an update comes back by itself. Copies the script into the state folder; -Revert removes both', 'n/a', '')
    TempCleanup           = @($true, 'Delete the contents of the user and Windows Temp folders (files in use are skipped). Not reversible', 'Folklore', '')
    UpdateCacheCleanup    = @($true, 'Delete the Windows Update download cache (SoftwareDistribution\Download). Not reversible', 'Folklore', '')
    SpectreMeltdownOff    = @($true, 'Turn off Spectre and Meltdown mitigations (FeatureSettingsOverride). Faster CPU, but programs and websites can read memory they should not. Needs a restart', 'Documented', 'https://support.microsoft.com/en-us/topic/kb4073119-windows-client-guidance-for-it-pros-to-protect-against-silicon-based-microarchitectural-and-speculative-execution-side-channel-vulnerabilities-35820a8a-ae13-1299-88cc-357f104f5b11')
    TimerResolution       = @($true, 'Compile and install a small service that holds the timer at its finest resolution (about 0.5 ms). Windows 11 only; skipped on machines with a battery', 'Documented', 'https://learn.microsoft.com/en-us/windows/win32/api/timeapi/nf-timeapi-timebeginperiod')
    DevicePowerSaving     = @($true, 'Turn off power saving and selective suspend for ACPI, HID, PCI and USB devices (skipped on battery)', 'Documented', 'https://learn.microsoft.com/en-us/windows-hardware/drivers/usbcon/usb-selective-suspend')
    DeviceWakeOff         = @($false, 'Stop devices waking the PC (keyboard and mouse can no longer wake it from sleep)', 'n/a', '')
    MpoOff                = @($false, 'Turn off multiplane overlay (OverlayTestMode 5). Can fix flicker and stutter, can break some HDR setups', 'Folklore', '')
    WriteCacheFlushOff    = @($false, 'Turn off write cache buffer flushing on SATA and NVMe disks. Faster, but a power cut can lose data', 'Folklore', '')
    FastShutdown          = @($true, 'Shorter shutdown timeouts and end hung apps automatically. Unsaved work in hung apps is lost', 'n/a', '')
    BlockFeatureUpgrades  = @($false, 'Stay on the current Windows version (TargetReleaseVersion). Security updates continue until it ends', 'n/a', '')
    SearchIndexingOff     = @($true, 'Disable the Windows Search indexer service (search in Start and Explorer gets slower)', 'Documented', 'https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-search')
    TimeServerPool        = @($true, 'Sync the clock from pool.ntp.org instead of time.windows.com', 'n/a', '')
    MenuKillNotResponding = @($true, 'Add "Kill not responding tasks" to the desktop right click menu', 'n/a', '')
    MenuRestartExplorer   = @($true, 'Add "Restart Explorer" to the desktop right click menu', 'n/a', '')
    MenuTakeOwnership     = @($false, 'Add "Take ownership" to the right click menu of files and folders (easy to misuse on system files)', 'n/a', '')
    MenuRunAsAdmin        = @($false, 'Add "Run as administrator" to .ps1, .msi and .vbs files (.bat and .cmd already have it)', 'n/a', '')
    MenuNoShare           = @($false, 'Remove "Share" from the right click menu', 'n/a', '')
    MenuNoGiveAccess      = @($false, 'Remove "Give access to" from the right click menu', 'n/a', '')
    MenuNoCast            = @($false, 'Remove "Cast to device" from the right click menu', 'n/a', '')
    MenuNoLibrary         = @($false, 'Remove "Include in library" from the right click menu', 'n/a', '')
    MenuNoQuickAccess     = @($false, 'Remove "Pin to Quick access" and "Add to favorites" from the right click menu', 'n/a', '')
    MenuNoPinToStart      = @($false, 'Remove "Pin to Start" from the right click menu', 'n/a', '')
    MenuNoPrevVersions    = @($false, 'Remove "Restore previous versions" from the right click menu and Properties', 'n/a', '')
    MenuNoTroubleshoot    = @($false, 'Remove "Troubleshoot compatibility" from the right click menu', 'n/a', '')
    MenuNoDefenderScan    = @($false, 'Remove "Scan with Microsoft Defender" from the right click menu', 'n/a', '')
    MenuNoOneDrive        = @($false, 'Remove "Move to OneDrive" from the right click menu', 'n/a', '')
    MenuNoTerminal        = @($false, 'Remove "Open in Terminal" from the right click menu', 'n/a', '')
    MouseFullRateBackground = @($true, 'Windows 11: give windows in the background the mouse at its full polling rate instead of about 125 Hz (a game on a second screen, overlays). Check with tools\Test-Mouse.ps1', 'Folklore', '')
    StartupDelayOff       = @($true, 'Start startup apps at once instead of after the delay Explorer adds at sign in (about ten seconds), and no first sign in animation for new accounts', 'Folklore', '')
    NoDeviceEncryption    = @($true, 'Stop Windows turning on BitLocker device encryption by itself. A drive already encrypted stays encrypted; turn that off in Settings if wanted', 'n/a', '')
    UpdateNoReboot        = @($true, 'No automatic restart for updates while you are signed in, and no early feature rollouts ("Get the latest updates as soon as they are available" off)', 'n/a', '')
    StandbyNetworkOff     = @($true, 'Modern standby PCs: no network while asleep, so nothing downloads or syncs in sleep (policy). PCs with classic sleep ignore it', 'Folklore', '')
    SvcSysMain            = @($true, 'Disable SysMain (Superfetch): it preloads apps into memory and runs all the time; on an SSD that gains little and costs background disk and CPU work', 'Folklore', '')
    SvcUpdaters           = @($true, 'Disable third party updater services: Adobe Acrobat and Creative Cloud updaters, Dropbox update, Razer Game Scanner. Update those apps by hand', 'Folklore', '')
    ShellComfort          = @($true, 'Explorer opens at This PC with compact view and the full path in the title bar, no Aero Shake, no thumbs.db files on network folders, no new app installed alert, and no promoted apps installed by themselves (policy)', 'n/a', '')
    LockScreenOff         = @($false, 'Skip the lock screen picture and go straight to sign in (policy)', 'n/a', '')
    IPv4Only              = @($false, 'Turn off IPv6 on physical network adapters. Breaks IPv6-only networks and some VPNs', 'Folklore', '')
    HardwareGpuScheduling = @($true, 'Turn on hardware accelerated GPU scheduling (HwSchMode 2, upstream group). Skipped when no display driver is WDDM 2.7 or later. Needs a restart', 'Documented', 'https://devblogs.microsoft.com/directx/hardware-accelerated-gpu-scheduling/')
    NvmeNativeDriver      = @($false, 'Use the newer native NVMe driver (Windows 11 24H2+). Experimental, disk tools and BitLocker may misbehave', 'Documented', 'https://techcommunity.microsoft.com/blog/windowsservernewsandbestpractices/announcing-native-nvme-in-windows-server-2025-ushering-in-a-new-era-of-storage-p/4477353')
    HealthCheckAfter      = @($true, 'Run the health check at the end of a run (standalone: -HealthCheck)', 'n/a', '')
    NvidiaProfile         = @($true, 'NVIDIA GPUs only: import a low latency, maximum performance global profile with Profile Inspector (the driver settings are backed up first)', 'Folklore', '')
    NvidiaReBar           = @($false, 'NVIDIA GPUs only: force Resizable BAR on for every game. Off: helps some games and slows others, and needs ReBar on in the BIOS', 'Folklore', '')
    NvidiaTelemetryStrip  = @($true, 'After an NVIDIA install, remove telemetry DLLs and container plugins', 'Folklore', '')
}
$EvidenceTiers = @('Measured', 'Documented', 'Folklore', 'n/a')
$Opt = @{}
foreach ($k in $OptionInfo.Keys) { $Opt[$k] = [bool]$OptionInfo[$k][0] }

$BoundNames = @($PSBoundParameters.Keys)
# What was typed on the command line, as opposed to read from a profile (see Resolve-Options and -Only).
$CommandLineNames = @($PSBoundParameters.Keys)
$ProfileNames = @()

function Get-OptionErrorResult {
    # What -Json prints for an option error. Smaller than the run result: the state folder, the log and the checks
    # come later, and none of them is touched.
    param([Parameter(Mandatory)][string]$Reason)
    return [ordered]@{ ExitCode = 5; Result = 'invalid options'; Reason = $Reason }
}

function Exit-OptionError {
    # A profile that cannot be used, an unknown option name or modes that do not go together end the run here, before
    # anything is read or changed. With -Json the console still gets exactly one object.
    param([Parameter(Mandatory)][string]$Reason)
    if ($Json) { Write-Output (ConvertTo-Json -InputObject (Get-OptionErrorResult -Reason $Reason)) }
    else { Write-Host $Reason -ForegroundColor Red }
    exit 5
}

function Import-RunProfile {
    # A profile holds the same choices as the command line. Anything also given on the command line wins.
    if (-not $ProfilePath) { return }
    if (-not (Test-Path -LiteralPath $ProfilePath -PathType Leaf)) { throw "Profile not found: $ProfilePath" }
    $data = Get-Content -LiteralPath $ProfilePath -Raw | ConvertFrom-Json
    $lists = 'Enable', 'Skip', 'Only', 'SkipRegGroup', 'TaskKeep', 'StartupKeep'
    $choices = @{ TaskMode = @('Delete', 'Disable', 'None'); ServiceMode = @('Disable', 'Delete'); Defender = @('Keep', 'Disable', 'Enable'); PowerProfile = @('Off', 'Medium', 'High'); PowerMode = @('Keep', 'Balanced', 'Best') }
    foreach ($prop in $data.PSObject.Properties) {
        $name = $prop.Name
        if ($BoundNames -contains $name) { continue }
        $script:ProfileNames += $name
        if ($lists -contains $name) { Set-Variable -Scope Script -Name $name -Value @([string[]]@($prop.Value)) }
        elseif ($choices.ContainsKey($name)) {
            if ($choices[$name] -notcontains [string]$prop.Value) { throw "Profile: $name must be one of $($choices[$name] -join ', ')." }
            Set-Variable -Scope Script -Name $name -Value ([string]$prop.Value)
        }
        elseif ($name -eq 'PauseDays') {
            $days = [int]$prop.Value
            if ($days -lt 1 -or $days -gt 730) { throw 'Profile: PauseDays must be between 1 and 730.' }
            $script:PauseDays = $days
        }
        else { throw "Profile: unknown setting '$name'. Valid: $(($lists + @($choices.Keys) + 'PauseDays') -join ', ')." }
    }
}
try { Import-RunProfile }
catch { Exit-OptionError $_.Exception.Message }

function Resolve-OptionNames {
    # One option name, or a wildcard such as Svc* or Menu*, as the option names it stands for (not case sensitive).
    param([Parameter(Mandatory)][string]$Name)
    $found = @($OptionInfo.Keys | Where-Object { $_ -like $Name })
    if ($found.Count -eq 0) { throw "Unknown option '$Name'. Run with -ListOptions to see the valid names." }
    return $found
}

function Resolve-Options {
    $enableList = $Enable; $skipList = $Skip
    if ($Only.Count -gt 0) {
        # -Only runs just the options you name: everything else is switched off. When -Only was typed on the command
        # line, a profile's choices and Enable/Skip lists do not apply either, only what was typed. A profile that
        # holds Only itself keeps its other settings, since its author chose them together.
        $typed = $CommandLineNames -contains 'Only'
        $keep = { param($n) ($CommandLineNames -contains $n) -or (-not $typed -and $ProfileNames -contains $n) }
        foreach ($k in @($OptionInfo.Keys)) { $Opt[$k] = $false }
        if (-not (& $keep 'TaskMode')) { $script:TaskMode = 'None' }
        if (-not (& $keep 'ServiceMode')) { $script:ServiceMode = 'Disable' }
        if (-not (& $keep 'PowerProfile')) { $script:PowerProfile = 'Off' }
        if (-not (& $keep 'PowerMode')) { $script:PowerMode = 'Keep' }
        if (-not (& $keep 'Defender')) { $script:Defender = 'Keep' }
        if (-not (& $keep 'Enable')) { $enableList = @() }
        if (-not (& $keep 'Skip')) { $skipList = @() }
    }
    foreach ($pair in @(@($Only, $true), @($enableList, $true), @($skipList, $false))) {
        # powershell -File passes "A,B" as one string, so each entry is split on commas here. Only option names are
        # split: registry group titles (-SkipRegGroup) can contain a comma.
        foreach ($name in @($pair[0] | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
            foreach ($match in @(Resolve-OptionNames -Name $name)) { $Opt[$match] = $pair[1] }
        }
    }
}

if ($ListOptions) {
    Write-Host ('{0,-24} {1,-5} {2,-11} {3}' -f 'Option', 'Def.', 'Evidence', 'What it does')
    foreach ($k in $OptionInfo.Keys) {
        Write-Host ('{0,-24} {1,-5} {2,-11} {3}' -f $k, $(if ($OptionInfo[$k][0]) { 'on' } else { 'off' }), $OptionInfo[$k][2], $OptionInfo[$k][1])
    }
    Write-Host 'Evidence: Documented (a vendor page describes the mechanism, sources in docs\OPTIONS.md), Folklore (no measurement), n/a (not about speed).'
    Write-Host ''
    Write-Host 'Run only some options: -Only Name1,Name2 (everything else is switched off).'
    Write-Host 'Option names accept * and ?, for example -Skip Svc* or -Revert -Only Menu*.'
    Write-Host 'Other choices: -TaskMode Delete|Disable|None (default Delete), -ServiceMode Disable|Delete (default Disable),'
    Write-Host '-Defender Keep|Disable|Enable, -PowerProfile Off|Medium|High,'
    Write-Host '-PowerMode Keep|Balanced|Best, -PauseDays 1..730, -SkipRegGroup <title wildcards>, -TaskKeep <task path wildcards>,'
    Write-Host '-StartupKeep <startup entry name wildcards> (RunKeys keeps those; -StartupReview lists the names).'
    Write-Host 'Keep a set of choices in a file: -ProfilePath file.json (see profiles\example.json).'
    Write-Host 'Measure before and after a run: tools\Measure-Performance.ps1 (add -FrameProcess game.exe for game frame times).'
    Write-Host 'List startup entries without changing them: -StartupReview.'
    Write-Host 'After a Windows update put back what it undid: -Reapply -DryRun to list it, then -Reapply.'
    Write-Host 'Pre flight checks run before every run; skip one by name with -SkipCheck <name>. A managed PC (domain, Entra ID, MDM) is refused unless -AllowManaged.'
    Write-Host 'Undo only some deleted or disabled tasks: -RestoreTask <task path wildcards>, for example -RestoreTask ''\Microsoft\Windows\Application Experience\*''.'
    exit 0
}
try { Resolve-Options }
catch { Exit-OptionError $_.Exception.Message }
$WantNvidia = [bool]($NvidiaInstaller -or $NvidiaDownload -or $NvidiaVersion)
#endregion

#region Data (generated from the vendored source data) ---------------------------------
function New-Tweak {
    param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord')
    [pscustomobject]@{ Path = $Path; Name = $Name; Value = $Value; Type = $Type }
}

# Upstream src/RegTweaks.txt, unchanged. Groups are the comment lines above each section.
$UpstreamRegText = @'
Windows Registry Editor Version 5.00

; Restore the classic context menu
[HKEY_CURRENT_USER\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32]
@=""

; Disable core isolation (VBS)
[HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity]
"Enabled"=dword:00000000
"WasEnabledBy"=-
"ChangedInBootCycle"=-

[HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\DeviceGuard]
"EnableVirtualizationBasedSecurity"=dword:00000000
"RequirePlatformSecurityFeatures"=dword:00000000
"Mandatory"=dword:00000000
"HypervisorEnforcedCodeIntegrity"=dword:00000000

[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\DeviceGuard]
"EnableVirtualizationBasedSecurity"=dword:00000000
"LsaCfgFlags"=dword:00000000

[HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\KernelShadowStacks]
"Enabled"=dword:00000000
"AuditModeEnabled"=dword:00000000
"WasEnabledBy"=-

[HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\CredentialGuard]
"Enabled"=dword:00000000

[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows Security Health\Miscellaneous]
"HvciKeyDismissed"=dword:00000001

; Disable suggested actions
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\SmartActionPlatform\SmartClipboard]
"Disabled"=dword:00000001

; Disable storage sense
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\StorageSense]
"AllowStorageSenseGlobal"=dword:00000000

; Leftmost taskbar
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"TaskbarAl"=dword:00000000

; Enable action center
[HKEY_CURRENT_USER\SOFTWARE\Policies\Microsoft\Windows\Explorer]
"DisableNotificationCenter"=-

; Disable snap assist and layout
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"EnableSnapAssistFlyout"=dword:00000000
"EnableSnapBar"=dword:00000000
"EnableTaskGroups"=dword:00000000
"SnapAssist"=dword:00000000

; Remove gallery shortcut from file explorer
[-HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace\{e88865ea-0e1c-4e20-9aa6-edcd0212c87c}]

; Remove home shortcut from file explorer
[HKEY_CURRENT_USER\Software\Classes\CLSID\{f874310e-b6b7-47dc-bc84-b9e6b38f5903}]
@="CLSID_MSGraphHomeFolder"
"System.IsPinnedToNameSpaceTree"=dword:00000000

[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace\{f874310e-b6b7-47dc-bc84-b9e6b38f5903}]
@="CLSID_MSGraphHomeFolder"
"HiddenByDefault"=dword:00000001

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\ClassicStartMenu]
"{f874310e-b6b7-47dc-bc84-b9e6b38f5903}"=dword:00000001

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel]
"{f874310e-b6b7-47dc-bc84-b9e6b38f5903}"=dword:00000001

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\ClassicStartMenu]
"{679f85cb-0220-4080-b29b-5540cc05aab6}"=dword:00000001

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel]
"{679f85cb-0220-4080-b29b-5540cc05aab6}"=dword:00000001

; Open file explorer to this PC
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer]
"HubMode"=dword:00000001

; Disable system requirements
[HKEY_CURRENT_USER\Control Panel\UnsupportedHardwareNotificationCache]
"SV2"=dword:00000000

[HKEY_LOCAL_MACHINE\SYSTEM\Setup\LabConfig]
"BypassCPUCheck"=dword:00000001
"BypassRAMCheck"=dword:00000001
"BypassSecureBootCheck"=dword:00000001
"BypassStorageCheck"=dword:00000001
"BypassTPMCheck"=dword:00000001

[HKEY_LOCAL_MACHINE\SYSTEM\Setup\MoSetup]
"AllowUpgradesWithUnsupportedTPMOrCPU"=dword:00000001

; Show more pins in start menu
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"Start_Layout"=dword:00000001

; Disable show recently added apps and recommendations
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Start]
"ShowRecentList"=dword:00000000

[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer]
"HideRecentlyAddedApps"=dword:00000001
"NoInstrumentation"=dword:00000001
"NoStartMenuMFUprogramsList"=dword:00000001
"NoRecentDocsHistory"=dword:00000001

[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Explorer]
"ShowOrHideMostUsedApps"=dword:00000002
"HideRecentlyAddedApps"=dword:00000001
"HideRecommendedPersonalizedSites"=dword:00000001

; Disable AI insights
[HKEY_CURRENT_USER\Software\Microsoft\input\Settings]
"InsightsEnabled"=dword:00000000

; Remove pinned items in network and sound flyout
[HKEY_CURRENT_USER\Control Panel\Quick Actions\Control Center\Unpinned]
"Microsoft.QuickAction.BlueLightReduction"=hex(0):
"Microsoft.QuickAction.Accessibility"=hex(0):
"Microsoft.QuickAction.NearShare"=hex(0):
"Microsoft.QuickAction.Cast"=hex(0):
"Microsoft.QuickAction.ProjectL2"=hex(0):

; Disable Windows AI
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"ShowCopilotButton"=dword:00000000

[HKEY_LOCAL_MACHINE\Software\Policies\Microsoft\Windows\WindowsCopilot]
"TurnOffWindowsCopilot"=dword:00000001

[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsAI]
"DisableAIDataAnalysis"=dword:00000001
"AllowRecallEnablement"=dword:00000000
"DisableClickToDo"=dword:00000001

[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\Shell\Copilot\BingChat]
"IsUserEligible"=dword:00000000

[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint]
"DisableGenerativeFill"=dword:00000001
"DisableCocreator"=dword:00000001
"DisableImageCreator"=dword:00000001

[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\WindowsNotepad]
"DisableAIFeatures"=dword:00000001

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"TaskbarCompanion"=dword:00000000

[HKEY_CURRENT_USER\SOFTWARE\Policies\Microsoft\Windows\CopilotKey]
"SetCopilotHardwareKey"=""

; Enable end task in taskbar context menu
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced\TaskbarDeveloperSettings]
"TaskbarEndTask"=dword:00000001

; Disable share app experiences
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CDP]
"RomeSdkChannelUserAuthzPolicy"=dword:00000000
"NearShareChannelUserAuthzPolicy"=dword:00000000
"CdpSessionUserAuthzPolicy"=dword:00000000

; Set background type to solid color
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers]
"BackgroundType"=dword:00000001        

; Disable prompt for location privacy
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\location]
"ShowGlobalPrompts"=dword:00000000

; Disable user choice driver
[HKEY_LOCAL_MACHINE\SYSTEM\ControlSet001\Services\UCPD]
"Start"=dword:00000004

; Disable phone companion in start menu
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Start]
"RightCompanionToggledOpen"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Start\Companions\Microsoft.YourPhone_8wekyb3d8bbwe]
"IsEnabled"=dword:00000000
"IsAvailable"=dword:00000000

; Disable cross device resume
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CrossDeviceResume\Configuration]
"IsResumeAllowed"=dword:00000000
"IsOneDriveResumeAllowed"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CrossDeviceResume\Configuration\DynamicAppListing\onedrive]
"IsEnabled"=dword:00000000
"IsSupported"=dword:00000000

[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\PolicyManager\default\Connectivity\DisableCrossDeviceResume]
"value"=dword:00000001

[HKEY_LOCAL_MACHINE\SYSTEM\ControlSet001\Control\FeatureManagement\Overrides\8\1387020943]
"EnabledState"=dword:00000001
[HKEY_LOCAL_MACHINE\SYSTEM\ControlSet001\Control\FeatureManagement\Overrides\8\3974600846]
"EnabledState"=dword:00000001
[HKEY_LOCAL_MACHINE\SYSTEM\ControlSet001\Control\FeatureManagement\Overrides\8\2196866703]
"EnabledState"=dword:00000001
[HKEY_LOCAL_MACHINE\SYSTEM\ControlSet001\Control\FeatureManagement\Overrides\8\1694661260]
"EnabledState"=dword:00000001
[HKEY_LOCAL_MACHINE\SYSTEM\ControlSet001\Control\FeatureManagement\Overrides\8\3369582732]
"EnabledState"=dword:00000001

; Disable dynamic lighting
[HKEY_CURRENT_USER\Software\Microsoft\Lighting]
"AmbientLightingEnabled"=dword:00000000
"ControlledByForegroundApp"=dword:00000000

; Disable memory compression

; Disable user account control
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System]
"PromptOnSecureDesktop"=dword:00000000
"EnableLUA"=dword:00000000
"ConsentPromptBehaviorAdmin"=dword:00000000

; Disable update apps automatically
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\WindowsStore]
"AutoDownload"=dword:00000002

; Remove chat from taskbar
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"TaskbarMn"=dword:00000000

; Remove task view from taskbar
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"ShowTaskViewButton"=dword:00000000

; Remove search from taskbar
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Search]
"SearchboxTaskbarMode"=dword:00000000

; Remove meet now
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer]
"HideSCAMeetNow"=dword:00000001

; Remove news and interests
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Windows Feeds]
"EnableFeeds"=dword:00000000

; Always hide most used list in start menu
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Explorer]
"ShowOrHideMostUsedApps"=dword:00000002

; Disable show recently added apps
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Explorer]
"HideRecentlyAddedApps"=dword:00000001

[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer]
"HideRecentlyAddedApps"=dword:00000001

; Disable show recently opened items in start, jump lists and file explorer
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"Start_TrackDocs"=dword:00000000
"Start_TrackProgs"=dword:00000000

; Hide frequent folders in quick access
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer]
"ShowFrequent"=dword:00000000

; Show file name extensions
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"HideFileExt"=dword:00000000

; Disable menu show delay
[HKEY_CURRENT_USER\Control Panel\Desktop]
"MenuShowDelay"="0"

; Dark theme
[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize]
"AppsUseLightTheme"=dword:00000000
"SystemUsesLightTheme"=dword:00000000

[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize]
"AppsUseLightTheme"=dword:00000000

[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\Themes\Personalize]
"ColorPrevalence"=dword:00000001

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Accent]
"AccentPalette"=hex:95,95,95,ff,8b,8b,8b,ff,19,19,19,ff,19,19,19,ff,19,19,19,\
  ff,19,19,19,ff,19,19,19,ff,19,19,19,00
"StartColorMenu"=dword:ff191919
"AccentColorMenu"=dword:ff191919

[HKEY_CURRENT_USER\Software\Microsoft\Windows\DWM]
"EnableWindowColorization"=dword:00000001
"AccentColor"=dword:ff191919
"ColorizationColor"=dword:c4191919
"ColorizationAfterglow"=dword:c4191919

; Disable Windows widgets
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Dsh]
"AllowNewsAndInterests"=dword:00000000
"DisableWidgetsOnLockScreen"=dword:00000000
"DisableWidgetsBoard"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Lock Screen]
"AutoSelectWidgetsOnLockScreen"=dword:00000000
"LockScreenWidgetsEnabled"=dword:00000000

; 100% DPI scaling
[HKEY_CURRENT_USER\Control Panel\Desktop]
"LogPixels"=dword:00000060
"Win8DpiScaling"=dword:00000000

; Disable fix scaling for apps
[HKEY_CURRENT_USER\Control Panel\Desktop]
"EnablePerProcessSystemDPI"=dword:00000000

[-HKEY_CURRENT_USER\Control Panel\Desktop\PerMonitorSettings]

[HKEY_CURRENT_USER\Control Panel\Desktop\WindowMetrics]
"AppliedDPI"=dword:00000060

; Disable transparency
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize]
"EnableTransparency"=dword:00000000

; Sound communications do nothing
[HKEY_CURRENT_USER\Software\Microsoft\Multimedia\Audio]
"UserDuckingPreference"=dword:00000003

; Disable startup sound
[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\Authentication\LogonUI\BootAnimation]
"DisableStartupSound"=dword:00000001

[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\EditionOverrides]
"UserSetting_DisableStartupSound"=dword:00000001

; Turn off enhance pointer precision
[HKEY_CURRENT_USER\Control Panel\Mouse]
"MouseSpeed"="0"
"MouseThreshold1"="0"
"MouseThreshold2"="0"

[HKEY_USERS\.DEFAULT\Control Panel\Mouse]
"MouseSpeed"="0"
"MouseThreshold1"="0"
"MouseThreshold2"="0"

; Disable lock
[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\Explorer\FlyoutMenuSettings]
"ShowLockOption"=dword:00000000

; Disable sleep
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\FlyoutMenuSettings]
"ShowSleepOption"=dword:00000000

; Disable hibernate
[HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Power]
"HibernateEnabled"=dword:00000000

; Set system responsiveness to 10
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile]
"SystemResponsiveness"=dword:0000000a

; Disable network throttling
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile]
"NetworkThrottlingIndex"=dword:ffffffff

; Set appearance options to custom
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects]
"VisualFXSetting"=dword:3

[HKEY_CURRENT_USER\Control Panel\Desktop]
"UserPreferencesMask"=hex(2):90,12,02,80,10,01,00,00

[HKEY_USERS\.DEFAULT\Control Panel\Desktop]
"UserPreferencesMask"=hex(2):90,12,02,80,10,01,00,00

; Disable animate windows when minimizing and maximizing
[HKEY_CURRENT_USER\Control Panel\Desktop\WindowMetrics]
"MinAnimate"="0"

; Turn on hardware accelerated GPU scheduling
[HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\GraphicsDrivers]
"HwSchMode"=dword:00000002

; Disable animations in the taskbar
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"TaskbarAnimations"=dword:0

; Disable enable peek
[HKEY_CURRENT_USER\Software\Microsoft\Windows\DWM]
"EnableAeroPeek"=dword:0

; Disable save taskbar thumbnail previews
[HKEY_CURRENT_USER\Software\Microsoft\Windows\DWM]
"AlwaysHibernateThumbnails"=dword:0

; Enable show thumbnails instead of icons
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"IconsOnly"=dword:0

; Enable show translucent selection rectangle
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"ListviewAlphaSelect"=dword:1

; Enable show window contents while dragging
[HKEY_CURRENT_USER\Control Panel\Desktop]
"DragFullWindows"="1"

; Enable smooth edges of screen fonts
[HKEY_CURRENT_USER\Control Panel\Desktop]
"FontSmoothing"="2"

; Disable use drop shadows for icon labels on the desktop
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"ListviewShadow"=dword:0

; Adjust for best performance of programs
[HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\PriorityControl]
"Win32PrioritySeparation"=dword:00000026

; Disable remote assistance
[HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Remote Assistance]
"fAllowToGetHelp"=dword:00000000

; Disable game bar
[HKEY_CURRENT_USER\System\GameConfigStore]
"GameDVR_Enabled"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\GameDVR]
"AppCaptureEnabled"=dword:00000000

; Disable enable open XBOX game bar using game controller
[HKEY_CURRENT_USER\Software\Microsoft\GameBar]
"UseNexusForGameBarEnabled"=dword:00000000

; Enable game mode
[HKEY_CURRENT_USER\Software\Microsoft\GameBar]
"AutoGameModeEnabled"=dword:00000001

; Disable XBOX capture
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\GameDVR]
"AudioEncodingBitrate"=dword:0001f400
"AudioCaptureEnabled"=dword:00000000
"HistoricalCaptureEnabled"=dword:00000000
"EchoCancellationEnabled"=dword:00000001
"CursorCaptureEnabled"=dword:00000000
"VKToggleGameBar"=dword:00000000
"VKMToggleGameBar"=dword:00000000
"VKSaveHistoricalVideo"=dword:00000000
"VKMSaveHistoricalVideo"=dword:00000000
"VKToggleRecording"=dword:00000000
"VKMToggleRecording"=dword:00000000
"VKTakeScreenshot"=dword:00000000
"VKMTakeScreenshot"=dword:00000000
"VKToggleRecordingIndicator"=dword:00000000
"VKMToggleRecordingIndicator"=dword:00000000
"VKToggleMicrophoneCapture"=dword:00000000
"VKMToggleMicrophoneCapture"=dword:00000000
"VKToggleCameraCapture"=dword:00000000
"VKMToggleCameraCapture"=dword:00000000
"VKToggleBroadcast"=dword:00000000
"VKMToggleBroadcast"=dword:00000000
"MicrophoneCaptureEnabled"=dword:00000000

[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\GameDVR]
"AllowGameDVR"=dword:00000000

; Privacy deny location
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\location]
"Value"="Deny"
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CPSS\Store\UserLocationOverridePrivacySetting]
"Value"=dword:00000000

; Privacy deny passkeys
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\passkeys]
"Value"="Deny"

[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\passkeysEnumeration]
"Value"="Deny"

; Privacy deny camera
[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\webcam]
"Value"="Deny"

; Privacy deny voice activation
[HKEY_CURRENT_USER\Software\Microsoft\Speech_OneCore\Settings\VoiceActivation\UserPreferenceForAllApps]
"AgentActivationEnabled"=dword:00000000

[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Speech_OneCore\Settings\VoiceActivation\UserPreferenceForAllApps]
"AgentActivationLastUsed"=dword:00000000

; Privacy deny notifications
[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\userNotificationListener]
"Value"="Deny"

; Privacy deny account info
[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\userAccountInformation]
"Value"="Deny"

; Privacy deny contacts
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\contacts]
"Value"="Deny"

; Privacy deny calendar
[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\appointments]
"Value"="Deny"

; Privacy deny phone calls
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\phoneCall]
"Value"="Deny"

; Privacy deny call history
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\phoneCallHistory]
"Value"="Deny"

; Privacy deny email
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\email]
"Value"="Deny"

; Privacy deny tasks
[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\userDataTasks]
"Value"="Deny"

; Privacy deny messaging
[HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\chat]
"Value"="Deny"

; Privacy deny radios
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\radios]
"Value"="Deny"

; Privacy deny bluetooth sync and other devices
[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\bluetoothSync]
"Value"="Deny"

; Privacy deny app diagnostics
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\appDiagnostics]
"Value"="Deny"

; Privacy deny documents
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\documentsLibrary]
"Value"="Deny"

; Privacy deny downloads folder
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\downloadsFolder]
"Value"="Deny"

; Privacy deny music library
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\musicLibrary]
"Value"="Deny"

; Privacy deny pictures
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\picturesLibrary]
"Value"="Deny"

; Privacy deny videos
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\videosLibrary]
"Value"="Deny"

; Privacy deny file system
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\broadFileSystemAccess]
"Value"="Deny"

; Privacy deny foreground text access
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\foregroundTextAccess]
"Value"="Deny"

; Privacy deny text and image generation
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy]
"LetAppsAccessSystemAIModels"=dword:00000002

; Privacy deny human presence
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy]
"LetAppsAccessHumanPresence"=dword:00000002

; Privacy deny background spatial perception
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy]
"LetAppsAccessBackgroundSpatialPerception"=dword:00000002

; Privacy deny eye tracker
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy]
"LetAppsAccessGazeInput"=dword:00000002

; Privacy deny get diagnostic info
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy]
"LetAppsGetDiagnosticInfo"=dword:00000002

; Privacy deny motion
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy]
"LetAppsAccessMotion"=dword:00000002

; Privacy deny background apps
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy]
"LetAppsRunInBackground"=dword:00000002

; Disable background apps global
[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\Search]
"BackgroundAppGlobalToggle"=dword:00000000
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications]
"GlobalUserDisabled"=dword:00000001

; Disable let websites show me locally relevant content by accessing my language list
[HKEY_CURRENT_USER\Control Panel\International\User Profile]
"HttpAcceptLanguageOptOut"=dword:00000001

; Disable let windows improve start and search results by tracking app launches
[HKEY_CURRENT_USER\Software\Policies\Microsoft\Windows\EdgeUI]
"DisableMFUTracking"=dword:00000001

[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\EdgeUI]
"DisableMFUTracking"=dword:00000001

; Disable personal inking and typing dictionary
[HKEY_CURRENT_USER\Software\Microsoft\InputPersonalization]
"RestrictImplicitInkCollection"=dword:00000001
"RestrictImplicitTextCollection"=dword:00000001

[HKEY_CURRENT_USER\Software\Microsoft\InputPersonalization\TrainedDataStore]
"HarvestContacts"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Personalization\Settings]
"AcceptedPrivacyPolicy"=dword:00000000

; Feedback frequency never
[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Siuf\Rules]
"NumberOfSIUFInPeriod"=dword:00000000
"PeriodInNanoSeconds"=-

; Disable store my activity history on this device
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\System]
"PublishUserActivities"=dword:00000000

; Disable all search suggestions
[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\SearchSettings]
"SafeSearchMode"=dword:00000000
"IsAADCloudSearchEnabled"=dword:00000000
"IsMSACloudSearchEnabled"=dword:00000000
"IsWebSuggestionsEnabled"=dword:00000000
"IsStoreSuggestionsEnabled"=dword:00000000
"IsDynamicSearchBoxEnabled"=dword:00000000
"IsDeviceSearchHistoryEnabled"=dword:00000000

; Disable notifications
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\PushNotifications]
"ToastEnabled"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\SystemSettings\AccountNotifications]
"EnableAccountNotifications"=dword:00000000

[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\Notifications\Settings]
"NOC_GLOBAL_SETTING_ALLOW_TOASTS_ABOVE_LOCK"=dword:00000000
"NOC_GLOBAL_SETTING_ALLOW_CRITICAL_TOASTS_ABOVE_LOCK"=dword:00000000
"NOC_GLOBAL_SETTING_ALLOW_NOTIFICATION_SOUND"=dword:00000000
"NOC_GLOBAL_SETTING_SUPRESS_TOASTS_WHILE_DUPLICATING"=dword:00000000
"NOC_GLOBAL_SETTING_ALLOW_ACTION_CENTER_ABOVE_LOCK"=dword:00000000
"NOC_GLOBAL_SETTING_HIDE_NOTIFICATION_CONTENT"=dword:00000000
"NOC_GLOBAL_SETTING_TOASTS_ENABLED"=dword:00000000
"NOC_GLOBAL_SETTING_BADGE_ENABLED"=dword:00000000
"NOC_GLOBAL_SETTING_GLEAM_ENABLED"=dword:00000000
"NOC_GLOBAL_SETTING_ALLOW_HMD_NOTIFICATIONS"=dword:00000000
"NOC_GLOBAL_SETTING_ALLOW_CONTROL_CENTER_ABOVE_LOCK"=dword:00000000

; Disable subscribed content
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager]
"SubscribedContent-338389Enabled"=dword:00000000
"SubscribedContent-338388Enabled"=dword:00000000
"SubscribedContent-310093Enabled"=dword:00000000
"SubscribedContent-338393Enabled"=dword:00000000
"SubscribedContent-353694Enabled"=dword:00000000
"SubscribedContent-353696Enabled"=dword:00000000
"SubscribedContent-353698Enabled"=dword:00000000
"SubscribedContent-338387Enabled"=dword:00000000
"SubscribedContent-314563Enabled"=dword:00000000
"SubscribedContent-314559Enabled"=dword:00000000
"SubscribedContent-202914Enabled"=dword:00000000
"SubscribedContent-280810Enabled"=dword:00000000
"SubscribedContent-280811Enabled"=dword:00000000
"SubscribedContent-280815Enabled"=dword:00000000
"SubscribedContent-310091Enabled"=dword:00000000
"SubscribedContent-88000045Enabled"=dword:00000000
"SubscribedContent-88000161Enabled"=dword:00000000
"SubscribedContent-88000163Enabled"=dword:00000000
"SubscribedContent-88000165Enabled"=dword:00000000
"SubscribedContent-88000325Enabled"=dword:00000000
"SubscribedContent-88000326Enabled"=dword:00000000
"SubscribedContent-338380Enabled"=dword:00000000
"SubscribedContent-338382Enabled"=dword:00000000
"SubscribedContent-338381Enabled"=dword:00000000
"SubscribedContent-338386Enabled"=dword:00000000
"SubscribedContent-353697Enabled"=dword:00000000
"SubscribedContent-353695Enabled"=dword:00000000
"SubscribedContent-88000106Enabled"=dword:00000000
"SubscribedContent-88000105Enabled"=dword:00000000
"SubscribedContent-314566Enabled"=dword:00000000
"SubscribedContent-314567Enabled"=dword:00000000
"SubscribedContent-310094Enabled"=dword:00000000
"SubscribedContent-280812Enabled"=dword:00000000
"SubscribedContent-310092Enabled"=dword:00000000
"SubscribedContent-280814Enabled"=dword:00000000
"SubscribedContent-202913Enabled"=dword:00000000
"SubscribedContent-314562Enabled"=dword:00000000
"SubscribedContent-314558Enabled"=dword:00000000
"SubscribedContent-88000531Enabled"=dword:00000000
"SubscribedContent-88000530Enabled"=dword:00000000
"SubscribedContent-353699Enabled"=dword:00000000
"SubscribedContent-88000044Enabled"=dword:00000000
"SubscribedContent-280797Enabled"=dword:00000000
"SubscribedContent-280817Enabled"=dword:00000000
"SubscribedContent-88000162Enabled"=dword:00000000
"SubscribedContent-88000164Enabled"=dword:00000000
"SubscribedContent-88000166Enabled"=dword:00000000
"SystemPaneSuggestionsEnabled"=dword:00000000
"OemPreInstalledAppsEnabled"=dword:00000000
"PreInstalledAppsEnabled"=dword:00000000
"SilentInstalledAppsEnabled"=dword:00000000
"SoftLandingEnabled"=dword:00000000
"ContentDeliveryAllowed"=dword:00000000
"PreInstalledAppsEverEnabled"=dword:00000000
"SubscribedContentEnabled"=dword:00000000
"SubscribedContent-LocksreenEnabled"=dword:00000000

[-HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager\Subscriptions]

; Remove logons
[-HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run]

[-HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Run]

; Disable magnifier settings
[HKEY_CURRENT_USER\SOFTWARE\Microsoft\ScreenMagnifier]
"FollowCaret"=dword:00000000
"FollowNarrator"=dword:00000000
"FollowMouse"=dword:00000000
"FollowFocus"=dword:00000000

; Disable narrator settings
[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Narrator]
"IntonationPause"=dword:00000000
"ReadHints"=dword:00000000
"ErrorNotificationType"=dword:00000000
"EchoChars"=dword:00000000
"EchoWords"=dword:00000000

[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Narrator\NarratorHome]
"MinimizeType"=dword:00000000
"AutoStart"=dword:00000000

[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Narrator\NoRoam]
"EchoToggleKeys"=dword:00000000

; Disable narrator
[HKEY_CURRENT_USER\Software\Microsoft\Narrator\NoRoam]
"DuckAudio"=dword:00000000
"WinEnterLaunchEnabled"=dword:00000000
"ScriptingEnabled"=dword:00000000
"OnlineServicesEnabled"=dword:00000000
"CheckForScriptsEnabled"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Narrator]
"NarratorCursorHighlight"=dword:00000000
"CoupleNarratorCursorKeyboard"=dword:00000000

; Disable driver searching
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\DriverSearching]
"SearchOrderConfig"=dword:00000000

; Disable automatic maintenance
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Schedule\Maintenance]
"MaintenanceDisabled"=dword:00000001

; Disable use my sign-in info after restart
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System]
"DisableAutomaticRestartSignOn"=dword:00000001

; Disable automatically update maps
[HKEY_LOCAL_MACHINE\SYSTEM\Maps]
"AutoUpdateEnabled"=dword:00000000

; Alt-tab open windows only
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"MultiTaskingAltTabFilter"=dword:00000003

; Show hidden files
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"Hidden"=dword:00000001

; Remove wallpaper
[HKEY_CURRENT_USER\Control Panel\Desktop]
"WallPaper"=""

; Set background color to black
[HKEY_CURRENT_USER\Control Panel\Colors]
"Background"="0 0 0"

; Disable finish setting up your device
[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\UserProfileEngagement]
"ScoobeSystemSettingEnabled"=dword:00000000

; Disable language hotkey
[HKEY_CURRENT_USER\Keyboard Layout\Toggle]
"Language Hotkey"="3"
"Hotkey"="3"
"Layout Hotkey"="3"

; Disable language bar
[HKEY_CURRENT_USER\SOFTWARE\Microsoft\CTF\LangBar]
"ExtraIconsOnMinimized"=dword:00000000
"Label"=dword:00000000
"ShowStatus"=dword:00000003
"Transparency"=dword:000000ff

; Disable lock screen image
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\System]
"DisableLogonBackgroundImage"=dword:00000001

; Disable search web results
[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\Search]
"BingSearchEnabled"=dword:00000000

[HKEY_CURRENT_USER\SOFTWARE\Policies\Microsoft\Windows\Explorer]
"DisableSearchBoxSuggestions"=dword:00000001

; Disable autoplay
[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\AutoplayHandlers]
"DisableAutoplay"=dword:00000001

; Task manager always on top

; Disable web search
[HKEY_LOCAL_MACHINE\Software\Policies\Microsoft\Windows\Windows Search]
"ConnectedSearchUseWeb"=dword:00000000
"DisableWebSearch"=dword:00000001

; Disable co installers
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Device Installer]
"DisableCoInstallers"=dword:00000001

; Disable Windows automatic folder type
[HKEY_CURRENT_USER\SOFTWARE\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags\AllFolders\Shell]
"FolderType"="NotSpecified"

; Disable Windows spotlight
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\Settings]
"EnabledState"=dword:00000000

; Disable last access time
[HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\FileSystem]
"NtfsDisableLastAccessUpdate"=dword:00000001

; Respect power modes search indexer

; Disable fault tolerant heap
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\FTH]
"Enabled"=dword:00000000

; Increase icon cache size
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer]
"MaxCachedIcons"="4096"

; More info on blue screen of death
[HKEY_LOCAL_MACHINE\System\CurrentControlSet\Control\CrashControl]
"DisplayParameters"=dword:00000001

; Enable long paths
[HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\FileSystem]
"LongPathsEnabled"=dword:00000001

; Black PowerShell console
[HKEY_CURRENT_USER\Console\%SystemRoot%_System32_WindowsPowerShell_v1.0_powershell.exe]
"ScreenColors"=dword:0000000F
"ColorTable06"=dword:00ffffff
"ColorTable15"=dword:00ffffff
"ColorTable00"=dword:00000000
"FaceName"="Consolas"

[HKEY_CURRENT_USER\Console\%SystemRoot%_system32_cmd.exe]
"ColorTable07"=dword:00ffffff
"ColorTable00"=dword:00000000

; Disable Windows platform binary table
[HKEY_LOCAL_MACHINE\SYSTEM\ControlSet001\Control\Session Manager]
"DisableWpbtExecution"=dword:00000001

; No web services in explorer
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer]
"NoWebServices"=dword:00000001

; No document history tracking
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer]
"NoRecentDocsHistory"=dword:00000001
"ClearRecentDocsOnExit"=dword:00000001

; Disable low disk space checks
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer]
"NoLowDiskSpaceChecks"=dword:00000001

; Disable publish to web
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer]
"NoPublishingWizard"=dword:00000001

; Disable home page in settings
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer]
"SettingsPageVisibility"="hide:home;"

; Show all taskbar icons
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer]
"EnableAutoTray"=dword:00000000

[HKEY_CURRENT_USER\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\TrayNotify]
"SystemTrayChevronVisibility"=dword:00000000

; Disable track my device
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\MdmCommon\SettingValues]
"LocationSyncEnabled"=dword:00000000

; Disable personalized offers
[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\Privacy]
"TailoredExperiencesWithDiagnosticDataEnabled"=dword:00000000

[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\CPSS\Store\TailoredExperiencesWithDiagnosticDataEnabled]
"Value"=dword:00000000

; Disable data collection
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection]
"AllowTelemetry"=dword:00000001
"MaxTelemetryAllowed"=dword:00000001

[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CPSS\Store\AllowTelemetry]
"Value"=dword:00000001

; Disable start menu recommended section
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"Start_IrisRecommendations"=dword:00000000
"Start_AccountNotifications"=dword:00000000

[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\PolicyManager\current\device\Start]
"HideRecommendedSection"=dword:00000001

[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\PolicyManager\current\device\Education]
"IsEducationEnvironment"=dword:00000001

[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Explorer]
"HideRecommendedSection"=dword:00000001

; Set start menu apps view to list
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Start]
"AllAppsViewMode"=dword:00000002

; Disable explorer open in new tab
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer]
"OpenFolderInNewTab"=dword:00000000

; Disable sleep study
[HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Session Manager\Power]
"SleepStudyDisabled"=dword:00000001

; Disable use view + menu as guide button in apps
[HKEY_CURRENT_USER\Software\Microsoft\GameBar]
"GamepadNexusChordEnabled"=dword:00000000

; Disable drag tray
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CDP]
"DragTrayEnabled"=dword:00000000

[HKEY_LOCAL_MACHINE\SYSTEM\ControlSet001\Control\FeatureManagement\Overrides\14\3895955085]
"EnabledState"=dword:00000001

; Disable device usage
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudExperienceHost\Intent\business]
"Intent"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudExperienceHost\Intent\creative]
"Intent"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudExperienceHost\Intent\developer]
"Intent"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudExperienceHost\Intent\DeviceMetaDataBackup]
"Intent"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudExperienceHost\Intent\entertainment]
"Intent"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudExperienceHost\Intent\family]
"Intent"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudExperienceHost\Intent\gaming]
"Intent"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudExperienceHost\Intent\IntroIneligible]
"Intent"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudExperienceHost\Intent\IntroPostponed]
"Intent"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudExperienceHost\Intent\IntroSkipped]
"Intent"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudExperienceHost\Intent\OffDeviceConsent]
"Intent"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudExperienceHost\Intent\schoolwork]
"Intent"=dword:00000000

; Disable store settings

; Disable app actions

; Disable Windows backup
[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\SettingSync]
"DisableAccessibilitySettingSync"=dword:00000002
"DisableAccessibilitySettingSyncUserOverride"=dword:00000001
"DisableAppSyncSettingSync"=dword:00000002
"DisableAppSyncSettingSyncUserOverride"=dword:00000001
"DisableApplicationSettingSync"=dword:00000002
"DisableApplicationSettingSyncUserOverride"=dword:00000001
"DisableCredentialsSettingSync"=dword:00000002
"DisableCredentialsSettingSyncUserOverride"=dword:00000001
"DisableDesktopThemeSettingSync"=dword:00000002
"DisableDesktopThemeSettingSyncUserOverride"=dword:00000001
"DisableLanguageSettingSync"=dword:00000002
"DisableLanguageSettingSyncUserOverride"=dword:00000001
"DisablePersonalizationSettingSync"=dword:00000002
"DisablePersonalizationSettingSyncUserOverride"=dword:00000001
"DisableSettingSync"=dword:00000002
"DisableSettingSyncUserOverride"=dword:00000001
"DisableStartLayoutSettingSync"=dword:00000002
"DisableStartLayoutSettingSyncUserOverride"=dword:00000001
"DisableSyncOnPaidNetwork"=dword:00000001
"DisableWebBrowserSettingSync"=dword:00000002
"DisableWebBrowserSettingSyncUserOverride"=dword:00000001
"DisableWindowsSettingSync"=dword:00000002
"DisableWindowsSettingSyncUserOverride"=dword:00000001
"EnableWindowsBackup"=dword:00000000

; Disable jump list when hovering inactive apps
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"JumplistOnHover"=dword:00000000

; Disable do not disturb
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.donotdisturb.quietmoment$quietmomentlist\windows.data.donotdisturb.quietmoment$quietmomentpresentation]
"Data"=hex(3):43,42,01,00,0A,02,01,00,2A,06,E2,F3,AA,CC,06,2A,2B,0E,5A,43,\
42,01,00,C2,0A,01,D2,1E,26,4D,00,69,00,63,00,72,00,6F,00,73,00,6F,00,66,00,\
74,00,2E,00,51,00,75,00,69,00,65,00,74,00,48,00,6F,00,75,00,72,00,73,00,50,\
00,72,00,6F,00,66,00,69,00,6C,00,65,00,2E,00,41,00,6C,00,61,00,72,00,6D,00,\
73,00,4F,00,6E,00,6C,00,79,00,CA,50,00,00,00,00,00

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.donotdisturb.quietmoment$quietmomentlist\windows.data.donotdisturb.quietmoment$quietmomentgame]
"Data"=hex(3):43,42,01,00,0A,02,01,00,2A,06,E1,F3,AA,CC,06,2A,2B,0E,5E,43,\
42,01,00,C2,0A,01,D2,1E,28,4D,00,69,00,63,00,72,00,6F,00,73,00,6F,00,66,00,\
74,00,2E,00,51,00,75,00,69,00,65,00,74,00,48,00,6F,00,75,00,72,00,73,00,50,\
00,72,00,6F,00,66,00,69,00,6C,00,65,00,2E,00,50,00,72,00,69,00,6F,00,72,00,\
69,00,74,00,79,00,4F,00,6E,00,6C,00,79,00,CA,50,00,00,00,00,00

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.donotdisturb.quietmoment$quietmomentlist\windows.data.donotdisturb.quietmoment$quietmomentfullscreen]
"Data"=hex(3):43,42,01,00,0A,02,01,00,2A,06,E0,F3,AA,CC,06,2A,2B,0E,5A,43,\
42,01,00,C2,0A,01,D2,1E,26,4D,00,69,00,63,00,72,00,6F,00,73,00,6F,00,66,00,\
74,00,2E,00,51,00,75,00,69,00,65,00,74,00,48,00,6F,00,75,00,72,00,73,00,50,\
00,72,00,6F,00,66,00,69,00,6C,00,65,00,2E,00,41,00,6C,00,61,00,72,00,6D,00,\
73,00,4F,00,6E,00,6C,00,79,00,CA,50,00,00,00,00,00

[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CloudStore\Store\DefaultAccount\Current\default$windows.data.donotdisturb.quietmoment$quietmomentlist\windows.data.donotdisturb.quietmoment$quietmomentpostoobe]
"Data"=hex(3):43,42,01,00,0A,02,01,00,2A,06,DF,F3,AA,CC,06,2A,2B,0E,5E,43,\
42,01,00,C2,0A,01,D2,1E,28,4D,00,69,00,63,00,72,00,6F,00,73,00,6F,00,66,00,\
74,00,2E,00,51,00,75,00,69,00,65,00,74,00,48,00,6F,00,75,00,72,00,73,00,50,\
00,72,00,6F,00,66,00,69,00,6C,00,65,00,2E,00,50,00,72,00,69,00,6F,00,72,00,\
69,00,74,00,79,00,4F,00,6E,00,6C,00,79,00,CA,50,00,00,00,00,00

; Disable dynamic lock
[HKEY_CURRENT_USER\Software\Microsoft\Windows NT\CurrentVersion\Winlogon]
"EnableGoodbye"=dword:00000000

; Disable sticky keys
[HKEY_CURRENT_USER\Control Panel\Accessibility\StickyKeys]
"Flags"="26"

; Disable filter keys
[HKEY_CURRENT_USER\Control Panel\Accessibility\Keyboard Response]
"AutoRepeatDelay"="0"
"AutoRepeatRate"="0"
"DelayBeforeAcceptance"="0"
"Flags"="26"

; Expand calendar

; Show big clock in notification center
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"ShowClockInNotificationCenter"=dword:00000001

; Enable file explorer prelaunch
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"ShouldPrelaunchFileExplorer"=dword:00000001

; Remove resume from taskbar
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"IsEnabled"=dword:00000000

; Disable show me suggested apps in share
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CDP]
"EnablePromotionalAppsForShare"=dword:00000000

; Increase wallpaper quality
[HKEY_CURRENT_USER\Control Panel\Desktop]
"JPEGImportQuality"=dword:00000064

; Disable automatic troubleshooting
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsMitigation]
"UserPreference"=dword:00000001

; Disable write with fingertip
[HKEY_CURRENT_USER\Software\Microsoft\TabletTip\EmbeddedInkControl]
"EnableInkingWithTouch"=dword:00000000

; Disable share window from taskbar
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"TaskbarSn"=dword:00000000

; Disable small taskbar buttons
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"IconSizePreference"=dword:00000001

; Disable touch keyboard
[HKEY_CURRENT_USER\Software\Microsoft\TabletTip\1.7]
"EnableAutoShiftEngage"=dword:00000000
"EnableDoubleTapSpace"=dword:00000000
"EnableKeyAudioFeedback"=dword:00000000
"TouchKeyboardTapInvoke"=dword:00000000
"TipbandDesiredVisibility"=dword:00000000

[HKEY_CURRENT_USER\Software\Microsoft\input\Settings]
"IsVoiceTypingKeyEnabled"=dword:00000000

; Disable auto correction
[HKEY_CURRENT_USER\Software\Microsoft\TabletTip\1.7]
"EnableAutocorrection"=dword:00000000

; Disable touch indicator
[HKEY_CURRENT_USER\Control Panel\Cursors]
"ContactVisualization"=dword:00000000
"GestureVisualization"=dword:00000018

; Disable keyboard shortcut for contrast themes
[HKEY_CURRENT_USER\Control Panel\Accessibility\HighContrast]
"Flags"="4128"

; Disable notification for sticky, filter or toggle keys
[HKEY_CURRENT_USER\Control Panel\Accessibility]
"Sound on Activation"=dword:00000000
"Warning Sounds"=dword:00000000

; Disable USB error notifications
[HKEY_CURRENT_USER\Software\Microsoft\Shell\USB]
"NotifyOnUsbErrors"=dword:00000000

; Disable delivery optimization
[HKEY_USERS\S-1-5-20\Software\Microsoft\Windows\CurrentVersion\DeliveryOptimization\Settings]
"DownloadMode"=dword:00000000

[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization]
"DODownloadMode"=dword:00000000

; Disable XBOX mode
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\GamingConfiguration]
"GamingHomeApp"=""

; Enable last open window in taskbar
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"LastActiveClick"=dword:00000001

; Hide removable drives from navigation pane
[-HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Desktop\NameSpace\DelegateFolders\{F5FB2C77-0E2F-4A16-A381-3E560C68BC83}]

; Disable Priority Notifications

; Minimize keyboard repeat delay
[HKEY_CURRENT_USER\Control Panel\Keyboard]
"KeyboardDelay"="0"

; Small start menu size
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Start]
"StartMenuSize"=dword:00000001

; Disable HelpPane.exe in safemode
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\HelpPane.exe]
"Debugger"="systray.exe"

; Disable show sync provider notifications
[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"ShowSyncProviderNotifications"=dword:00000000

; Disable use Sharing Wizard
[HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\Advanced]
"SharingWizardOn"=dword:00000000

; Disable Toggle Keys shortcut
[HKEY_CURRENT_USER\Control Panel\Accessibility\ToggleKeys]
"Flags"="58"

; Disable allow themes to change desktop icons
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes]
"ThemeChangesDesktopIcons"=dword:00000000

; Disable automatically download maufacturers apps for devices
[HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Device Metadata]
"PreventDeviceMetadataFromNetwork"=dword:00000001

[HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\Device Metadata]
"PreventDeviceMetadataFromNetwork"=dword:00000001

; Disable auto read/scan in Ease of Access Center
[HKEY_CURRENT_USER\Software\Microsoft\Ease of Access]
"selfscan"=dword:00000000
"selfvoice"=dword:00000000

; Disable visual warning for Sound Sentry
[HKEY_CURRENT_USER\Control Panel\Accessibility\SoundSentry]
"WindowsEffect"="0"

; Disable accessibility tool shortcut
[HKEY_CURRENT_USER\Control Panel\Accessibility\SlateLaunch]
"LaunchAT"=dword:00000000

; Hide Network Icon in File Explorer 
[HKEY_CURRENT_USER\Software\Classes\CLSID\{F02C1A0D-BE21-4350-88B0-7367FC96EF3C}]
"System.IsPinnedToNameSpaceTree"=dword:00000000

; Disable recently added apps in start menu
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Start]
"ShowRecentSection"=dword:00000000

; Hide start menu pinned section 
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Start]
"ShowPinnedSection"=dword:00000000

; Disable Turn off HDR on battery
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\VideoSettings]
"DisableHDROnBattery"=dword:00000000

; Set Control Panel view to large icons
[HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\ControlPanel]
"StartupPage"=dword:00000001
'@

# Telemetry policy rows from upstream gpTweaks (gpTel). Service starts are handled separately below.
$TelemetryRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Explorer' 'DisableGraphRecentItems' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\System' 'AllowClipboardHistory' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\System' 'AllowCrossDeviceClipboard' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableActivityFeed' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\System' 'PublishUserActivities' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\System' 'UploadUserActivities' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo' 'DisabledByGroupPolicy' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting' 'DontSendAdditionalData' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowDeviceNameInTelemetry' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableCloudOptimizedContent' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsConsumerFeatures' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableTailoredExperiencesWithDiagnosticData' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection' 'AllowTelemetry' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection' 'MaxTelemetryAllowed' 0 'DWord'
    New-Tweak 'HKLM\System\ControlSet001\Control\WMI\Autologger\Diagtrack-Listener' 'Start' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\AppV\CEIP' 'CEIPEnable' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\SQMClient\Windows' 'CEIPEnable' 0 'DWord'
    New-Tweak 'HKCU\Control Panel\International\User Profile' 'HttpAcceptLanguageOptOut' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\CPSS\DevicePolicy\AllowTelemetry' 'DefaultValue' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\CPSS\Store\AllowTelemetry' 'Value' 0 'DWord'
    New-Tweak 'HKLM\Software\Policies\Microsoft\Windows\DataCollection' 'AllowCommercialDataPipeline' 0 'DWord'
    New-Tweak 'HKLM\Software\Policies\Microsoft\Windows\DataCollection' 'LimitEnhancedDiagnosticDataWindowsAnalytics' 0 'DWord'
    New-Tweak 'HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Privacy' 'TailoredExperiencesWithDiagnosticDataEnabled' 0 'DWord'
    New-Tweak 'HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\TextInput' 'AllowLinguisticDataCollection' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\Personalization\Settings' 'AcceptedPrivacyPolicy' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\PolicyManager\current\device\Bluetooth' 'AllowAdvertising' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\PolicyManager\current\device\System' 'AllowExperimentation' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\PolicyManager\default\Wifi\AllowAutoConnectToWiFiSenseHotspots' 'value' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\PolicyManager\default\Wifi\AllowWiFiHotSpotReporting' 'value' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\WcmSvc\wifinetworkmanager\config' 'AutoConnectAllowedOEM' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\WMDRM' 'DisableOnline' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\AppCompat' 'AITEnable' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\AppCompat' 'DisableInventory' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\AppCompat' 'DisablePCA' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\AppCompat' 'DisablePcaRecording' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\AppCompat' 'DisableScriptedDiagnosticLogging' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\AppCompat' 'DisableUAR' 1 'DWord'
    New-Tweak 'HKLM\SYSTEM\ControlSet001\Control\StorPort' 'TelemetryDeviceHealthEnabled' 0 'DWord'
    New-Tweak 'HKLM\SYSTEM\ControlSet001\Control\StorPort' 'TelemetryErrorDataEnabled' 0 'DWord'
    New-Tweak 'HKLM\SYSTEM\ControlSet001\Control\StorPort' 'TelemetryPerformanceEnabled' 0 'DWord'
)
$BiometricsRegs = @(
    New-Tweak 'HKLM\Software\Policies\Microsoft\Biometrics' 'Enabled' 0 'DWord'
)
$TelemetryServices = @('DiagTrack', 'dmwappushservice')
$CdpServices = @('CDPSvc', 'CDPUserSvc')

# Service groups from upstream disable-services. Each key is the option that switches the group on.
$ServiceGroups = [ordered]@{
    SvcOther = @('Fax', 'shpamsvc', 'RemoteRegistry', 'PhoneSvc', 'wisvc', 'TabletInputService', 'AssignedAccessManagerSvc', 'MapsBroker', 'lfsvc', 'Netlogon', 'WpcMonSvc', 'WalletService', 'whesvc', 'wuqisvc', 'WSAIFabricSvc')
    SvcExtra = @('PimIndexMaintenanceSvc', 'UnistoreSvc', 'UserDataSvc', 'SSDPSRV', 'smphost', 'RasMan', 'SstpSvc', 'RetailDemo', 'WMPNetworkSvc', 'NvTelemetryContainer')
    SvcBackground = @('OneSyncSvc', 'PcaSvc', 'TrkWks', 'InventorySvc', 'iphlpsvc', 'LanmanServer', 'cbdhsvc')
    SvcAggressive = @('WpnService', 'WpnUserService', 'DusmSvc', 'ShellHWDetection')
    SvcUpdaters = @('AdobeARMservice', 'adobeupdateservice', 'dbupdate', 'dbupdatem', 'Razer Game Scanner Service')
    SvcSysMain = @('SysMain')
    SvcDefrag = @('defragsvc')
    SvcBiometrics = @('WbioSrvc')
    SvcSmartCard = @('SCardSvr', 'ScDeviceEnum', 'SCPolicySvc')
    SvcDiagnostics = @('diagsvc', 'DPS', 'WdiServiceHost', 'WdiSystemHost', 'WerSvc', 'wercplsupport', 'diagnosticshub.standardcollector.service', 'VSStandardCollectorService150')
    SvcBluetooth = @('BTAGService', 'BthAvctpSvc', 'bthserv', 'BluetoothUserService')
    SvcPrinting = @('Spooler', 'PrintWorkflowUserSvc', 'PrintNotify')
    SvcDeliveryOpt = @('DoSvc')
    SvcRadio = @('RmSvc')
}

# Domain lists from upstream (Get-TeleDomains, Razer and ASUS blocks).
$TelemetryDomains = @(
    'v10.events.data.microsoft.com'
    'v10c.events.data.microsoft.com'
    'v10.vortex-win.data.microsoft.com'
    'watson.telemetry.microsoft.com'
    'umwatsonc.events.data.microsoft.com'
    'ceuswatcab01.blob.core.windows.net'
    'ceuswatcab02.blob.core.windows.net'
    'eaus2watcab01.blob.core.windows.net'
    'eaus2watcab02.blob.core.windows.net'
    'weus2watcab01.blob.core.windows.net'
    'weus2watcab02.blob.core.windows.net'
    'oca.telemetry.microsoft.com'
    'oca.microsoft.com'
    'kmwatsonc.events.data.microsoft.com'
    'au.vortex-win.data.microsoft.com'
    'au-v10.events.data.microsoft.com'
    'au-v20.events.data.microsoft.com'
    'eu-v10.events.data.microsoft.com'
    'eu-v20.events.data.microsoft.com'
    'in-v10.events.data.microsoft.com'
    'in-v20.events.data.microsoft.com'
    'jp-v10.events.data.microsoft.com'
    'jp-v20.events.data.microsoft.com'
    'uk.vortex-win.data.microsoft.com'
    'uk-v20.events.data.microsoft.com'
    'us4-v20.events.data.microsoft.com'
    'us5-v20.events.data.microsoft.com'
    'us-v10.events.data.microsoft.com'
    'us-v20.events.data.microsoft.com'
    'v20.events.data.microsoft.com'
)
$RazerDomains = @(
    'synapse3ui-common.razerzone.com'
    'bespoke-analytics.razerapi.com'
    'discovery.razerapi.com'
    'manifest.razerapi.com'
    'cdn.razersynapse.com'
    'assets.razerzone.com'
    'assets2.razerzone.com'
    'deals-assets-cdn.razerzone.com'
    'synapse-3-webservice.razerzone.com'
    'albedozero.razerapi.com'
    'gms.razersynapse.com'
    'fs.razersynapse.com'
    'id.razer.com'
)
$AsusDomains = @(
    'liveupdate01s.asus.com'
    'asusactivateservice.azurewebsites.net'
    'rog-live-service.asus.com'
    'dlcdn-rogboxbu1.asus.com'
    'dlcdn-rogboxbu2.asus.com'
    'mymessage.asus.com'
    'gaming-config.asus.com'
    'rog-content-platform.asus.com'
    'nomos.asus.com'
    'dlcdnrog.asus.com'
    'account.asus.com'
)

# Mouse profiles per display scaling, from upstream opNoMouseAccel. X and Y are SmoothMouse curves.
$MouseProfiles = @{
    100 = @{ Speed = '0'; T1 = '0'; T2 = '0'; X = $null; Y = $null; LogPixels = 96; PerProc = 0 }
    125 = @{ Speed = '1'; T1 = '6'; T2 = '10'; X = '00,00,00,00,00,00,00,00,00,00,10,00,00,00,00,00,00,00,20,00,00,00,00,00,00,00,30,00,00,00,00,00,00,00,40,00,00,00,00,00'; Y = '00,00,00,00,00,00,00,00,00,00,38,00,00,00,00,00,00,00,70,00,00,00,00,00,00,00,a8,00,00,00,00,00,00,00,e0,00,00,00,00,00'; LogPixels = 120; PerProc = 1 }
    150 = @{ Speed = '1'; T1 = '6'; T2 = '10'; X = '00,00,00,00,00,00,00,00,30,33,13,00,00,00,00,00,60,66,26,00,00,00,00,00,90,99,39,00,00,00,00,00,c0,cc,4c,00,00,00,00,00'; Y = '00,00,00,00,00,00,00,00,00,00,38,00,00,00,00,00,00,00,70,00,00,00,00,00,00,00,a8,00,00,00,00,00,00,00,e0,00,00,00,00,00'; LogPixels = 144; PerProc = 1 }
    175 = @{ Speed = '1'; T1 = '6'; T2 = '10'; X = '00,00,00,00,00,00,00,00,60,66,16,00,00,00,00,00,c0,cc,2c,00,00,00,00,00,20,33,43,00,00,00,00,00,80,99,59,00,00,00,00,00'; Y = '00,00,00,00,00,00,00,00,00,00,38,00,00,00,00,00,00,00,70,00,00,00,00,00,00,00,a8,00,00,00,00,00,00,00,e0,00,00,00,00,00'; LogPixels = 168; PerProc = 1 }
    200 = @{ Speed = '1'; T1 = '6'; T2 = '10'; X = '00,00,00,00,00,00,00,00,90,99,19,00,00,00,00,00,20,33,33,00,00,00,00,00,b0,cc,4c,00,00,00,00,00,40,66,66,00,00,00,00,00'; Y = '00,00,00,00,00,00,00,00,00,00,38,00,00,00,00,00,00,00,70,00,00,00,00,00,00,00,a8,00,00,00,00,00,00,00,e0,00,00,00,00,00'; LogPixels = 192; PerProc = 1 }
    225 = @{ Speed = '1'; T1 = '6'; T2 = '10'; X = '00,00,00,00,00,00,00,00,c0,cc,1c,00,00,00,00,00,80,99,39,00,00,00,00,00,40,66,56,00,00,00,00,00,00,33,73,00,00,00,00,00'; Y = '00,00,00,00,00,00,00,00,00,00,38,00,00,00,00,00,00,00,70,00,00,00,00,00,00,00,a8,00,00,00,00,00,00,00,e0,00,00,00,00,00'; LogPixels = 216; PerProc = 1 }
}

# Windows Update option data from upstream (noDriversInUpdate, opSecUpdatesOnly, oppauseUpdates).
$DriverExclusionRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\DriverSearching' 'SearchOrderConfig' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' 'ExcludeWUDriversInQualityUpdate' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\PolicyState' 'ExcludeWUDrivers' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DriverSearching' 'SearchOrderConfig' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'EnableFeaturedSoftware' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'IncludeRecommendedUpdates' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'SetAllowOptionalContent' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'ExcludeWUDriversInQualityUpdate' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'AllowTemporaryEnterpriseFeatureControl' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Device Metadata' 'PreventDeviceMetadataFromNetwork' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DeviceInstall\Settings' 'DisableSendGenericDriverNotFoundToWER' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DeviceInstall\Settings' 'DisableSendRequestAdditionalSoftwareToWER' 1 'DWord'
)
$SecurityUpdatesRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'SetAllowOptionalContent' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'DeferFeatureUpdates' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'DeferFeatureUpdatesPeriodInDays' 730 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'DeferQualityUpdates' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'DeferQualityUpdatesPeriodInDays' 730 'DWord'
)
$PauseRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'SetAllowOptionalContent' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'DeferFeatureUpdates' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'DeferFeatureUpdatesPeriodInDays' 365 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'DeferQualityUpdates' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'DeferQualityUpdatesPeriodInDays' 365 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' 'ExcludeWUDriversInQualityUpdate' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' 'ExcludeWUDriversInQualityUpdate' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Device Metadata' 'PreventDeviceMetadataFromNetwork' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DriverSearching' 'DontPromptForWindowsUpdate' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DriverSearching' 'DontSearchWindowsUpdate' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DriverSearching' 'DriverUpdateWizardWuSearchEnabled' 0 'DWord'
)
$UpdateClassifications = @('{e6cf1350-c01b-414d-a61f-263d3d4dd9f9}', '{e0789628-ce08-4437-be74-2495b842f43b}', '{b54e7d24-7add-49f4-88bb-9837d47477fb}', '{68c5b0a3-d1a6-4553-ae49-01d3a7827828}', '{b4832bd8-e735-4766-9727-7d0ffa644277}', '{28bc8804-5382-4bae-93aa-13c905f28542}', '{cd5ffd1e-e257-4a05-9d88-c83a7125d4c9}', '{0f1afbec-90ef-4651-9e37-030fedc944c8}', '{ebfc1fc5-71a4-4f7b-9aca-3b9a503104a0}', '{9920c092-3d99-4a1b-865a-673135c5a4fc}')
$UpdateTaskPaths = @('\Microsoft\Windows\InstallService\*', '\Microsoft\Windows\UpdateOrchestrator\*', '\Microsoft\Windows\UpdateAssistant\*', '\Microsoft\Windows\WaaSMedic\*', '\Microsoft\Windows\WindowsUpdate\*', '\Microsoft\WindowsUpdate\*')

# Empty Windows 11 Start menu layout (start2.bin) from upstream Unpin.ps1, base64.
$EmptyStartLayout = @(
    '4nrhSwH8TRucAIEL3m5RhU5aX0cAW7FJilySr5CE+V40mv9utV7aAZARAABc9u55'
    'LN8F4borYyXEGl8Q5+RZ+qERszeqUhhZXDvcjTF6rgdprauITLqPgMVMbSZbRsLN'
    '/O5uMjSLEr6nWYIwsMJkZMnZyZrhR3PugUhUKOYDqwySCY6/CPkL/Ooz/5j2R2hw'
    'WRGqc7ZsJxDFM1DWofjUiGjDUny+Y8UjowknQVaPYao0PC4bygKEbeZqCqRvSgPa'
    'lSc53OFqCh2FHydzl09fChaos385QvF40EDEgSO8U9/dntAeNULwuuZBi7BkWSIO'
    'mWN1l4e+TZbtSJXwn+EINAJhRHyCSNeku21dsw+cMoLorMKnRmhJMLvE+CCdgNKI'
    'aPo/Krizva1+bMsI8bSkV/CxaCTLXodb/NuBYCsIHY1sTvbwSBRNMPvccw43RJCU'
    'KZRkBLkCVfW24ANbLfHXofHDMLxxFNUpBPSgzGHnueHknECcf6J4HCFBqzvSH1Tj'
    'Q3S6J8tq2yaQ+jFNkxGRMushdXNNiTNjDFYMJNvgRL2lu606PZeypEjvPg7SkGR2'
    '7a42GDSJ8n6HQJXFkOQPJ1mkU4qpA78U+ZAo9ccw8XQPPqE1eG7wzMGihTWfEMVs'
    'K1nsKyEZCLYFmKwYqdIF0somFBXaL/qmEHxwlPCjwRKpwLOue0Y8fgA06xk+DMti'
    'zWahOZNeZ54MN3N14S22D75riYEccVe3CtkDoL+4Oc2MhVdYEVtQcqtKqZ+DmmoI'
    '5BqkECeSHZ4OCguheFckK5Eq5Yf0CKRN+RY2OJ0ZCPUyxQnWdnOi9oBcZsz2NGzY'
    'g8ifO5s5UGscSDMQWUxPJQePDh8nPUittzJ+iplQqJYQ/9p5nKoDukzHHkSwfGms'
    '1GiSYMUZvaze7VSWOHrgZ6dp5qc1SQy0FSacBaEu4ziwx1H7w5NZj+zj2ZbxAZhr'
    '7Wfvt9K1xp58H66U4YT8Su7oq5JGDxuwOEbkltA7PzbFUtq65m4P4LvS4QUIBUqU'
    '0+JRyppVN5HPe11cCPaDdWhcr3LsibWXQ7f0mK8xTtPkOUb5pA2OUIkwNlzmwwS1'
    'Nn69/13u7HmPSyofLck77zGjjqhSV22oHhBSGEr+KagMLZlvt9pnD/3I1R1BqItW'
    'KF3woyb/QizAqScEBsOKj7fmGA7f0KKQkpSpenF1Q/LNdyyOc77wbu2aywLGLN7H'
    'BCdwwjjMQ43FHSQPCA3+5mQDcfhmsFtORnRZWqVKwcKWuUJ7zLEIxlANZ7rDcC30'
    'FKmeUJuKk0Upvhsz7UXzDtNmqYmtg6vY/yPtG5Cc7XXGJxY2QJcbg1uqYI6gKtue'
    '00Mfpjw7XpUMQbIW9rXMA9PSWX6h2ln2TwlbrRikqdQXACZyhtuzSNLK7ifSqw4O'
    'JcZ8JrQ/xePmSd0z6O/MCTiUTFwG0E6WS1XBV1owOYi6jVif1zg75DTbXQGTNRvK'
    'KarodfnpYg3sgTe/8OAI1YSwProuGNNh4hxK+SmljqrYmEj8BNK3MNCyIskCcQ4u'
    'cyoJJHmsNaGFyiKp1543PktIgcs8kpF/SN86/SoB/oI7KECCCKtHNdFV8p9HO3t8'
    '5OsgGUYgvh7Z/Z+P7UGgN1iaYn7El9XopQ/XwK9zc9FBr73+xzE5Hh4aehNVIQdM'
    'Mb+Rfm11R0Jc4WhqBLCC3/uBRzesyKUzPoRJ9IOxCwzeFwGQ202XVlPvklXQwgHx'
    'BfEAWZY1gaX6femNGDkRldzImxF87Sncnt9Y9uQty8u0IY3lLYNcAFoTobZmFkAQ'
    'vuNcXxObmHk3rZNAbRLFsXnWUKGjuK5oP2TyTNlm9fMmnf/E8deez3d8KOXW9YMZ'
    'DkA/iElnxcCKUFpwI+tWqHQ0FT96sgIP/EyhhCq6o/RnNtZvch9zW8sIGD7Lg0cq'
    'SzPYghZuNVYwr90qt7UDekEei4CHTzgWwlSWGGCrP6Oxjk1Fe+KvH4OYwEiDwyRc'
    'l7NRJseqpW1ODv8c3VLnTJJ4o3QPlAO6tOvon7vA1STKtXylbjWARNcWuxT41jtC'
    'CzrAroK2r9bCij4VbwHjmpQnhYbF/hCE1r71Z5eHdWXqpSgIWeS/1avQTStsehwD'
    '2+NGFRXI8mwLBLQN/qi8rqmKPi+fPVBjFoYDyDc35elpdzvqtN/mEp+xDrnAbwXU'
    'yfhkZvyo2+LXFMGFLdYtWTK/+T/4n03OJH1gr6j3zkoosewKTiZeClnK/qfc8YLw'
    'bCdwBm4uHsZ9I14OFCepfHzmXp9nN6a3u0sKi4GZpnAIjSreY4rMK8c+0FNNDLi5'
    'DKuck7+WuGkcRrB/1G9qSdpXqVe86uNojXk9P6TlpXyL/noudwmUhUNTZyOGcmhJ'
    'EBiaNbT2Awx5QNssAlZFuEfvPEAixBz476U8/UPb9ObHbsdcZjXNV89WhfYX04DM'
    '9qcMhCnGq25sJPc5VC6XnNHpFeWhvV/edYESdeEVwxEcExKEAwmEZlGJdxzoAH+K'
    'Y+xAZdgWjPPL5FaYzpXc5erALUfyT+n0UTLcjaR4AKxLnpbRqlNzrWa6xqJN9NwA'
    '+xa38I6EXbQ5Q2kLcK6qbJAbkEL76WiFlkc5mXrGouukDvsjYdxG5Rx6OYxb41Ep'
    '1jEtinaNfXwt/JiDZxuXCMHdKHSH40aZCRlwdAI1C5fqoUkgiDdsxkEq+mGWxMVE'
    'Zd0Ch9zgQLlA6gYlK3gt8+dr1+OSZ0dQdp3ABqb1+0oP8xpozFc2bK3OsJvucpYB'
    'OdmS+rfScY+N0PByGJoKbdNUHIeXv2xdhXnVjM5G3G6nxa3x8WFMJsJs2ma1xRT1'
    '8HKqjX9Ha072PD8Zviu/bWdf5c4RrphVqvzfr9wNRpfmnGOoOcbkRE4QrL5CqrPb'
    'VRujOBMPGAxNlvwq0w1XDOBDawZgK7660yd4MQFZk7iyZgUSXIo3ikleRSmBs+Mt'
    'r+3Og54Cg9QLPHbQQPmiMsu21IJUh0rTgxMVBxNUNbUaPJI1lmbkTcc7HeIk0Wtg'
    'RxwYc8aUn0f/V//c+2ZAlM6xmXmj6jIkOcfkSBd0B5z63N4trypD3m+w34bZkV1I'
    'cQ8h7SaUUqYO5RkjStZbvk2IDFSPUExvqhCstnJf7PZGilbsFPN8lYqcIvDZdaAU'
    'MunNh6f/RnhFwKHXoyWtNI6yK6dm1mhwy+DgPlA2nAevO+FC7Vv98Sl9zaVjaPPy'
    '3BRyQ6kISCL065AKVPEY0ULHqtIyfU5gMvBeUa5+xbU+tUx4ZeP/BdB48/LodyYV'
    'kkgqTafVxCvz4vgmPbnPjm/dlRbVGbyygN0Noq8vo2Ea8Z5zwO32coY2309AC7wv'
    'Pp2wJZn6LKRmzoLWJMFm1A1Oa4RUIkEpA3AAL+5TauxfawpdtTjicoWGQ5gGNwum'
    '+evTnGEpDimE5kUU6uiJ0rotjNpB52I+8qmbgIPkY0Fwwal5Z5yvZJ8eepQjvdZ2'
    'UcdvlTS8oA5YayGi+ASmnJSbsr/v1OOcLmnpwPI+hRgPP+Hwu5rWkOT+SDomF1TO'
    'n/k7NkJ967X0kPx6XtxTPgcG1aKJwZBNQDKDP17/dlZ869W3o6JdgCEvt1nIOPty'
    'lGgvGERC0jCNRJpGml4/py7AtP0WOxrs+YS60sPKMATtiGzp34++dAmHyVEmelhK'
    'apQBuxFl6LQN33+2NNn6L5twI4IQfnm6Cvly9r3VBO0Bi+rpjdftr60scRQM1qw+'
    '9dEz4xL9VEL6wrnyAERLY58wmS9Zp73xXQ1mdDB+yKkGOHeIiA7tCwnNZqClQ8Mf'
    'RnZIAeL1jcqrIsmkQNs4RTuE+ApcnE5DMcvJMgEd1fU3JDRJbaUv+w7kxj4/+G5b'
    'IU2bfh52jUQ5gOftGEFs1LOLj4Bny2XlCiP0L7XLJTKSf0t1zj2ohQWDT5BLo0EV'
    '5rye4hckB4QCiNyiZfavwB6ymStjwnuaS8qwjaRLw4JEeNDjSs/JC0G2ewulUyHt'
    'kEobZO/mQLlhso2lnEaRtK1LyoD1b4IEDbTYmjaWKLR7J64iHKUpiQYPSPxcWyei'
    'o4kcyGw+QvgmxGaKsqSBVGogOV6YuEyoaM0jlfUmi2UmQkju2iY5tzCObNQ41nsL'
    'dKwraDrcjrn4CAKPMMfeUSvYWP559EFfDhDSK6Os6Sbo8R6Zoa7C2NdAicA1jPbt'
    '5ENSrVKf7TOrthvNH9vb1mZC1X2RBmriowa/iT+LEbmQnAkA6Y1tCbpzvrL+cX8K'
    'pUTOAovaiPbab0xzFP7QXc1uK0XA+M1wQ9OF3XGp8PS5QRgSTwMpQXW2iMqihYPv'
    'Hu6U1hhkyfzYZzoJCjVsY2xghJmjKiKEfX0w3RaxfrJkF8ePY9SexnVUNXJ1654/'
    'PQzDKsW58Au9QpIH9VSwKNpv003PksOpobM6G52ouCFOk6HFzSLfnlGZW0yyUQL3'
    'RRyEE2PP0LwQEuk2gxrW8eVy9elqn43S8CG2h2NUtmQULc/IeX63tmCOmOS0emW9'
    '66EljNdMk/e5dTo5XplTJRxRydXcQpgy9bQuntFwPPoo0fXfXlirKsav2rPSWayw'
    'KQK4NxinT+yQh//COeQDYkK01urc2G7SxZ6H0k6uo8xVp9tDCYqHk/lbvukoN0RF'
    'tUI4aLWuKet1O1s1uUAxjd50ELks5iwoqLJ/1bzSmTRMifehP07sbK/N1f4hLae+'
    'jykYgzDWNfNvmPEiz0DwO/rCQTP6x69g+NJaFlmPFwGsKfxP8HqiNWQ6D3irZYcQ'
    'R5Mt2Iwzz2ZWA7B2WLYZWndRCosRVWyPdGhs7gkmLPZ+WWo/Yb7O1kIiWGfVuPNA'
    'MKmgPPjZy8DhZfq5kX20KF6uA0JOZOciXhc0PPAUEy/iQAtzSDYjmJ8HR7l4mYsT'
    'O3Mg3QibMK8MGGa4tEM8OPGktAV5B2J2QOe0f1r3vi3QmM+yukBaabwlJ+dUDQGm'
    '+Ll/1mO5TS+BlWMEAi13cB5bPRsxkzpabxq5kyQwh4vcMuLI0BOIfE2pDKny5jhW'
    '0C4zzv3avYaJh2ts6kvlvTKiSMeXcnK6onKHT89fWQ7Hzr/W8QbR/GnIWBbJMoTc'
    'WcgmW4fO3AC+YlnLVK4kBmnBmsLzLh6M2LOabhxKN8+0Oeoouww7g0HgHkDyt+MS'
    '97po6SETwrdqEFslylLo8+GifFI1bb68H79iEwjXojxQXcD5qqJPxdHsA32eWV0b'
    'qXAVojyAk7kQJfDIK+Y1q9T6KI4ew4t6iauJ8iVJyClnHt8z/4cXdMX37EvJ+2BS'
    'YKHv5OAfS7/9ZpKgILT8NxghgvguLB7G9sWNHntExPtuRLL4/asYFYSAJxUPm7U2'
    'xnp35Zx5jCXesd5OlKNdmhXq519cLl0RGZfH2ZIAEf1hNZqDuKesZ2enykjFlIec'
    'hZsLvEW/pJQnW0+LFz9N3x3vJwxbC7oDgd7A2u0I69Tkdzlc6FFJcfGabT5C3eF2'
    'EAC+toIobJY9hpxdkeukSuxVwin9zuBoUM4X9x/FvgfIE0dKLpzsFyMNlO4taCLc'
    'v1zbgUk2sR91JmbiCbqHglTzQaVMLhPwd8GU55AvYCGMOsSg3p952UkeoxRSeZRp'
    'jQHr4bLN90cqNcrD3h5knmC61nDKf8e+vRZO8CVYR1eb3LsMz12vhTJGaQ4jd0Kz'
    'QyosjcB73wnE9b/rxfG1dRactg7zRU2BfBK/CHpIFJH+XztwMJxn27foSvCY6ktd'
    'uJorJvkGJOgwg0f+oHKDvOTWFO1GSqEZ5BwXKGH0t0udZyXQGgZWvF5s/ojZVcK3'
    'IXz4tKhwrI1ZKnZwL9R2zrpMJ4w6smQgipP0yzzi0ZvsOXRksQJNCn4UPLBhbu+C'
    'eFBbpfe9wJFLD+8F9EY6GlY2W9AKD5/zNUCj6ws8lBn3aRfNPE+Cxy+IKC1NdKLw'
    'eFdOGZr2y1K2IkdefmN9cLZQ/CVXkw8Qw2nOr/ntwuFV/tvJoPW2EOzRmF2XO8mQ'
    'DQv51k5/v4ZE2VL0dIIvj1M+KPw0nSs271QgJanYwK3CpFluK/1ilEi7JKDikT8X'
    'TSz1QZdkum5Y3uC7wc7paXh1rm11nwluCC7jiA=='
)

# winget package IDs. 7-Zip is installed before the NVIDIA step, which needs it.
$PackageIds = @(
    'Microsoft.VCRedist.2015+.x64'
    'Microsoft.VCRedist.2015+.x86'
    'Microsoft.DirectX'
    '7zip.7zip'
    'Mozilla.Firefox'
    'Orbmu2k.nvidiaProfileInspector'
    # Not HWiNFO: its site removes each old installer on release, and winget's link breaks until its entry catches
    # up (HTTP 404 on 13 Nov 2026, version 8.60 out, winget still on 8.54). docs/GUIDE.md says how to get it.
)
# Small tools, their own option (ToolPackages) so a download that fails never counts as a failed run. Each ID was
# checked with winget show and its installer URL answered on 15 Nov 2026. Not GPU-Z (TechPowerUp's installer URL in
# winget answers 404), not HWiNFO (see above), not CrystalDiskInfo (SourceForge refuses automated downloads), not
# Process Explorer (Sysinternals replaces its zip files in place, so winget's stored hash goes stale and winget
# refuses: exit code 0x8A150011 in the VM run of 15 Nov 2026). Autoruns is here, not in PackageIds, for the same
# reason: a stale hash must be a warning, not a failed run.
$ToolPackageIds = @(
    'CPUID.CPU-Z'
    'AntibodySoftware.WizTree'
    'Microsoft.Sysinternals.Autoruns'
)
# Installed only when an NVIDIA GPU is present.
$NvidiaOnlyPackages = @('Orbmu2k.nvidiaProfileInspector')

# NVIDIA global (Base Profile) settings for NvidiaProfile, taken over from a third party NVIDIA settings set (see NOTICE.md), imported
# with Profile Inspector's merge import so nothing else in the profile changes. Left out on purpose: G-SYNC, V-Sync and
# the frame rate limiter (people rely on them), forced antialiasing and anisotropic overrides (they override what games
# ask for), and the preferred OpenGL GPU (its value names one specific card).
$NvidiaBaseSettings = @(
    @{ Name = 'Maximum Pre-Rendered Frames'; Id = 8102046; Value = 1 }
    @{ Name = 'Preferred Refresh Rate'; Id = 6600001; Value = 1 }          # highest available
    @{ Name = 'Ultra Low Latency - CPL State'; Id = 390467; Value = 2 }     # Ultra
    @{ Name = 'Ultra Low Latency - Enabled'; Id = 277041152; Value = 1 }
    @{ Name = 'Texture Filtering - Quality'; Id = 13510289; Value = 20 }    # high performance
    @{ Name = 'Texture Filtering - Trilinear Optimization'; Id = 3066610; Value = 0 }
    @{ Name = 'Texture Filtering - Negative LOD Bias'; Id = 1686376; Value = 0 }
    @{ Name = 'Anisotropic Filter - Optimization'; Id = 8703344; Value = 1 }
    @{ Name = 'Anisotropic Filter - Sample Optimization'; Id = 15151633; Value = 1 }
    @{ Name = 'CUDA - Force P2 State'; Id = 1343646814; Value = 0 }         # keep full clocks under CUDA
    @{ Name = 'CUDA - Sysmem Fallback Policy'; Id = 283962569; Value = 1 }  # prefer no system memory fallback
    @{ Name = 'Power Management - Mode'; Id = 274197361; Value = 1 }        # prefer maximum performance
    @{ Name = 'Shader Cache - Cache Size'; Id = 11306135; Value = 4294967295 } # unlimited
    @{ Name = 'Threaded Optimization'; Id = 549528094; Value = 1 }
)
# Resizable BAR forced on for every application (NvidiaReBar), see NOTICE.md.
$NvidiaReBarSettings = @(
    @{ Name = 'rBAR - Enable'; Id = 983226; Value = 1 }
)
$NvidiaDrsDir = Join-Path $env:ProgramData 'NVIDIA Corporation\Drs'

# Apps removed by the debloat step (wildcards allowed). Anything matching $KeepApps is never removed.
$AppsToRemove = @(
    'Clipchamp.Clipchamp', 'Microsoft.BingNews', 'Microsoft.BingWeather', 'Microsoft.BingSearch',
    'Microsoft.BingFinance', 'Microsoft.BingSports', 'Microsoft.GetHelp', 'Microsoft.Getstarted',
    'Microsoft.MicrosoftOfficeHub', 'Microsoft.MicrosoftSolitaireCollection', 'Microsoft.People',
    'Microsoft.Todos', 'Microsoft.PowerAutomateDesktop', 'Microsoft.WindowsFeedbackHub',
    'Microsoft.WindowsMaps', 'Microsoft.YourPhone', 'MicrosoftWindows.CrossDevice',
    'Microsoft.ZuneMusic', 'Microsoft.ZuneVideo', 'MicrosoftTeams', 'MSTeams',
    'Microsoft.OutlookForWindows', 'Microsoft.Copilot', 'Microsoft.549981C3F5F10',
    'Microsoft.MixedReality.Portal', 'Microsoft.SkypeApp', 'Microsoft.MicrosoftJournal',
    'Microsoft.Microsoft3DViewer', 'Microsoft.3DBuilder', 'Microsoft.Print3D', 'Microsoft.OneConnect',
    'Microsoft.Wallet', 'Microsoft.MicrosoftStickyNotes', 'Microsoft.WindowsSoundRecorder',
    'Microsoft.WindowsAlarms', 'Microsoft.Windows.DevHome', 'Microsoft.MicrosoftTeamsforSurfaceHub',
    '*Spotify*', '*Disney*', '*Netflix*', '*TikTok*', '*Instagram*', '*Facebook*', '*Twitter*',
    '*LinkedIn*', '*CandyCrush*', 'king.com.*', '*AmazonPrimeVideo*', '*Amazon.com.Amazon*',
    '*Hulu*', '*Duolingo*', '*Pinterest*', '*WhatsApp*',
    # From the coverage comparison (two or more other projects remove them). Microsoft.MSPaint is Paint 3D, not Paint;
    # StartExperiencesApp is the Widgets board feed and Client.WebExperience the Widgets board itself.
    'Microsoft.WindowsCamera', 'Microsoft.windowscommunicationsapps', 'Microsoft.Messaging', 'Microsoft.MSPaint',
    'Microsoft.NetworkSpeedTest', 'Microsoft.Office.OneNote', 'Microsoft.Office.Sway', 'Microsoft.RemoteDesktop',
    'Microsoft.StartExperiencesApp', 'MicrosoftWindows.Client.WebExperience', '*PhotoshopExpress*',
    # From the VM inventory of 14 Nov 2026: Edge's in-game browser overlay, installed for new users too.
    'Microsoft.Edge.GameAssist',
    # From the CI inventory of the Windows 11 runner (14 Nov 2026): the engine behind Widgets, idle once the Widgets board
    # and its feed above are gone.
    'Microsoft.WidgetsPlatformRuntime'
)

# Never removed, whatever else is listed. Photos needs the image codec extensions kept below.
$KeepApps = @(
    'Microsoft.WindowsStore', 'Microsoft.StorePurchaseApp', 'Microsoft.Xbox*', 'Microsoft.GamingApp',
    'Microsoft.GamingServices', '*MicrosoftEdge*', 'Microsoft.Paint', 'Microsoft.Windows.Photos',
    'Microsoft.WindowsCalculator', 'Microsoft.WindowsNotepad', 'Microsoft.WindowsTerminal',
    'Microsoft.ScreenSketch', 'Microsoft.DesktopAppInstaller', 'Microsoft.SecHealthUI',
    '*ImageExtension*', '*VideoExtension*', '*MediaExtensions*'
)

# Never deleted by TaskMode Delete, whatever the profile says: no speed gain, real breakage.
# VendorServices, from the advice in tools/Explain-Processes.ps1 (checked on a ThinkPad X1 Carbon, Nov 2026). Thermal,
# power, Fn key, audio, HDCP and display colour services are never touched: laptops misbehave without them.
$VendorServicesDisable = @('LenovoVantageService', 'ImControllerService', 'SmartSense', 'EPDService', 'IntelCstService')
$VendorServicesManual = @('LenovoSmartStandby', 'LvfInstallService', 'WMIRegistrationService', 'dptftcs', 'IntelGraphicsSoftwareService')

# Startup entries RunKeys never deletes: the Windows Security tray icon (its alerts), and the VMware Tools user
# process, without which a VM loses copy and paste, resizing and guest operations.
$StartupKeepBuiltIn = @('SecurityHealth', 'VMware User Process')

$TaskKeepBuiltIn = @(
    '\Microsoft\Windows\Time Synchronization\*'
    '\Microsoft\Windows\Defrag\*'
    '\Microsoft\Windows\TPM\*'
    '\Microsoft\Windows\BitLocker\*'
    # Triggered by a Windows state notification (WNF): Task Scheduler refuses to register it again from its export
    # ("Element not found"), so deleting it could never be undone.
    '\Microsoft\Windows\Application Experience\SdbinstMergeDbTask'
    '\Microsoft\Windows\UpdateOrchestrator\StartOobeAppsScanAfterUpdate'   # same: "Element not found" on restore
    # docs/AUDIT.md A-03: deleting these stops protection or updates without a word: Defender scans, cache upkeep and
    # verification, the System Restore point schedule, certificate enrolment and renewal, and the browser updaters
    # (Edge, Google, Firefox). Telemetry tasks next to them, such as the Firefox Default Browser Agent, still go.
    '\Microsoft\Windows\Windows Defender\*'
    '\Microsoft\Windows\SystemRestore\SR'
    # This script's own task that ends the update pause (Register-PauseEndTask).
    '\FocusedTweaks\*'
    '\Microsoft\Windows\CertificateServicesClient\*'
    '\MicrosoftEdgeUpdate*'
    '\GoogleUpdateTask*'
    '\GoogleSystem\GoogleUpdater\*'
    '\Mozilla\Firefox Background Update*'
)
# Upstream sets NtfsDisableLastAccessUpdate to the legacy value 1, which current Windows replaces at boot with
# 0x80000002 (system managed, last access ON). 0x80000001 is the user managed "off" that stays (fsutil writes it).
$LastAccessRegs = @(
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Control\FileSystem' 'NtfsDisableLastAccessUpdate' -2147483647 'DWord'
)
$TimeSyncTask = @{ Path = '\Microsoft\Windows\Time Synchronization\'; Name = 'SynchronizeTime' }

# Telemetry scheduled tasks, used by -TaskMode Disable.
$TelemetryTasks = @(
    @{ Path = '\Microsoft\Windows\Application Experience\'; Name = 'Microsoft Compatibility Appraiser' }
    @{ Path = '\Microsoft\Windows\Application Experience\'; Name = 'ProgramDataUpdater' }
    @{ Path = '\Microsoft\Windows\Application Experience\'; Name = 'StartupAppTask' }
    @{ Path = '\Microsoft\Windows\Application Experience\'; Name = 'PcaPatchDbTask' }
    @{ Path = '\Microsoft\Windows\Customer Experience Improvement Program\'; Name = 'Consolidator' }
    @{ Path = '\Microsoft\Windows\Customer Experience Improvement Program\'; Name = 'UsbCeip' }
    @{ Path = '\Microsoft\Windows\Customer Experience Improvement Program\'; Name = 'KernelCeipTask' }
    @{ Path = '\Microsoft\Windows\Feedback\Siuf\'; Name = 'DmClient' }
    @{ Path = '\Microsoft\Windows\Feedback\Siuf\'; Name = 'DmClientOnScenarioDownload' }
    @{ Path = '\Microsoft\Windows\Autochk\'; Name = 'Proxy' }
    @{ Path = '\Microsoft\Windows\DiskDiagnostic\'; Name = 'Microsoft-Windows-DiskDiagnosticDataCollector' }
    @{ Path = '\Microsoft\Windows\Windows Error Reporting\'; Name = 'QueueReporting' }
)

$PowerPlanBase = 'Tweaked Performance'
$HighPerformanceGuid = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$BalancedGuid = '381b4222-f694-41f0-9685-ff5bb260df2e'
$UsbSubGuid = '2a737441-1930-4402-8d77-b2bebba308a3'
$UsbSuspendGuid = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
$UltimatePerformanceGuid = 'e9a42b02-d5df-448d-aa00-03f14749eb61'
$PowerProfiles = @{
    High   = @{
        # Ultimate Performance first (hidden scheme, present on Windows 10 1803 and later), then High Performance.
        Base     = @($UltimatePerformanceGuid, $HighPerformanceGuid)
        Settings = @(
            @('SUB_PROCESSOR', 'PROCTHROTTLEMIN', '100'),
            @('SUB_PROCESSOR', 'PROCTHROTTLEMAX', '100'),
            @('54533251-82be-4824-96c1-47b60b740d00', '0cc5b647-c1df-4637-891a-dec35c318583', '100'),  # core parking, minimum cores
            @('54533251-82be-4824-96c1-47b60b740d00', 'ea062031-0e34-4ff1-9b6d-eb1059334028', '100'),  # core parking, maximum cores
            @('54533251-82be-4824-96c1-47b60b740d00', '94d3a615-a899-4ac5-ae2b-e4d8f634367f', '1'),    # cooling policy: active
            @('SUB_DISK', 'DISKIDLE', '0'),
            @('SUB_PCIEXPRESS', 'ASPM', '0'),
            @($UsbSubGuid, $UsbSuspendGuid, '0'),                                                       # USB selective suspend off
            @($UsbSubGuid, '0853a681-27c8-4100-a2fd-82013e970683', '0'),                                # hub selective suspend timeout
            @($UsbSubGuid, 'd4e98f31-5ffe-4ce1-be31-1b38b384c009', '0'),                                # USB 3 link power management off
            @('19cbb8fa-5279-450e-9fac-8a3d5fedd0c1', '12bbebe6-58d6-4636-95bb-3217ef867c1a', '0'),   # wireless adapter: maximum performance
            @('238c9fa8-0aad-41ed-83f4-97be242c8f20', 'bd3b718a-0680-4d9d-8ab2-e1d2b4ac806d', '0')    # wake timers off
        )
    }
    Medium = @{
        Base     = @($BalancedGuid)
        Settings = @(
            @('SUB_PROCESSOR', 'PROCTHROTTLEMIN', '50'),
            @('SUB_PROCESSOR', 'PROCTHROTTLEMAX', '100'),
            @('SUB_PCIEXPRESS', 'ASPM', '1'),
            @($UsbSubGuid, $UsbSuspendGuid, '0')
        )
    }
}

# Quiet Defender: protection stays on, only reporting and notifications stop. Policy values, so -Revert restores them.
$DefenderQuietRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows Defender\Spynet' 'SpynetReporting' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows Defender\Spynet' 'SubmitSamplesConsent' 2 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\MRT' 'DontReportInfectionInformation' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows Defender\Reporting' 'DisableEnhancedNotifications' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Notifications' 'DisableNotifications' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Notifications' 'DisableEnhancedNotifications' 1 'DWord'
    # Defender's own usage telemetry and Microsoft's remote experiments and configuration for it; protection is unchanged
    # (privacy.sexy cross-check, 14 Nov 2026).
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows Defender\Features' 'DisableCoreService1DSTelemetry' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows Defender\Features' 'DisableCoreServiceECSIntegration' 1 'DWord'
)

# Debloat, beside the app removal: Windows Update's set up stage installs the new Outlook again after it was removed;
# this blocks that one updater (privacy.sexy cross-check, 14 Nov 2026).
$DebloatRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Microsoft\WindowsUpdate\Orchestrator\UScheduler_Oobe\OutlookUpdate' 'BlockedOobeUpdaters' '["MS_Outlook"]' 'String'
)

# Network adapter driver keywords (see NOTICE.md). Only keywords a driver already exposes are changed.
$NetAdapterClassKey = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
$NetPowerKeywords = @('SipsEnabled', 'ULPMode', 'GigaLite', 'EnableGreenEthernet', 'PowerSavingMode')
$NetEeeKeywords = @('AdvancedEEE', '*EEE', 'EEELinkAdvertisement')

# Spectre and Meltdown mitigations off (see NOTICE.md).
$MitigationRegs = @(
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' 'FeatureSettingsOverride' 3 'DWord'
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' 'FeatureSettingsOverrideMask' 3 'DWord'
)

# Timer resolution service (reduced from a third party service, see NOTICE.md): sets the finest timer resolution at start and holds it.
# Windows 10 2004 and later honour the request per process, so GlobalTimerResolutionRequests makes it system wide.
# A 0.5 ms timer fires about 2000 times a second, which costs battery: laptop profiles should skip this option.
$TimerServiceName = 'FocusedTimerResolution'
$TimerGlobalRegs = @(
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\kernel' 'GlobalTimerResolutionRequests' 1 'DWord'
)
$TimerServiceSource = @'
using System;
using System.Runtime.InteropServices;
using System.ServiceProcess;

public class TimerResolutionService : ServiceBase
{
    [DllImport("ntdll.dll")]
    static extern int NtQueryTimerResolution(out uint minimum, out uint maximum, out uint actual);
    [DllImport("ntdll.dll")]
    static extern int NtSetTimerResolution(uint desired, bool set, out uint current);

    public TimerResolutionService() { ServiceName = "FocusedTimerResolution"; }

    protected override void OnStart(string[] args)
    {
        uint minimum, maximum, actual;
        NtQueryTimerResolution(out minimum, out maximum, out actual);
        NtSetTimerResolution(maximum, true, out actual);
    }

    protected override void OnStop()
    {
        uint current;
        NtSetTimerResolution(0, false, out current);
    }

    public static void Main() { ServiceBase.Run(new TimerResolutionService()); }
}
'@

# Device power saving and wake (see NOTICE.md). Values go under each device's 'Device Parameters' key.
$DeviceEnumRoots = @('ACPI', 'HID', 'PCI', 'USB')
$DevicePowerValues = @(
    @{ Name = 'EnhancedPowerManagementEnabled'; Value = 0; Type = 'DWord' }
    @{ Name = 'SelectiveSuspendEnabled'; Value = [byte[]]@(0); Type = 'Binary' }
    @{ Name = 'SelectiveSuspendOn'; Value = 0; Type = 'DWord' }
)

# Multiplane overlay off (see NOTICE.md). Only the overlay switch: the original also rewrites the per user
# DirectX settings string, which would drop any other per app GPU preference stored in it.
$MpoRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Microsoft\Windows\Dwm' 'OverlayTestMode' 5 'DWord'
)

# Faster shutdown (from the vendored data, optional tweaks).
$FastShutdownRegs = @(
    New-Tweak 'HKCU\Control Panel\Desktop' 'WaitToKillAppTimeout' '1500' 'String'
    New-Tweak 'HKCU\Control Panel\Desktop' 'AutoEndTasks' '1' 'String'
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Control' 'WaitToKillServiceTimeout' '1500' 'String'
)

# Time server (from the vendored data, optional tweaks). Written to the registry so -Revert restores the old servers.
$TimeServerRegs = @(
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Services\W32Time\Parameters' 'NtpServer' '0.pool.ntp.org,0x9 1.pool.ntp.org,0x9 2.pool.ntp.org,0x9 3.pool.ntp.org,0x9' 'String'
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Services\W32Time\Parameters' 'Type' 'NTP' 'String'
)

# Right click menu entries (from the vendored data: the kill tasks, restart Explorer and Take Ownership entries).
$MenuKillRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Classes\DesktopBackground\Shell\KillNotResponding' 'MUIVerb' 'Kill not responding tasks' 'String'
    New-Tweak 'HKLM\SOFTWARE\Classes\DesktopBackground\Shell\KillNotResponding' 'Icon' '%SystemRoot%\System32\imageres.dll,-98' 'String'
    New-Tweak 'HKLM\SOFTWARE\Classes\DesktopBackground\Shell\KillNotResponding' 'Position' 'Top' 'String'
    New-Tweak 'HKLM\SOFTWARE\Classes\DesktopBackground\Shell\KillNotResponding\command' '' 'cmd.exe /K taskkill.exe /F /FI "status eq NOT RESPONDING"' 'String'
)
$MenuRestartExplorerRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Classes\DesktopBackground\Shell\RestartExplorer' 'MUIVerb' 'Restart Explorer' 'String'
    New-Tweak 'HKLM\SOFTWARE\Classes\DesktopBackground\Shell\RestartExplorer' 'Icon' 'explorer.exe' 'String'
    New-Tweak 'HKLM\SOFTWARE\Classes\DesktopBackground\Shell\RestartExplorer' 'Position' 'Bottom' 'String'
    New-Tweak 'HKLM\SOFTWARE\Classes\DesktopBackground\Shell\RestartExplorer' 'SeparatorBefore' '' 'String'
    New-Tweak 'HKLM\SOFTWARE\Classes\DesktopBackground\Shell\RestartExplorer\command' '' 'cmd.exe /c taskkill /f /im explorer.exe && start explorer.exe' 'String'
)
$TakeOwnFile = 'cmd.exe /c takeown /f "%1" && icacls "%1" /grant *S-1-5-32-544:F'
$TakeOwnDir = 'cmd.exe /c takeown /f "%1" /r /d y && icacls "%1" /grant *S-1-5-32-544:F /t'
$MenuTakeOwnershipRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Classes\*\shell\runas' '' 'Take Ownership' 'String'
    New-Tweak 'HKLM\SOFTWARE\Classes\*\shell\runas\command' '' $TakeOwnFile 'String'
    New-Tweak 'HKLM\SOFTWARE\Classes\*\shell\runas\command' 'IsolatedCommand' $TakeOwnFile 'String'
    New-Tweak 'HKLM\SOFTWARE\Classes\Directory\shell\runas' '' 'Take Ownership' 'String'
    New-Tweak 'HKLM\SOFTWARE\Classes\Directory\shell\runas\command' '' $TakeOwnDir 'String'
    New-Tweak 'HKLM\SOFTWARE\Classes\Directory\shell\runas\command' 'IsolatedCommand' $TakeOwnDir 'String'
)

# Power mode overlays that powercfg accepts by name, keyed by the GUID Windows stores for the active overlay.
$PowerOverlayNames = @{
    '00000000-0000-0000-0000-000000000000' = 'OVERLAY_SCHEME_NONE'
    '961cc777-2547-4f9d-8174-7d86181b8a7a' = 'OVERLAY_SCHEME_MIN'
    '3af9b8d9-7c97-431d-ad78-34a8bfea439f' = 'OVERLAY_SCHEME_HIGH'
    'ded574b5-45a0-4f42-8737-46345c09c238' = 'OVERLAY_SCHEME_MAX'
}

# Edge in the background: startup boost starts Edge processes at sign in, background mode keeps them after the last
# window closes. Both are Microsoft Edge policies that apply without a domain.
$EdgeBackgroundRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'StartupBoostEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'BackgroundModeEnabled' 0 'DWord'
)

# The one-off task that removes NoAutoUpdate again when the pause ends (Register-PauseEndTask).
$PauseEndTaskPath = '\FocusedTweaks\'
$PauseEndTaskName = 'End update pause'

# While updates are paused: no automatic checks, downloads or installs. The Update Orchestrator registers and enables
# its Schedule Scan and Schedule Work tasks again at every start, so disabling them does not hold; this documented
# policy makes them do nothing instead. A policy has no end date, so a one-off task removes it when the pause ends and
# updates resume by themselves. Checking for updates by hand in Settings still works, and Defender definitions arrive.
$NoAutoUpdateRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'NoAutoUpdate' 1 'DWord'
)

# Windows AI per user. The WindowsAI policy CSP (Microsoft Learn, checked 12 Nov 2026) lists TurnOffWindowsCopilot as a
# user policy only, and DisableAIDataAnalysis and DisableClickToDo for device and user; the upstream group writes them
# under HKLM only. HubsSidebarEnabled 0 hides the Edge sidebar, where Copilot lives.
$WindowsAIRegs = @(
    New-Tweak 'HKCU\Software\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1 'DWord'
    New-Tweak 'HKCU\Software\Policies\Microsoft\Windows\WindowsAI' 'DisableAIDataAnalysis' 1 'DWord'
    New-Tweak 'HKCU\Software\Policies\Microsoft\Windows\WindowsAI' 'DisableClickToDo' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'HubsSidebarEnabled' 0 'DWord'
    # From the coverage comparison (docs/COVERAGE.md, Nov 2026): the newer Recall policy name next to the older
    # DisableAIDataAnalysis, Paint's AI tools, and the Copilot pin screen after updates.
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'TurnOffSavingSnapshots' 1 'DWord'
    New-Tweak 'HKCU\Software\Policies\Microsoft\Windows\WindowsAI' 'TurnOffSavingSnapshots' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint' 'DisableGenerativeErase' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Paint' 'DisableRemoveBackground' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableCopilotPinScreen' 1 'DWord'
    # Copilot opening by itself at sign in on large screens (privacy.sexy cross-check, 14 Nov 2026).
    New-Tweak 'HKCU\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings' 'AutoOpenCopilotLargeScreens' 0 'DWord'
)

# More telemetry off, from the coverage comparison (docs/COVERAGE.md, Nov 2026): values two or more of winutil,
# Win11Debloat, Sophia Script and privacy.sexy set that the upstream groups do not. Office, Visual Studio and NVIDIA
# values only matter where those are installed; -Revert removes the keys this creates.
$TelemetryExtraRegs = @(
    # Windows Error Reporting off (upstream only stops the extra data). The services are in SvcDiagnostics.
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting' 'Disabled' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\Windows\Windows Error Reporting' 'Disabled' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\Windows\Windows Error Reporting' 'LoggingDisabled' 1 'DWord'
    # Advertising ID for this account (upstream sets the machine value), typing, inking and online speech data.
    New-Tweak 'HKCU\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled' 0 'DWord'
    New-Tweak 'HKCU\Software\Microsoft\Input\TIPC' 'Enabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\Input\TIPC' 'Enabled' 0 'DWord'
    New-Tweak 'HKCU\Software\Microsoft\Speech_OneCore\Settings\OnlineSpeechPrivacy' 'HasAccepted' 0 'DWord'
    New-Tweak 'HKCU\Software\Microsoft\Speech_OneCore\Preferences' 'ModelDownloadAllowed' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\InputPersonalization' 'AllowInputPersonalization' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\InputPersonalization' 'RestrictImplicitInkCollection' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\InputPersonalization' 'RestrictImplicitTextCollection' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\HandwritingErrorReports' 'PreventHandwritingErrorReports' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\TabletPC' 'PreventHandwritingDataSharing' 1 'DWord'
    # Customer experience program, feedback prompts, feature trials, licence check-ins, tips and suggestions.
    New-Tweak 'HKLM\SOFTWARE\Microsoft\SQMClient\Windows' 'CEIPEnable' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'DoNotShowFeedbackNotifications' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\PreviewBuilds' 'EnableConfigFlighting' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\PreviewBuilds' 'EnableExperimentation' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows NT\CurrentVersion\Software Protection Platform' 'NoGenTicket' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\System' 'AllowOnlineTips' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableSoftLanding' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableConsumerAccountStateContent' 1 'DWord'
    New-Tweak 'HKCU\Software\Microsoft\Windows\CurrentVersion\Mobility' 'OptedIn' 0 'DWord'
    New-Tweak 'HKCU\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\Windows.SystemToast.Suggested' 'Enabled' 0 'DWord'
    New-Tweak 'HKCU\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\Windows.SystemToast.BackupReminder' 'Enabled' 0 'DWord'
    # Search: no Cortana, cloud results, highlights or location. The location policy matches SvcOther, which already
    # stops the location service.
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search' 'AllowCortana' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search' 'AllowCloudSearch' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search' 'AllowSearchToUseLocation' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search' 'ConnectedSearchPrivacy' 3 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search' 'ConnectedSearchUseWebOverMeteredConnections' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search' 'EnableDynamicContentInWSB' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\LocationAndSensors' 'DisableLocation' 1 'DWord'
    # From the single-project review of docs/COVERAGE.md (14 Nov 2026): no cloud configuration downloads (OneSettings),
    # no Spotlight (wallpapers, tips and ads downloaded in the background), no automatic offline map downloads, no Find My
    # Device (it sends the location), no cross-device experiences (its app is removed).
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'DisableOneSettingsDownloads' 1 'DWord'
    New-Tweak 'HKCU\Software\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsSpotlightFeatures' 1 'DWord'
    New-Tweak 'HKCU\Software\Policies\Microsoft\Windows\CloudContent' 'DisableSpotlightCollectionOnDesktop' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Maps' 'AutoDownloadAndUpdateMapData' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Maps' 'AllowUntriggeredNetworkTrafficOnSettingsPage' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\FindMyDevice' 'AllowFindMyDevice' 0 'DWord'
    New-Tweak 'HKCU\Software\Microsoft\Windows\CurrentVersion\Mobility' 'CrossDeviceEnabled' 0 'DWord'
    # NVIDIA driver and control panel telemetry opt-out (next to NvidiaTelemetryStrip, which removes the files).
    New-Tweak 'HKLM\SOFTWARE\NVIDIA Corporation\NvControlPanel2\Client' 'OptInOrOutPreference' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\NVIDIA Corporation\Global\FTS' 'EnableRID44231' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\NVIDIA Corporation\Global\FTS' 'EnableRID64640' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\NVIDIA Corporation\Global\FTS' 'EnableRID66610' 0 'DWord'
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Services\nvlddmkm\Global\Startup' 'SendTelemetryData' 0 'DWord'
    # Office (2016 and later) and Visual Studio telemetry, logging and feedback.
    New-Tweak 'HKCU\Software\Microsoft\Office\Common\ClientTelemetry' 'DisableTelemetry' 1 'DWord'
    New-Tweak 'HKCU\Software\Microsoft\Office\16.0\Common\ClientTelemetry' 'DisableTelemetry' 1 'DWord'
    New-Tweak 'HKCU\Software\Microsoft\Office\16.0\Common\ClientTelemetry' 'VerboseLogging' 0 'DWord'
    New-Tweak 'HKCU\Software\Microsoft\Office\16.0\Common\Feedback' 'Enabled' 0 'DWord'
    New-Tweak 'HKCU\Software\Policies\Microsoft\Office\16.0\Common' 'QMEnable' 0 'DWord'
    New-Tweak 'HKCU\Software\Policies\Microsoft\Office\16.0\OSM' 'EnableLogging' 0 'DWord'
    New-Tweak 'HKCU\Software\Policies\Microsoft\Office\16.0\OSM' 'EnableUpload' 0 'DWord'
    New-Tweak 'HKCU\Software\Microsoft\VisualStudio\Telemetry' 'TurnOffSwitch' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\VisualStudio\SQM' 'OptIn' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\VisualStudio\Feedback' 'DisableFeedbackDialog' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\VisualStudio\Feedback' 'DisableEmailInput' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\VisualStudio\Feedback' 'DisableScreenshotCapture' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\VisualStudio\IntelliCode' 'DisableRemoteAnalysis' 1 'DWord'
)

# Browser ads, telemetry and AI off by policy (Edge, Chrome, Brave, Firefox), from the coverage comparison. Values
# for a browser that is not installed do nothing. A browser with policies says it is managed by your organisation.
$BrowserPolicyRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'DiagnosticData' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'PersonalizationReportingEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'UserFeedbackAllowed' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'ConfigureDoNotTrack' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'AlternateErrorPagesEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'ShowRecommendationsEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'SpotlightExperiencesAndRecommendationsEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'EdgeShoppingAssistantEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'ShowMicrosoftRewards' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'WalletDonationEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'ShowAcrobatSubscriptionButton' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'HideFirstRunExperience' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'DefaultBrowserSettingEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'DefaultBrowserSettingsCampaignEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'MicrosoftEdgeInsiderPromotionEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'NewTabPageContentEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'NewTabPageHideDefaultTopSites' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'EdgeAssetDeliveryServiceEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'WebWidgetAllowed' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'CopilotPageContext' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'CopilotCDPPageContext' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'EdgeEntraCopilotPageContext' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'Microsoft365CopilotChatIconEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'NewTabPageBingChatEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'ComposeInlineEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'EdgeHistoryAISearchEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Edge' 'GenAILocalFoundationalModelSettings' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\EdgeUpdate' 'CreateDesktopShortcutDefault' 0 'DWord'
    # Chrome: Gemini and the other AI features. Each *Settings policy has its own scale (1 or 2 is "not allowed").
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'GeminiSettings' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'GeminiSparkSettings' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'AIModeSettings' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'GenAILocalFoundationalModelSettings' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'ChromeSuggestionsSettings' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'SearchContentSharingSettings' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'SmartTabSharingSettings' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'ThirdPartyAiChatSettings' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'AutofillPredictionSettings' 2 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'CreateThemesSettings' 2 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'DevToolsGenAiSettings' 2 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'FindAndFillWithGeminiSettings' 2 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'HelpMeWriteSettings' 2 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'HistorySearchSettings' 2 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'TabCompareSettings' 2 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Google\Chrome' 'VoiceTypingSettings' 2 'DWord'
    # Brave: rewards, wallet, VPN, news, Talk, AI chat, Tor windows and its usage pings.
    New-Tweak 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' 'BraveRewardsDisabled' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' 'BraveWalletDisabled' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' 'BraveVPNDisabled' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' 'BraveNewsDisabled' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' 'BraveTalkDisabled' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' 'BraveAIChatEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' 'TorDisabled' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' 'BraveP3AEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' 'BraveStatsPingEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' 'MetricsReportingEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' 'SafeBrowsingExtendedReportingEnabled' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\BraveSoftware\Brave' 'UrlKeyedAnonymizedDataCollectionEnabled' 0 'DWord'
    # Firefox: telemetry and the default browser agent's reports.
    New-Tweak 'HKLM\SOFTWARE\Policies\Mozilla\Firefox' 'DisableTelemetry' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Mozilla\Firefox' 'DisableDefaultBrowserAgent' 1 'DWord'
)

# Windows 11 caps mouse raw input to windows in the background at about 125 reports a second; 0 lifts the cap (idea
# see NOTICE.md). Check with tools/Test-Mouse.ps1.
$MouseFullRateRegs = @(
    New-Tweak 'HKCU\Control Panel\Mouse' 'RawMouseThrottleEnabled' 0 'DWord'
)

# Startup apps start at once instead of after Explorer's delay of about ten seconds.
$StartupDelayRegs = @(
    New-Tweak 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize' 'StartupDelayInMSec' 0 'DWord'
    New-Tweak 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize' 'WaitForIdleState' 0 'DWord'
    # New accounts go straight to the desktop instead of the "Hi, we're getting things ready" animation (Sophia Script).
    New-Tweak 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' 'EnableFirstLogonAnimation' 0 'DWord'
)

# Windows 11 turns on BitLocker device encryption by itself at setup or sign in on many PCs. This stops it doing
# that; a drive that is already encrypted stays encrypted (turn it off in Settings if wanted).
$NoDeviceEncryptionRegs = @(
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Control\BitLocker' 'PreventDeviceEncryption' 1 'DWord'
)

# No automatic restart for updates while someone is signed in, and no early feature rollouts ("Get the latest
# updates as soon as they're available" off).
$UpdateNoRebootRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'NoAutoRebootWithLoggedOnUsers' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' 'IsContinuousInnovationOptedIn' 0 'DWord'
)

# Modern standby: no network while the PC sleeps (power setting "Networking connectivity in Standby", policy), so
# nothing downloads or syncs in sleep. PCs with classic S3 sleep ignore it.
$StandbyNetworkRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Power\PowerSettings\f15576e8-98b7-4186-b944-eafa664402d9' 'ACSettingIndex' 0 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Power\PowerSettings\f15576e8-98b7-4186-b944-eafa664402d9' 'DCSettingIndex' 0 'DWord'
)

# OneDrive: after the uninstall this policy stops it from setting itself up again or being used.
$OneDriveRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\OneDrive' 'DisableFileSyncNGSC' 1 'DWord'
)

# Small comforts that nothing in the registry set covers: Explorer opens at This PC, compact view (shorter rows, more
# files on screen), the full folder path in the title bar, no Aero Shake (shaking a window
# minimises the others), no thumbs.db files on network folders, no new app installed alert, and no promoted apps that
# Windows installs by itself (enforced on Enterprise and Education; Pro and Home ignore that one).
$ShellComfortRegs = @(
    New-Tweak 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'LaunchTo' 1 'DWord'
    New-Tweak 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'DisallowShaking' 1 'DWord'
    New-Tweak 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'UseCompactMode' 1 'DWord'
    New-Tweak 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\CabinetState' 'FullPath' 1 'DWord'
    New-Tweak 'HKCU\Software\Policies\Microsoft\Windows\Explorer' 'DisableThumbsDBOnNetworkFolders' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Explorer' 'NoNewAppAlert' 1 'DWord'
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsConsumerFeatures' 1 'DWord'
)

# Windows 11 gives every service its own svchost.exe once RAM is above 3.5 GB. A threshold above the installed RAM
# (256 GB here, in KB) makes them share processes again.
$SvcHostGroupingRegs = @(
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Control' 'SvcHostSplitThresholdInKB' 268435456 'DWord'
)

# 1 = no 8.3 short names on any volume, the system volume included. Names that already exist are not removed.
$Short8dot3Regs = @(
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Control\FileSystem' 'NtfsDisable8dot3NameCreation' 1 'DWord'
)

# TcpLatency writes under one key per adapter, named by the adapter GUID.
$TcpInterfacesKey = 'HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'

# The task that runs -Reapply after sign in (Register-ReapplyTask). It is under \FocusedTweaks\, which TaskMode keeps.
$ReapplyTaskPath = '\FocusedTweaks\'
$ReapplyTaskName = 'Reapply after sign in'

# The Settings switch for Apps, Resume (the per user value that page writes). CrossDeviceResume.exe runs under sihost.exe
# while it is allowed: 39 MB in the VM run of 15 Nov 2026, with CrossDeviceEnabled already 0. Community reports say a
# Windows update can bring the process back; the health check and the process list show whether it stayed off.
$CrossDeviceResumeRegs = @(
    New-Tweak 'HKCU\Software\Microsoft\Windows\CurrentVersion\CrossDeviceResume\Configuration' 'IsResumeAllowed' 0 'DWord'
)

# Lock screen off (from the vendored data, optional tweaks).
$LockScreenRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Personalization' 'NoLockScreen' 1 'DWord'
)

# Right click menu entries hidden by blocking their shell extension (from the vendored data, optional tweaks). A blocked value is
# removed again by -Revert, which the vendored key deletions could not undo. Quick access verbs are hidden instead.
$BlockedExt = 'HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked'
$MenuBlocks = [ordered]@{
    MenuNoShare        = @(New-Tweak $BlockedExt '{e2bf9676-5f8f-435c-97eb-11607a5bedf7}' '' 'String')
    MenuNoGiveAccess   = @(New-Tweak $BlockedExt '{f81e9010-6ea4-11ce-a7ff-00aa003ca9f6}' '' 'String')
    MenuNoCast         = @(New-Tweak $BlockedExt '{7AD84985-87B4-4a16-BE58-8B72A5B390F7}' '' 'String')
    MenuNoLibrary      = @(New-Tweak $BlockedExt '{3dad6c5d-2167-4cae-9914-f99e41c12cfa}' '' 'String')
    MenuNoQuickAccess  = @(
        New-Tweak 'HKLM\SOFTWARE\Classes\Folder\shell\pintohome' 'ProgrammaticAccessOnly' '' 'String'
        New-Tweak 'HKLM\SOFTWARE\Classes\Drive\shell\pintohome' 'ProgrammaticAccessOnly' '' 'String'
        New-Tweak 'HKLM\SOFTWARE\Classes\*\shell\pintohomefile' 'ProgrammaticAccessOnly' '' 'String'
    )
    MenuNoPinToStart   = @(New-Tweak $BlockedExt '{470C0EBD-5D73-4d58-9CED-E91E22E23282}' '' 'String')
    MenuNoPrevVersions = @(New-Tweak $BlockedExt '{596AB062-B4D2-4215-9F74-E9109B0A8153}' '' 'String')
    MenuNoTroubleshoot = @(New-Tweak $BlockedExt '{1d27f844-3a1f-4410-85ac-14651078412d}' '' 'String')
    MenuNoDefenderScan = @(New-Tweak $BlockedExt '{09A47860-11B0-4DA5-AFA5-26D86198A780}' '' 'String')
    MenuNoOneDrive     = @(New-Tweak 'HKCU\SOFTWARE\Microsoft\Windows\CurrentVersion\Shell Extensions\Blocked' '{1FA0E654-C9F2-4A1F-9800-B9A75D744B00}' '' 'String')
    MenuNoTerminal     = @(New-Tweak $BlockedExt '{9F156763-7844-4DC4-B2B1-901F640F5155}' '' 'String')
}

# Run as administrator for scripts and installers (from the vendored data, the run as administrator entry).
$MenuRunAsAdminRegs = @(
    New-Tweak 'HKLM\SOFTWARE\Classes\Microsoft.PowerShellScript.1\Shell\runas' 'HasLUAShield' '' 'String'
    New-Tweak 'HKLM\SOFTWARE\Classes\Microsoft.PowerShellScript.1\Shell\runas\command' '' 'powershell.exe "-Command" "if((Get-ExecutionPolicy ) -ne ''AllSigned'') { Set-ExecutionPolicy -Scope Process Bypass }; & ''%1''"' 'ExpandString'
    New-Tweak 'HKLM\SOFTWARE\Classes\Msi.Package\shell\runas' 'HasLUAShield' '' 'String'
    New-Tweak 'HKLM\SOFTWARE\Classes\Msi.Package\shell\runas\command' '' '"%SystemRoot%\System32\msiexec.exe" /i "%1" %*' 'ExpandString'
    New-Tweak 'HKLM\SOFTWARE\Classes\VBSFile\Shell\runas' 'HasLUAShield' '' 'String'
    New-Tweak 'HKLM\SOFTWARE\Classes\VBSFile\Shell\runas\command' '' '"%SystemRoot%\System32\WScript.exe" "%1" %*' 'ExpandString'
)

# Native NVMe driver (see NOTICE.md): feature overrides plus Safe Mode entries so Safe Mode still boots.
$NvmeRegs = @(
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Policies\Microsoft\FeatureManagement\Overrides' '735209102' 1 'DWord'
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Policies\Microsoft\FeatureManagement\Overrides' '3244671118' 1 'DWord'
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Policies\Microsoft\FeatureManagement\Overrides' '1853569164' 1 'DWord'
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Policies\Microsoft\FeatureManagement\Overrides' '156965516' 1 'DWord'
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Control\SafeBoot\Network\{75416E63-5912-4DFA-AE8F-3EFACCAFFB14}' '' 'Storage disks' 'String'
    New-Tweak 'HKLM\SYSTEM\CurrentControlSet\Control\SafeBoot\Minimal\{75416E63-5912-4DFA-AE8F-3EFACCAFFB14}' '' 'Storage disks' 'String'
)

# Values Windows protects even from TrustedInstaller. A mismatch here is reported as a note, not a warning.
$KnownStuckValues = @('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\WMI\Autologger\Diagtrack-Listener|Start')
# Values Windows recomputes on its own after a revert (the accent colours follow the theme once Explorer restarts),
# so the revert check reports them as notes instead of differences.
$WindowsRewrittenValues = @(
    'HKEY_CURRENT_USER\Software\Microsoft\Windows\DWM|AccentColor'
    'HKEY_CURRENT_USER\Software\Microsoft\Windows\DWM|ColorizationColor'
    'HKEY_CURRENT_USER\Software\Microsoft\Windows\DWM|ColorizationAfterglow'
    # Start menu "All apps" list view: Windows 11 build 26200 resets it to its own default after a restart.
    'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Start|AllAppsViewMode'
    # Game Bar sets it again on its own: in the VM test of 11 Nov 2026 (build 26200) it was 0, the run wrote 0, and it
    # was 1 after -Revert, although nothing in this script writes 1.
    'HKEY_CURRENT_USER\System\GameConfigStore|GameDVR_Enabled'
    # The USB 3 root hub driver saves its own idle setting: in both VM tests (8 and 11 Nov 2026) every other device
    # took the original back on -Revert, the root hub kept the run's 0. Wildcard: the instance ID differs per PC.
    'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Enum\USB\ROOT_HUB30\*\Device Parameters\WDF|IdleInWorkingState'
    # The policy store cache: Windows recomputes it from the policies in force. On the Windows 11 ARM runner (13 Nov
    # 2026) -Revert wrote the original 1 back and Windows had set it to 0 again from that image's own policy.
    'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\CPSS\Store\AllowTelemetry|Value'
    # Spotlight keeps its own on/off state: on the Windows 11 ARM runner about half the runs found 0 again right after
    # -Revert wrote the original 1 back, with the same code (CI, 13 and 14 Nov 2026).
    'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\DesktopSpotlight\Settings|EnabledState'
    # Cross device resume keeps its own list of apps it supports: upstream sets IsSupported to 0, and in three VM runs
    # (13 and 14 Nov 2026) Windows had it at 1 again by the health check. Wildcard: the list holds one key per app.
    'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\CrossDeviceResume\Configuration\DynamicAppListing\*|IsSupported'
)

function Test-WindowsRewritten {
    # Entries may hold wildcards (device instance IDs differ per PC).
    param([string]$Path, [string]$Name)
    $id = "$Path|$Name"
    foreach ($w in $WindowsRewrittenValues) { if ($id -like $w) { return $true } }
    return $false
}

# Tasks that UsoSvc registers, enables and disables itself (the run already handles the copies it registers again).
# After -Revert puts them back, UsoSvc may set their state to its own liking within minutes: in the VM test of
# 11 Nov 2026, 'Schedule Work' was enabled by the revert and disabled again four minutes later.
$WindowsManagedTasks = @('\Microsoft\Windows\UpdateOrchestrator\*')

# Policy values that Microsoft documents for some editions only. Honoured and Ignored are EditionID wildcards
# (Core* is every Home edition). An edition in neither list gets 'unknown', and so does every other value under a
# Policies key on an edition outside $EditionFullPolicy: nothing here guesses (docs/AUDIT.md A-09 and U-07).
$EditionRules = @(
    # Diagnostic data level 0 (Security) exists on Enterprise, Education and Server; Home and Pro treat it as 1 (Required).
    @{ Names = @('AllowTelemetry'); Value = 0; Label = 'Enterprise, Education and Server'
        Honoured = @('Enterprise*', 'IoTEnterprise*', 'Education*', 'Server*'); Ignored = @('Core*', 'Professional', 'ProfessionalN') }
    # Windows Update for Business (deferrals, target version) is documented for Pro, Enterprise and Education.
    @{ Names = @('DeferFeatureUpdates', 'DeferFeatureUpdatesPeriodInDays', 'DeferQualityUpdates', 'DeferQualityUpdatesPeriodInDays', 'ProductVersion', 'TargetReleaseVersion', 'TargetReleaseVersionInfo')
        Label = 'Pro, Enterprise and Education'
        Honoured = @('Professional*', 'Enterprise*', 'IoTEnterprise*', 'Education*'); Ignored = @('Core*') }
)
# Editions on which Group Policy values are taken as honoured when no rule above says otherwise.
$EditionFullPolicy = @('Enterprise*', 'IoTEnterprise*', 'Education*', 'Server*')
#endregion

#region Infrastructure --------------------------------------------------------------------
# Full path once, here: .NET file calls resolve a relative path such as .\state against the process folder, not the
# PowerShell one, so the state would land somewhere else than asked.
$StateDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($StateDir)
$StateFile = Join-Path $StateDir 'state.json'
# One JSON line per recorded change, written and flushed before the change is made (docs/AUDIT.md A-01, A-11).
$JournalFile = Join-Path $StateDir 'journal.jsonl'
# 2: the state file records JournalSeq, the last journal line it holds. Files without it are version 1 (v7.4 and older).
$StateVersion = 2
$LogFile = Join-Path $StateDir ('run-{0:yyyyMMdd-HHmmss}.log' -f (Get-Date))
$HostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'

$script:JournalSeq = 0      # number of the last journal line written or read
$script:State = @{
    Registry   = [System.Collections.Generic.List[object]]::new()
    KeyBackups = [System.Collections.Generic.List[object]]::new()
    Tasks      = [System.Collections.Generic.List[object]]::new()
    Removed    = [System.Collections.Generic.List[object]]::new()
    Hosts      = [System.Collections.Generic.List[object]]::new()
    Power      = $null
    Defender   = $false
    DefenderPrefs = $null
    PauseEndTask = $false
    ReservedStorage = $null     # $true when the run turned reserved storage off (it was on)
    ReapplyTask = $false
    Hibernate  = $null
    MemCompress = $null
    SleepStudy = $false
    PwAge      = $false
    ConsentDb  = $null
    Run        = $null
    StartLayout = $null
    Dep        = $null
    TimerService = $null
    PowerOverlay = $null
    PowerOverlaySet = $null
    PowerOverlaySource = $null
    NvidiaDrs  = $false
    DesktopMoved = [System.Collections.Generic.List[object]]::new()
    CreatedKeys = [System.Collections.Generic.List[object]]::new()
    NetBindings = [System.Collections.Generic.List[object]]::new()
    Features   = [System.Collections.Generic.List[object]]::new()
}
$script:RecordedReg = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)

function Write-Log {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('INFO', 'OK', 'WARN', 'ERROR')][string]$Level = 'INFO'
    )
    if ($Level -eq 'WARN') { $Ctx.Warnings++ }
    $line = '{0:HH:mm:ss} [{1}] {2}' -f (Get-Date), $Level, $Message
    $colour = switch ($Level) { 'OK' { 'Green' } 'WARN' { 'Yellow' } 'ERROR' { 'Red' } default { 'Gray' } }
    # With -Json the console gets only the result object; the log file still gets every line.
    if (-not $Json) { Write-Host $line -ForegroundColor $colour }
    Add-Content -Path $LogFile -Value $line
}

function Invoke-Timed {
    # Times work that is not a step (start up, pre flight, plan, health areas). The Starting and Completed lines go to
    # the log file only, in the same form as Invoke-Step's, so CI's step times include them and the console stays as
    # it was. Passes the block's output through.
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][scriptblock]$Block)
    Add-Content -Path $LogFile -Value ('{0:HH:mm:ss} [INFO] Starting: {1}' -f (Get-Date), $Name)
    try { & $Block }
    finally { Add-Content -Path $LogFile -Value ('{0:HH:mm:ss} [INFO] Completed: {1}' -f (Get-Date), $Name) }
}

# docs/AUDIT.md C-5: exit codes, also in the README and in the -Json result.
$ExitCodes = @{ 0 = 'ok'; 1 = 'failures'; 2 = 'cancelled'; 3 = 'pre flight refused'; 4 = 'state unreadable'; 5 = 'invalid options' }
$script:PreflightResults = @()

function Get-RunMode {
    # The mode this run is in; src/19-entry-point.ps1 maps each to what it does ($ModeActions).
    if ($Revert -and $Only.Count -gt 0) { return 'revertonly' }
    if ($Revert) { return 'revert' }
    if ($RestoreTask.Count -gt 0) { return 'restoretask' }
    if ($HealthCheck) { return 'healthcheck' }
    if ($Reapply) { return 'reapply' }
    if ($StartupReview) { return 'startupreview' }
    if ($Ctx.DryRun) { return 'dryrun' }
    return 'apply'
}

function Get-RunResult {
    # The object -Json prints: what ran, how it ended, and where the details are.
    param([int]$Code, [string]$Reason = '')
    $health = $null
    if ($script:HealthItems.Count -gt 0) { $health = [ordered]@{ Counts = $script:Health; Items = @($script:HealthItems) } }
    $journal = $null
    if (Test-Path -LiteralPath $JournalFile) { $journal = $JournalFile }
    return [ordered]@{
        ExitCode = $Code; Result = $ExitCodes[$Code]; Reason = $Reason; Mode = (Get-RunMode)
        Failures = $Ctx.Failures; Warnings = $Ctx.Warnings; Preflight = @($script:PreflightResults); Health = $health
        Log = $LogFile; Journal = $journal; StateDir = $StateDir
    }
}

function Exit-Run {
    # Every exit after start up goes through here, so -Json always prints exactly one result object.
    param([int]$Code, [string]$Reason = '')
    if ($Ctx.TiSkipped -gt 0) { Write-Log "-NoTrustedInstaller: $($Ctx.TiSkipped) change(s) that Windows lets only TrustedInstaller make were left out. They are listed above as MISMATCH or not restored; run without the switch to make them." 'WARN' }
    if ($Json) { Write-Output (ConvertTo-Json -InputObject (Get-RunResult -Code $Code -Reason $Reason) -Depth 6) }
    exit $Code
}

# -Reapply ($Ctx.Reapply): the apply steps run again, but every primitive leaves alone what is already as the run set
# it, so only what Windows changed back is touched (and, in its first pass, listed).

function Test-DryRun {
    param([Parameter(Mandatory)][string]$Action)
    if ($Ctx.DryRun) { $Ctx.DryRunCount++; Write-Log "DRY RUN, would: $Action"; return $true }
    return $false
}

function ConvertTo-StoredRecord {
    # PowerShell 7 turns ISO date strings into dates when it reads JSON, which would corrupt restored registry
    # strings. Registry records in the state file and the journal therefore carry an 's:' prefix on string values,
    # which ConvertFrom-StoredRecord removes again. Anything that is not a registry record is returned unchanged.
    param($Record)
    if ($null -eq $Record -or -not $Record.PSObject.Properties['Kind']) { return $Record }
    if (($Record.Kind -eq 'String' -or $Record.Kind -eq 'ExpandString') -and $Record.Value -is [string]) {
        return [pscustomobject]@{ Path = $Record.Path; Name = $Record.Name; Existed = $Record.Existed; Kind = $Record.Kind; Value = ('s:' + $Record.Value) }
    }
    return $Record
}

function ConvertFrom-StoredRecord {
    param($Record)
    if ($null -eq $Record -or -not $Record.PSObject.Properties['Kind']) { return $Record }
    if (($Record.Kind -eq 'String' -or $Record.Kind -eq 'ExpandString') -and $Record.Value -is [string] -and $Record.Value.StartsWith('s:')) {
        $Record.Value = $Record.Value.Substring(2)
    }
    return $Record
}

function Save-State {
    if ($Ctx.DryRun) { return }
    $copy = @{}
    foreach ($entry in $script:State.GetEnumerator()) { $copy[$entry.Key] = $entry.Value }
    $copy.Registry = @($script:State.Registry | ForEach-Object { ConvertTo-StoredRecord $_ })
    $copy.StateVersion = $StateVersion
    $copy.JournalSeq = $script:JournalSeq
    # Written to a temporary file and swapped in, so a crash during the write cannot leave a truncated state file.
    # The version before it stays as state.json.bak, which Read-StateFile falls back to.
    $temp = "$StateFile.tmp"
    ConvertTo-Json -InputObject $copy -Depth 8 | Set-Content -LiteralPath $temp -Encoding UTF8
    if (Test-Path -LiteralPath $StateFile) { [IO.File]::Replace($temp, $StateFile, "$StateFile.bak") }
    else { [IO.File]::Move($temp, $StateFile) }
}

function Read-StateFile {
    # The parsed state from state.json or, when that cannot be read, from state.json.bak (one step older).
    $problems = @()
    foreach ($file in $StateFile, "$StateFile.bak") {
        if (-not (Test-Path -LiteralPath $file)) { continue }
        try {
            $raw = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
            if ($null -eq $raw) { throw 'the file is empty.' }
            if ($problems.Count -gt 0) { Write-Log "The state file could not be read ($($problems -join ' ')). Using the previous version, $file; the journal fills in what that version lacks." 'WARN' }
            return $raw
        }
        catch { $problems += "$(Split-Path $file -Leaf): $($_.Exception.Message)" }
    }
    throw "The saved state in $StateDir cannot be read, so nothing was changed and -Revert cannot use it ($($problems -join ' ')). Keep the folder as it is: the task, registry key and hosts backups in it are intact."
}

function Add-StateItem {
    # Adds one record to a list in the state. The same rules apply live and when the journal is replayed.
    param([string]$Section, $Item)
    if ($Section -eq 'Registry') {
        if ($script:RecordedReg.Add("$($Item.Path)|$($Item.Name)")) { $script:State.Registry.Add($Item) }
        return
    }
    if ($Section -in 'CreatedKeys', 'Hosts', 'Features') {
        if (@($script:State[$Section]) -notcontains $Item) { $script:State[$Section].Add($Item) }
        return
    }
    $script:State[$Section].Add($Item)
}

function Invoke-JournalEvent {
    # Applies one journal event to the state. Change, Result and Rollback lines are the change log and alter nothing.
    param($JournalEvent)
    switch ($JournalEvent.Op) {
        'Add' { Add-StateItem -Section $JournalEvent.Section -Item $JournalEvent.Item }
        'Set' { $script:State[$JournalEvent.Name] = $JournalEvent.Value }
        'Task' {
            $r = $JournalEvent.Record
            $e = Get-TaskRecord -Path $r.Path -Name $r.Name
            if (-not $e) { $script:State.Tasks.Add($r) }
            elseif ($JournalEvent.Mode -eq 'upgraded') { $e.Action = 'Deleted'; $e.XmlFile = $r.XmlFile }
        }
        'TaskUndo' {
            # A delete that failed must not leave a record claiming the task was removed.
            $e = Get-TaskRecord -Path $JournalEvent.Path -Name $JournalEvent.Name
            if ($e -and $JournalEvent.Outcome -eq 'new') { [void]$script:State.Tasks.Remove($e) }
            elseif ($e -and $JournalEvent.Outcome -eq 'upgraded') { $e.Action = 'Disabled'; $e.XmlFile = $null }
        }
    }
}

function Add-JournalEvents {
    # Writes the events to the journal with one flushed write, and only then applies them to the state: a record of
    # every change is on disk before the change is made. Each event is an ordered hashtable; it gets its Seq here.
    # Dry runs and -Revert write no journal.
    param([AllowEmptyCollection()][object[]]$Events = @())
    if ($Events.Count -eq 0) { return }
    if (-not ($Ctx.DryRun -or $Revert)) {
        $text = New-Object Text.StringBuilder
        foreach ($e in $Events) {
            $script:JournalSeq++
            $e['Seq'] = $script:JournalSeq
            $line = [ordered]@{ Seq = $script:JournalSeq; T = (Get-Date).ToString('o'); Step = $Ctx.StepId; StepName = $Ctx.StepName; Option = $Ctx.JournalOption }
            foreach ($k in @($e.Keys)) {
                if ($k -eq 'Seq') { continue }
                if ($k -eq 'Item' -or $k -eq 'Before') { $line[$k] = ConvertTo-StoredRecord $e[$k] } else { $line[$k] = $e[$k] }
            }
            [void]$text.Append((ConvertTo-Json -InputObject $line -Depth 6 -Compress)).Append("`n")
        }
        $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes($text.ToString())
        # Only lines that announce a change must be on the disk before it is made: they hold the value before. A
        # batch of nothing but results (OK, MISMATCH, FAILED) is written without waiting for the disk; if a crash
        # loses one, the change counts as interrupted and its original is still in the announcing line. That halves
        # the forced writes for registry values and tasks.
        $resultsOnly = @($Events | Where-Object { $_['Op'] -ne 'Result' }).Count -eq 0
        $options = if ($resultsOnly) { [IO.FileOptions]::None } else { [IO.FileOptions]::WriteThrough }
        $stream = [IO.FileStream]::new($JournalFile, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::Read, 4096, $options)
        try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush((-not $resultsOnly)) }
        finally { $stream.Dispose() }
    }
    foreach ($e in $Events) {
        Invoke-JournalEvent -JournalEvent $e
        $Ctx.StepEvents.Add($e)
    }
}

function Set-StateValue {
    param([Parameter(Mandatory)][string]$Name, $Value)
    Add-JournalEvents @([ordered]@{ Op = 'Set'; Name = $Name; Value = $Value })
}

function Add-StateRecord {
    param([Parameter(Mandatory)][string]$Section, $Item)
    Add-JournalEvents @([ordered]@{ Op = 'Add'; Section = $Section; Item = $Item })
}

function New-ChangeResult {
    # The outcome of one change, as a journal line that refers to the line that announced it.
    param([Parameter(Mandatory)]$Change, [Parameter(Mandatory)][string]$Result, [string]$Now = '')
    $ref = 0
    if ($Change.Contains('Seq')) { $ref = $Change['Seq'] }
    return [ordered]@{ Op = 'Result'; Ref = $ref; Kind = $Change['Kind']; Target = $Change['Target']; Result = $Result; Now = $Now }
}

function Import-Journal {
    # Replays the journal lines the state file does not hold yet (Seq above its JournalSeq). They exist when a run
    # stopped during a step, after it recorded originals but before the state file was saved again.
    param([long]$After = 0)
    $script:JournalSeq = $After
    if (-not (Test-Path -LiteralPath $JournalFile)) { return }
    $replayed = 0; $bad = 0
    foreach ($text in [IO.File]::ReadAllLines($JournalFile)) {
        if (-not $text.Trim()) { continue }
        try { $e = $text | ConvertFrom-Json }
        catch { $bad++; continue }   # a line cut off when a run was killed while writing it
        $seq = [long]$e.Seq
        if ($seq -gt $script:JournalSeq) { $script:JournalSeq = $seq }
        if ($seq -le $After) { continue }
        foreach ($field in 'Item', 'Before') { if ($e.PSObject.Properties[$field]) { [void](ConvertFrom-StoredRecord $e.$field) } }
        Invoke-JournalEvent -JournalEvent $e
        if ($e.Op -in 'Add', 'Set', 'Task', 'TaskUndo') { $replayed++ }
    }
    if ($bad -gt 0) { Write-Log "$bad journal line(s) could not be read and were skipped (a run stopped while writing them)." 'WARN' }
    if ($replayed -gt 0) { Write-Log "Recovered $replayed record(s) from the journal that the state file did not hold yet: the previous run stopped during a step. -Revert can undo those changes too." 'WARN' }
}

function Undo-CreatedKey {
    # Removes one key the run created, only when it is empty again: anything added to it since is left alone.
    param([string]$Full)
    try { $key = Open-RegKey -Full $Full }
    catch { Write-Log "Could not open the created key $Full. $($_.Exception.Message)" 'WARN'; return }
    if (-not $key) { return }
    $empty = ($key.ValueCount -eq 0) -and ($key.SubKeyCount -eq 0)
    $key.Close()
    if (-not $empty) { Write-Log "Key kept, it holds data added after the run: $Full"; return }
    $parts = Split-RegPath $Full
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($script:Hives[$parts[0].ToUpperInvariant()], [Microsoft.Win32.RegistryView]::Default)
    try { $base.DeleteSubKey($parts[1], $false) }
    catch { Write-Log "Could not remove the created key $Full. $($_.Exception.Message)" 'WARN' }
    finally { $base.Close() }
}

function Test-RollbackSafe {
    # Registry values, registry keys, keys the run created and scheduled tasks can be put back exactly from the
    # journal. Other records (hosts file, power plan, features, files, Defender and more) cannot.
    param($JournalEvent)
    switch ($JournalEvent.Op) {
        'Change' { return ($JournalEvent.Kind -in 'Registry', 'RegistryKey', 'Task') }
        'Add' { return ($JournalEvent.Section -in 'Registry', 'KeyBackups', 'CreatedKeys') }
        'Set' { return $false }
        default { return $true }   # Task, TaskUndo, Result and Rollback lines only describe
    }
}

function Undo-FailedStep {
    # docs/AUDIT.md A-04: a step that failed is put back from its own journal lines, newest first, so it is not left
    # half done. When the step changed something the journal cannot put back, the run stops instead: nothing more is
    # built on a half done step, and -Revert still undoes everything recorded.
    param([string]$Name)
    $changes = @($Ctx.StepEvents | Where-Object { $_.Op -ne 'Result' -and $_.Op -ne 'Rollback' })
    if ($changes.Count -eq 0) { Write-Log "Rollback of '$Name': the step recorded no changes, nothing to undo."; return }
    $unsafe = @($changes | Where-Object { -not (Test-RollbackSafe $_) })
    if ($unsafe.Count -gt 0) {
        $Ctx.StopRun = $true
        $what = @($unsafe | ForEach-Object { if ($_.Op -eq 'Set') { $_.Name } elseif ($_.Op -eq 'Add') { $_.Section } else { $_.Kind } } | Select-Object -Unique) -join ', '
        Write-Log "Rollback of '$Name' is not safe: the step also changed $what, which the journal cannot put back. The run stops here. Everything recorded so far is saved, so -Revert undoes it." 'ERROR'
        return
    }
    $failedTasks = @($Ctx.StepEvents | Where-Object { $_.Op -eq 'Result' -and $_.Kind -eq 'Task' -and $_.Result -eq 'FAILED' } | ForEach-Object { $_.Ref })
    $tasks = [System.Collections.Generic.List[object]]::new()
    $undone = 0; $problems = 0
    [array]::Reverse($changes)
    foreach ($e in $changes) {
        try {
            if ($e.Op -eq 'Change' -and $e.Kind -eq 'Registry') { Restore-RegValue -Entry $e.Before; $undone++ }
            elseif ($e.Op -eq 'Change' -and $e.Kind -eq 'RegistryKey') {
                $null = & cmd.exe /d /c "reg.exe import `"$($e.Before)`" >nul 2>&1"
                if ($LASTEXITCODE -ne 0) { throw "reg.exe import failed ($LASTEXITCODE)." }
                $undone++
            }
            elseif ($e.Op -eq 'Change' -and $e.Kind -eq 'Task' -and $failedTasks -notcontains $e.Seq) { $tasks.Add($e.Before) }
            elseif ($e.Op -eq 'Add' -and $e.Section -eq 'CreatedKeys') { Undo-CreatedKey -Full $e.Item }
        }
        catch { $problems++; Write-Log "Rollback of '$Name': could not put back $($e.Target). $($_.Exception.Message)" 'WARN' }
    }
    if ($tasks.Count -gt 0) { Restore-Tasks -Tasks $tasks.ToArray(); $undone += $tasks.Count }
    $outcome = 'OK'; if ($problems -gt 0) { $outcome = 'PARTIAL' }
    Add-JournalEvents @([ordered]@{ Op = 'Rollback'; Kind = 'Step'; Target = $Name; Result = $outcome; Now = "$undone change(s) put back" })
    if ($problems -eq 0) { Write-Log "Rolled back '$Name': $undone change(s) put back from the journal." 'WARN' }
    else {
        $Ctx.StopRun = $true
        Write-Log "Rollback of '$Name' put back $undone change(s) but $problems could not be put back (listed above). The run stops here; -Revert undoes what is recorded." 'ERROR'
    }
}

function Invoke-Step {
    param([string]$Name, [scriptblock]$Action, [string]$Option = '')
    if ($Ctx.StopRun) { Write-Log "Skipped: $Name. The run stopped after a step that could not be rolled back." 'WARN'; return }
    $Ctx.StepId++
    $Ctx.StepName = $Name
    $Ctx.JournalOption = $Option
    $Ctx.StepEvents.Clear()
    $failuresBefore = $Ctx.Failures
    Write-Log "Starting: $Name"
    try {
        & $Action
        if ($Ctx.Failures -eq $failuresBefore) { Write-Log "Completed: $Name" 'OK' }
        else { Write-Log "Failed: $Name. $($Ctx.Failures - $failuresBefore) change(s) in it failed, listed above." 'ERROR' }
    }
    catch {
        $Ctx.Failures++
        Write-Log "Failed: $Name. $($_.Exception.Message)" 'ERROR'
    }
    finally {
        if ($Ctx.Failures -gt $failuresBefore -and -not $Revert -and -not $Ctx.DryRun) { Undo-FailedStep -Name $Name }
        if (-not $Revert) { Save-State }
        $Ctx.JournalOption = ''
    }
}

function Import-State {
    $after = 0
    if ((Test-Path -LiteralPath $StateFile) -or (Test-Path -LiteralPath "$StateFile.bak")) {
        $raw = Read-StateFile
        foreach ($section in 'Registry', 'KeyBackups', 'Tasks', 'Removed', 'Hosts', 'DesktopMoved', 'CreatedKeys', 'NetBindings', 'Features') {
            if ($raw.PSObject.Properties[$section] -and $raw.$section) {
                foreach ($item in @($raw.$section)) {
                    if ($section -eq 'Registry') { $item = ConvertFrom-StoredRecord $item }
                    Add-StateItem -Section $section -Item $item
                }
            }
        }
        foreach ($scalar in 'Power', 'Defender', 'DefenderPrefs', 'Hibernate', 'MemCompress', 'SleepStudy', 'PwAge', 'ConsentDb', 'Run', 'StartLayout', 'Dep', 'TimerService', 'PowerOverlay', 'PowerOverlaySet', 'PowerOverlaySource', 'NvidiaDrs', 'PauseEndTask', 'ReservedStorage', 'ReapplyTask') {
            if ($raw.PSObject.Properties[$scalar]) { $script:State[$scalar] = $raw.$scalar }
        }
        # Version 1 files (v7.4 and older) have no JournalSeq; there was no journal then, so every line is newer.
        if ($raw.PSObject.Properties['JournalSeq']) { $after = [long]$raw.JournalSeq }
    }
    Import-Journal -After $after
}

function Test-RecordedFirst {
    param([System.Collections.Generic.List[object]]$List, [scriptblock]$Predicate)
    foreach ($item in $List) { if (& $Predicate $item) { return $true } }
    return $false
}

function Enable-StayAwake {
    # A run takes minutes; an idle PC may go to sleep in the middle of it (the VM run of 13 Nov 2026 slept 20 minutes
    # after the last input, two minutes into the task step). This asks Windows to stay awake while this process runs,
    # as installers and video players do. No setting changes, the screen may still turn off, and Windows drops the
    # request when the script ends.
    if (-not ('Native.Kernel32Power' -as [type])) {
        Add-Type -Namespace Native -Name Kernel32Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);'
    }
    # ES_CONTINUOUS (0x80000000) | ES_SYSTEM_REQUIRED (0x1)
    if ([Native.Kernel32Power]::SetThreadExecutionState([uint32]'0x80000001') -eq 0) { Write-Log 'Could not ask Windows to stay awake during the run; if the PC sleeps, the run pauses until it wakes.' 'WARN' }
}

function Initialize-StateDir {
    # The state file is read back by -Revert and -HealthCheck and drives file, service and TrustedInstaller actions, and
    # C:\ProgramData lets standard users create folders. So the folder must belong to administrators and be closed to
    # everyone else before anything is read from it. A folder someone else owns or filled is refused, not repaired.
    $sid = { param($s) [Security.Principal.SecurityIdentifier]$s }
    $admins = & $sid 'S-1-5-32-544'
    $system = & $sid 'S-1-5-18'
    $trusted = @($admins, $system, (& $sid 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'), [Security.Principal.WindowsIdentity]::GetCurrent().User)
    # Order matters: check who owns the folder, close it, and only then look inside. Checking the contents first would
    # leave a gap in which another user could still add a file that the check never sees.
    $isForeign = { param($item) (Test-ReparsePoint $item) -or ($trusted -notcontains (Get-Acl -LiteralPath $item.FullName).GetOwner([Security.Principal.SecurityIdentifier])) }
    $refuse = { param($item) throw "The state folder $StateDir holds an item that is a link or not owned by an administrator ($($item.FullName)). Delete the folder or pass another -StateDir, then run again." }
    # The folder is closed to everyone but administrators below. An existing folder that holds files but none of this
    # script's (-StateDir $HOME\Documents, a typo) would lock its owner out, so it is refused rather than taken over.
    if (Test-Path -LiteralPath $StateDir) {
        $inside = @(Get-ChildItem -LiteralPath $StateDir -Force -ErrorAction Stop)
        $ours = @($inside | Where-Object { $_.Name -like 'state*.json*' -or $_.Name -like 'journal*.jsonl' -or $_.Name -like 'run-*.log' })
        if ($inside.Count -gt 0 -and $ours.Count -eq 0) {
            throw "The state folder $StateDir already holds other files and none of FocusedTweaks'. It would be closed to everyone but administrators, so it is not used. Pass an empty or new folder to -StateDir."
        }
    }
    # New-Item -Force also succeeds on a folder someone created a moment earlier, so the owner is checked either way.
    if (-not (Test-Path -LiteralPath $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
    $folder = Get-Item -LiteralPath $StateDir -Force
    if (& $isForeign $folder) { & $refuse $folder }
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($owner in $admins, $system) {
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($owner, 'FullControl', 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
    }
    Set-Acl -LiteralPath $StateDir -AclObject $acl
    # Closed now, so nobody can add anything while the contents are checked.
    $children = @(Get-CleanupTree -Path $StateDir)
    foreach ($child in $children) { if (& $isForeign $child) { & $refuse $child } }
    # Make existing files and folders inherit the closed permissions instead of the old open ones. Only the children are
    # reset: resetting the folder itself would give back the inherited, open permissions.
    if ($children.Count -gt 0) {
        & icacls.exe (Join-Path $StateDir '*') /reset /T /C /Q | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "icacls could not reset the permissions inside $StateDir ($LASTEXITCODE)." }
    }
}

function Test-NameMatch {
    param([string]$Name, [string[]]$Patterns)
    foreach ($p in $Patterns) { if ($Name -like $p) { return $true } }
    return $false
}
#endregion

#region Registry primitives (full key names, .NET API, TrustedInstaller fallback) ----------
$script:Hives = @{
    'HKEY_LOCAL_MACHINE' = [Microsoft.Win32.RegistryHive]::LocalMachine
    'HKEY_CURRENT_USER'  = [Microsoft.Win32.RegistryHive]::CurrentUser
    'HKEY_USERS'         = [Microsoft.Win32.RegistryHive]::Users
    'HKEY_CLASSES_ROOT'  = [Microsoft.Win32.RegistryHive]::ClassesRoot
}

function ConvertTo-FullRegPath {
    param([Parameter(Mandatory)][string]$Path)
    $p = $Path -replace '^Registry::', ''
    $p = $p -replace '^HKLM:?\\', 'HKEY_LOCAL_MACHINE\'
    $p = $p -replace '^HKCU:?\\', 'HKEY_CURRENT_USER\'
    $p = $p -replace '^HKU:?\\', 'HKEY_USERS\'
    $p = $p -replace '^HKCR:?\\', 'HKEY_CLASSES_ROOT\'
    # Upstream writes to ControlSet001, which is only the active set on most machines. CurrentControlSet always is.
    $p = $p -replace '^HKEY_LOCAL_MACHINE\\SYSTEM\\ControlSet001\\', 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\'
    return $p.TrimEnd('\')
}

function Split-RegPath {
    param([string]$Full)
    $i = $Full.IndexOf('\')
    if ($i -lt 0) { return @($Full, '') }
    return @($Full.Substring(0, $i), $Full.Substring($i + 1))
}

function Open-RegKey {
    param([string]$Full, [switch]$Write, [switch]$Create)
    $parts = Split-RegPath $Full
    $hive = $script:Hives[$parts[0].ToUpperInvariant()]
    if ($null -eq $hive) { throw "Unsupported registry root: $($parts[0])" }
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive, [Microsoft.Win32.RegistryView]::Default)
    try {
        if ($Create) { return $base.CreateSubKey($parts[1], $true) }
        return $base.OpenSubKey($parts[1], [bool]$Write)
    }
    finally { $base.Close() }
}

function ConvertTo-StoredValue {
    param($Value, [string]$Kind)
    switch ($Kind) {
        'Binary' { return (($Value | ForEach-Object { '{0:x2}' -f $_ }) -join '') }
        'None' { return '' }
        default { return $Value }
    }
}

function ConvertFrom-StoredValue {
    param($Value, [string]$Kind)
    switch ($Kind) {
        'Binary' {
            $s = [string]$Value
            $bytes = New-Object byte[] ($s.Length / 2)
            for ($i = 0; $i -lt $bytes.Length; $i++) { $bytes[$i] = [Convert]::ToByte($s.Substring($i * 2, 2), 16) }
            , $bytes
        }
        'MultiString' { , ([string[]]$Value) }
        'DWord' { [int]$Value }
        'QWord' { [long]$Value }
        default { $Value }
    }
}

function Get-RegSnapshot {
    param([string]$Full, [string]$Name)
    $existed = $false; $kind = $null; $value = $null
    $key = Open-RegKey -Full $Full
    if ($key) {
        try {
            if ($key.GetValueNames() -contains $Name) {
                $existed = $true
                $kind = $key.GetValueKind($Name).ToString()
                $value = ConvertTo-StoredValue -Value $key.GetValue($Name, $null, 'DoNotExpandEnvironmentNames') -Kind $kind
            }
        }
        finally { $key.Close() }
    }
    [pscustomobject]@{ Path = $Full; Name = $Name; Existed = $existed; Kind = $kind; Value = $value }
}

function Get-MissingKeyEvents {
    # Journal events for the keys a write is about to create, so -Revert can remove them again. Restoring the values
    # alone would leave empty keys behind, and an empty right click menu key still shows up as a menu entry.
    param([string]$Full)
    $missing = @()
    $path = $Full
    while ($path.Contains('\')) {
        try { $key = Open-RegKey -Full $path }
        catch { break }   # exists but is not readable, so it was not created by this run
        if ($key) { $key.Close(); break }
        $missing += $path
        $path = $path.Substring(0, $path.LastIndexOf('\'))
    }
    # Shallowest first, so a rollback, which goes newest first, removes the deepest key before its parent.
    [array]::Reverse($missing)
    foreach ($m in $missing) { if (@($script:State.CreatedKeys) -notcontains $m) { [ordered]@{ Op = 'Add'; Section = 'CreatedKeys'; Item = $m } } }
}

function New-RegChangeEvents {
    # The journal lines that announce one registry write or removal, in the order they apply: the keys it creates, the
    # original value the first time this value is seen (a set gives a fast test; device options record thousands),
    # and last the change itself, which keeps the value as it is right now for a rollback of the step.
    param([string]$Full, [string]$Name, [string]$After, [switch]$SkipKeys)
    $before = Get-RegSnapshot -Full $Full -Name $Name
    if (-not $SkipKeys) { Get-MissingKeyEvents -Full $Full }
    if (-not $script:RecordedReg.Contains("$Full|$Name")) { [ordered]@{ Op = 'Add'; Section = 'Registry'; Item = $before } }
    [ordered]@{ Op = 'Change'; Kind = 'Registry'; Target = "$Full\$(Show-RegName $Name)"; Before = $before; After = $After }
}

function Format-RegIntent {
    param($Value, [string]$Kind)
    if ($Kind -eq 'Binary') { return '<binary> (Binary)' }
    return '{0} ({1})' -f (@($Value) -join ','), $Kind
}

function Complete-RegChange {
    # docs/AUDIT.md A-06: every write is read back. Returns the journal line with OK or MISMATCH; a mismatch is also
    # logged, unless -Quiet (the batched device writes report one summary instead).
    param([Parameter(Mandatory)]$Change, [string]$Full, [string]$Name, $Value, [string]$Kind, [switch]$Quiet)
    $expected = Format-RegIntent -Value $Value -Kind $Kind
    if (Test-RegValueNow -Full $Full -Name $Name -Value $Value -Kind $Kind) { return New-ChangeResult -Change $Change -Result 'OK' -Now $expected }
    $now = Format-RegValueShort (Get-RegSnapshot -Full $Full -Name $Name)
    if (-not $Quiet) { Write-Log "MISMATCH: $Full\$(Show-RegName $Name) reads back as $now, expected $expected. Windows or security software may protect it." 'WARN' }
    return New-ChangeResult -Change $Change -Result 'MISMATCH' -Now $now
}

function Remove-CreatedKeys {
    # Deepest first, and only keys that are empty again: anything added to them since is left alone.
    foreach ($full in @($script:State.CreatedKeys | Sort-Object { $_.Length } -Descending)) { Undo-CreatedKey -Full $full }
}

function Show-RegName { param([string]$Name) if ($Name -eq '') { '(default)' } else { $Name } }

function Invoke-Native {
    # Runs a native command and returns its stdout and stderr as one string; $LASTEXITCODE is set as usual.
    # Windows PowerShell 5.1 turns redirected stderr into error records, which stop the script under 'Stop' as soon
    # as a command prints any error text (2>&1 and *> $null alike), so the redirect runs under 'Continue' here.
    param([Parameter(Mandatory)][string]$FilePath, [string[]]$ArgumentList = @())
    $saved = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { return (& $FilePath @ArgumentList 2>&1 | ForEach-Object { "$_" }) -join "`n" }
    finally { $ErrorActionPreference = $saved }
}

function Test-AccessDenied {
    param($ErrorRecord)
    $e = $ErrorRecord.Exception
    while ($e) {
        if ($e -is [System.UnauthorizedAccessException] -or $e -is [System.Security.SecurityException]) { return $true }
        if ($e.Message -match 'denied|not allowed|privilege') { return $true }
        $e = $e.InnerException
    }
    return $false
}

function Invoke-AsTI {
    # Runs a PowerShell command as TrustedInstaller by briefly pointing the TrustedInstaller service at it.
    # The service path is always restored to the default afterwards.
    param([Parameter(Mandatory)][string]$PsCommand)
    # docs/AUDIT.md A-18: endpoint security flags repointing a service (MITRE ATT&CK T1543.003). -NoTrustedInstaller
    # never does it; callers read the result back, so what this left out shows up as a MISMATCH, not a failure.
    if ($NoTrustedInstaller) { $Ctx.TiSkipped++; return $false }
    $Ctx.TiCount++
    $flag = Join-Path $env:TEMP ('ft-ti-{0}.done' -f [guid]::NewGuid().ToString('N'))
    $wrapped = "try { $PsCommand } catch { } ; New-Item -ItemType File -Force -Path $(ConvertTo-PsLiteral $flag) | Out-Null"
    $b64 = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($wrapped))
    $tiExe = Join-Path $env:SystemRoot 'servicing\TrustedInstaller.exe'
    $stopTi = {
        try { Stop-Service -Name TrustedInstaller -Force -ErrorAction Stop -WarningAction Stop }
        catch { $null = Invoke-Native taskkill.exe @('/im', 'trustedinstaller.exe', '/f') }
    }
    & $stopTi
    & sc.exe config TrustedInstaller binPath= "cmd.exe /c powershell.exe -NoProfile -EncodedCommand $b64" | Out-Null
    $ok = $false
    try {
        & sc.exe start TrustedInstaller | Out-Null
        $deadline = (Get-Date).AddSeconds(30)
        while (-not (Test-Path -LiteralPath $flag) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
    }
    finally {
        & sc.exe config TrustedInstaller binPath= "`"$tiExe`"" | Out-Null
        & $stopTi
        $ok = Test-Path -LiteralPath $flag
        Remove-Item -LiteralPath $flag -Force -ErrorAction SilentlyContinue
    }
    return $ok
}

function Repair-TrustedInstallerPath {
    # Invoke-AsTI points the TrustedInstaller service at a command for a moment. If a run was killed in that moment
    # (window closed, power cut), the service keeps that command and Windows servicing and updates fail. Put it back.
    $default = Join-Path $env:SystemRoot 'servicing\TrustedInstaller.exe'
    $snap = Get-RegSnapshot -Full 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\TrustedInstaller' -Name 'ImagePath'
    if (-not $snap.Existed) { return }
    $now = [Environment]::ExpandEnvironmentVariables([string]$snap.Value).Trim().Trim('"')
    if ($now -ieq $default) { return }
    if (Test-DryRun "repair the TrustedInstaller service path, which points at '$now'") { return }
    & sc.exe config TrustedInstaller binPath= "`"$default`"" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not repair the TrustedInstaller service path ($LASTEXITCODE). It points at '$now'." }
    Write-Log "TrustedInstaller service path repaired. It pointed at '$now', left by an interrupted run." 'WARN'
}

function ConvertTo-PsLiteral {
    # Single quoted PowerShell string. PowerShell also treats the typographic single quotes as quotes, so they are doubled too.
    param([AllowEmptyString()][string]$Text)
    $quotes = "'" + [string]::Join('', [char[]](0x2018, 0x2019, 0x201A, 0x201B))
    return "'" + [regex]::Replace($Text, '([' + [regex]::Escape($quotes) + '])', '$1$1') + "'"
}

function Format-TiRegAdd {
    param([string]$Full, [string]$Name, $Value, [string]$Kind)
    $q = { param($s) ConvertTo-PsLiteral ([string]$s) }
    $nameArg = if ($Name -eq '') { '/ve' } else { '/v ' + (& $q $Name) }
    switch ($Kind) {
        'DWord' { $t = 'REG_DWORD'; $d = '/d ' + [uint32]([BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$Value), 0)) }
        'QWord' { $t = 'REG_QWORD'; $d = '/d ' + [uint64]([BitConverter]::ToUInt64([BitConverter]::GetBytes([long]$Value), 0)) }
        'String' { $t = 'REG_SZ'; $d = '/d ' + (& $q $Value) }
        'ExpandString' { $t = 'REG_EXPAND_SZ'; $d = '/d ' + (& $q $Value) }
        'Binary' { $t = 'REG_BINARY'; $d = '/d ' + (& $q (ConvertTo-StoredValue -Value $Value -Kind 'Binary')) }
        'None' { $t = 'REG_NONE'; $d = '' }
        default { throw "Registry type $Kind is not supported through TrustedInstaller." }
    }
    return "& reg.exe add $(& $q $Full) $nameArg /t $t $d /f | Out-Null"
}

function Write-RegRaw {
    param([string]$Full, [string]$Name, $Value, [string]$Kind)
    if ($Kind -eq 'None') {
        $nameArgs = if ($Name -eq '') { @('/ve') } else { @('/v', $Name) }
        & reg.exe add $Full @nameArgs /t REG_NONE /f | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "reg.exe add failed for $Full ($LASTEXITCODE)" }
        return
    }
    $key = Open-RegKey -Full $Full -Create
    try { $key.SetValue($Name, $Value, [Microsoft.Win32.RegistryValueKind]$Kind) }
    finally { $key.Close() }
}

function Test-RegValueNow {
    param([string]$Full, [string]$Name, $Value, [string]$Kind)
    $now = Get-RegSnapshot -Full $Full -Name $Name
    if (-not $now.Existed) { return $false }
    $expected = ConvertTo-StoredValue -Value $Value -Kind $Kind
    return (@($now.Value) -join ',') -eq (@($expected) -join ',')
}

function Test-RegValueIs {
    # True when the value already holds exactly this data and type.
    param([string]$Full, [string]$Name, $Value, [string]$Type)
    $snap = Get-RegSnapshot -Full $Full -Name $Name
    if (-not $snap.Existed -or $snap.Kind -ne $Type) { return $false }
    $want = ConvertTo-StoredValue -Value $Value -Kind $Type
    return ((@($snap.Value) -join ',') -ceq (@($want) -join ','))
}

function Set-RegValue {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Name,
        [Parameter(Mandatory)]$Value,
        [ValidateSet('DWord', 'String', 'ExpandString', 'QWord', 'Binary', 'MultiString', 'None')][string]$Type = 'DWord'
    )
    $full = ConvertTo-FullRegPath $Path
    if ($Ctx.Reapply -and (Test-RegValueIs -Full $full -Name $Name -Value $Value -Type $Type)) { return }
    if (Test-DryRun "set $full\$(Show-RegName $Name) = $(if ($Type -eq 'Binary') { '<binary>' } else { $Value }) ($Type)") { return }
    $change = $null
    try {
        $events = @(New-RegChangeEvents -Full $full -Name $Name -After (Format-RegIntent -Value $Value -Kind $Type))
        $change = $events[-1]
        Add-JournalEvents $events
        try { Write-RegRaw -Full $full -Name $Name -Value $Value -Kind $Type }
        catch {
            if (-not (Test-AccessDenied $_)) { throw }
            [void](Invoke-AsTI -PsCommand (Format-TiRegAdd -Full $full -Name $Name -Value $Value -Kind $Type))
        }
        Add-JournalEvents @(Complete-RegChange -Change $change -Full $full -Name $Name -Value $Value -Kind $Type)
    }
    catch {
        $Ctx.Failures++
        Write-Log "Registry write failed: $full\$(Show-RegName $Name). $($_.Exception.Message)" 'ERROR'
        if ($change) { Add-JournalEvents @(New-ChangeResult -Change $change -Result 'FAILED' -Now $_.Exception.Message) }
    }
}

function Remove-RegValueRaw {
    # Deletes one value, falling back to TrustedInstaller when administrators may read the key but not write it. The
    # key is opened inside the try: OpenSubKey(..., $true) itself throws on such keys, and that must reach the fallback.
    # Returns $false when the value stays because -NoTrustedInstaller left it out; any other value left behind throws.
    param([Parameter(Mandatory)][string]$Full, [Parameter(Mandatory)][AllowEmptyString()][string]$Name)
    if (-not (Get-RegSnapshot -Full $Full -Name $Name).Existed) { return $true }
    $tiSkipped = $false
    $key = $null
    try {
        $key = Open-RegKey -Full $Full -Write
        if ($key) { $key.DeleteValue($Name, $false) }
    }
    catch {
        if (-not (Test-AccessDenied $_)) { throw }
        $nameArg = if ($Name -eq '') { '/ve' } else { '/v ' + (ConvertTo-PsLiteral $Name) }
        $tiSkipped = $NoTrustedInstaller
        [void](Invoke-AsTI -PsCommand "& reg.exe delete $(ConvertTo-PsLiteral $Full) $nameArg /f | Out-Null")
    }
    finally { if ($key) { $key.Close() } }
    if (-not (Get-RegSnapshot -Full $Full -Name $Name).Existed) { return $true }
    if ($tiSkipped) { return $false }
    throw 'The value is still there, even after trying as TrustedInstaller.'
}

function Remove-RegValue {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Name)
    $full = ConvertTo-FullRegPath $Path
    if ($Ctx.Reapply -and -not (Get-RegSnapshot -Full $full -Name $Name).Existed) { return }
    if (Test-DryRun "delete value $full\$(Show-RegName $Name)") { return }
    $change = $null
    try {
        $events = @(New-RegChangeEvents -Full $full -Name $Name -After '<missing>' -SkipKeys)
        $change = $events[-1]
        Add-JournalEvents $events
        if (Remove-RegValueRaw -Full $full -Name $Name) { Add-JournalEvents @(New-ChangeResult -Change $change -Result 'OK' -Now '<missing>') }
        else {
            Write-Log "MISMATCH: $full\$(Show-RegName $Name) is still there. Windows lets only TrustedInstaller delete it, and -NoTrustedInstaller is set." 'WARN'
            Add-JournalEvents @(New-ChangeResult -Change $change -Result 'MISMATCH' -Now 'still present')
        }
    }
    catch {
        $Ctx.Failures++
        Write-Log "Registry value removal failed: $full\$(Show-RegName $Name). $($_.Exception.Message)" 'ERROR'
        if ($change) { Add-JournalEvents @(New-ChangeResult -Change $change -Result 'FAILED' -Now $_.Exception.Message) }
    }
}

function Remove-RegKey {
    param([Parameter(Mandatory)][string]$Path)
    $full = ConvertTo-FullRegPath $Path
    if ($Ctx.Reapply) {
        $exists = Open-RegKey -Full $full
        if (-not $exists) { return }
        $exists.Close()
    }
    if (Test-DryRun "delete key $full (a backup is exported first)") { return }
    $change = $null
    try {
        $probe = Open-RegKey -Full $full
        if (-not $probe) { return }
        $probe.Close()
        $dir = Join-Path $StateDir 'keys'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        # docs/AUDIT.md A-02: every deletion gets its own export, also on a later run, because the key may hold entries
        # added since the last one. -Revert imports them all, newest first, so the oldest (the original) wins.
        $file = Join-Path $dir ('{0}-{1:yyyyMMdd-HHmmss-fff}.reg' -f ($full -replace '[\\/:*?"<>| {}]', '_'), (Get-Date))
        & reg.exe export $full $file /y | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Could not back up $full, so it was not deleted." }
        $change = [ordered]@{ Op = 'Change'; Kind = 'RegistryKey'; Target = $full; Before = $file; After = '<deleted>' }
        Add-JournalEvents @([ordered]@{ Op = 'Add'; Section = 'KeyBackups'; Item = [pscustomobject]@{ Path = $full; File = $file } }, $change)
        $parts = Split-RegPath $full
        $hive = $script:Hives[$parts[0].ToUpperInvariant()]
        $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive, [Microsoft.Win32.RegistryView]::Default)
        try { $base.DeleteSubKeyTree($parts[1], $false) }
        catch {
            if (-not (Test-AccessDenied $_)) { throw }
            [void](Invoke-AsTI -PsCommand "& reg.exe delete $(ConvertTo-PsLiteral $full) /f | Out-Null")
        }
        finally { $base.Close() }
        $gone = $null -eq (Open-RegKey -Full $full)
        Add-JournalEvents @(New-ChangeResult -Change $change -Result $(if ($gone) { 'OK' } else { 'MISMATCH' }) -Now $(if ($gone) { '<deleted>' } else { 'still present' }))
        if (-not $gone) { Write-Log "MISMATCH: the key $full is still present after deleting it." 'WARN' }
    }
    catch {
        $Ctx.Failures++
        Write-Log "Registry key removal failed: $full. $($_.Exception.Message)" 'ERROR'
        if ($change) { Add-JournalEvents @(New-ChangeResult -Change $change -Result 'FAILED' -Now $_.Exception.Message) }
    }
}

function Restore-KeyBackups {
    # Newest export first: where exports of the same key overlap, the oldest one, the original, is imported last and
    # wins, while entries that only a later export holds come back too. reg.exe reports success on stderr, which
    # Windows PowerShell 5.1 turns into an error record that stops the step even when redirected, so cmd.exe
    # swallows the output and only the exit code counts.
    $backups = @($script:State.KeyBackups)
    [array]::Reverse($backups)
    foreach ($k in $backups) {
        if (-not (Test-Path -LiteralPath $k.File)) { Write-Log "Registry key backup $($k.File) is missing, so $($k.Path) cannot be restored from it." 'WARN'; continue }
        $null = & cmd.exe /d /c "reg.exe import `"$($k.File)`" >nul 2>&1"
        if ($LASTEXITCODE -ne 0) { Write-Log "Could not import $($k.File) (reg.exe exit $LASTEXITCODE)" 'WARN' }
    }
}

function Restore-RegValue {
    param($Entry)
    if ($Entry.Existed) {
        $value = ConvertFrom-StoredValue -Value $Entry.Value -Kind $Entry.Kind
        try { Write-RegRaw -Full $Entry.Path -Name $Entry.Name -Value $value -Kind $Entry.Kind }
        catch {
            if (-not (Test-AccessDenied $_)) { throw }
            [void](Invoke-AsTI -PsCommand (Format-TiRegAdd -Full $Entry.Path -Name $Entry.Name -Value $value -Kind $Entry.Kind))
            if ($NoTrustedInstaller) { Write-Log "Not restored: $($Entry.Path)\$(Show-RegName $Entry.Name). Windows lets only TrustedInstaller write it, and -NoTrustedInstaller is set." 'WARN' }
        }
    }
    elseif (-not (Remove-RegValueRaw -Full $Entry.Path -Name $Entry.Name)) {
        Write-Log "Not restored: $($Entry.Path)\$(Show-RegName $Entry.Name) is still there. Windows lets only TrustedInstaller delete it, and -NoTrustedInstaller is set." 'WARN'
    }
}

function Set-TweakList {
    param([object[]]$Tweaks)
    foreach ($t in $Tweaks) { Set-RegValue -Path $t.Path -Name $t.Name -Value $t.Value -Type $t.Type }
}

#endregion

#region Upstream registry file parser -----------------------------------------------------
function ConvertFrom-RegHex {
    param([string]$Body)
    $out = [System.Collections.Generic.List[byte]]::new()
    foreach ($tok in ($Body -split ',')) {
        $t = $tok.Trim()
        if ($t) { $out.Add([Convert]::ToByte($t, 16)) }
    }
    , $out.ToArray()
}

function ConvertFrom-RegText {
    param([Parameter(Mandatory)][string]$Text)
    $ops = [System.Collections.Generic.List[object]]::new()
    $rawLines = ($Text -replace "`r`n", "`n" -replace "`r", "`n") -split "`n"

    # Join hex values that continue over several lines with a trailing backslash.
    $lines = [System.Collections.Generic.List[string]]::new()
    $cont = $null
    foreach ($raw in $rawLines) {
        $line = $raw.Trim()
        if ($null -ne $cont) {
            if ($line.EndsWith('\')) { $cont += $line.Substring(0, $line.Length - 1) }
            else { $lines.Add($cont + $line); $cont = $null }
            continue
        }
        if ($line -match '^(?:"[^"]*"|@)=hex(?:\([0-9a-fA-F]+\))?:.*\\$') { $cont = $line.Substring(0, $line.Length - 1); continue }
        $lines.Add($line)
    }

    $group = ''; $key = $null
    foreach ($line in $lines) {
        if (-not $line -or $line.StartsWith('Windows Registry Editor')) { continue }
        if ($line.StartsWith(';')) { $group = $line.TrimStart(';').Trim(); continue }
        if ($line -match '^\[(-?)(.+)\]$') {
            if ($Matches[1] -eq '-') {
                $ops.Add([pscustomobject]@{ Group = $group; Action = 'DeleteKey'; Path = $Matches[2]; Name = $null; Type = $null; Value = $null })
                $key = $null
            }
            else { $key = $Matches[2] }
            continue
        }
        if ($null -eq $key) { continue }
        if ($line -notmatch '^(?:"((?:[^"\\]|\\.)*)"|@)=(.*)$') { continue }
        $name = if ($line[0] -eq '@') { '' } else { [regex]::Replace($Matches[1], '\\(.)', '$1') }
        $rhs = $Matches[2].Trim()
        $op = [pscustomobject]@{ Group = $group; Action = 'Set'; Path = $key; Name = $name; Type = $null; Value = $null }
        if ($rhs -eq '-') { $op.Action = 'DeleteValue' }
        elseif ($rhs -match '^dword:([0-9a-fA-F]{1,8})$') {
            $op.Type = 'DWord'
            $op.Value = [BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]::Parse($Matches[1], 'AllowHexSpecifier')), 0)
        }
        elseif ($rhs -match '^"(.*)"$') { $op.Type = 'String'; $op.Value = [regex]::Replace($Matches[1], '\\(.)', '$1') }
        elseif ($rhs -match '^hex(?:\(([0-9a-fA-F]+)\))?:(.*)$') {
            $code = if ($Matches[1]) { $Matches[1].ToLowerInvariant() } else { '3' }
            $bytes = ConvertFrom-RegHex $Matches[2]
            $supported = $true
            switch ($code) {
                '3' { $op.Type = 'Binary'; $op.Value = $bytes }
                '0' { $op.Type = 'None'; $op.Value = $bytes }
                '2' { $op.Type = 'ExpandString'; $op.Value = [Text.Encoding]::Unicode.GetString($bytes).TrimEnd([char]0) }
                '7' { $op.Type = 'MultiString'; $op.Value = [string[]]([Text.Encoding]::Unicode.GetString($bytes).TrimEnd([char]0) -split [char]0) }
                'b' { $op.Type = 'QWord'; $op.Value = [BitConverter]::ToInt64(($bytes + (New-Object byte[] 8))[0..7], 0) }
                default { $supported = $false }
            }
            if (-not $supported) { continue }
        }
        else { continue }
        $ops.Add($op)
    }
    , $ops
}

function Get-RegGroupOption {
    param([string]$Title)
    switch -Wildcard ($Title) {
        'Disable core isolation*' { return 'CoreIsolation' }
        'Disable user account control' { return 'Uac' }
        'Remove logons' { return 'RunKeys' }
        'Privacy deny*' { return 'PrivacyDenials' }
        'Disable lock' { return 'HideLockOption' }
        'Disable sleep' { return 'HideSleepOption' }
        'Disable hibernate' { return 'RegHibernateOff' }
        'Enable end task*' { return 'TaskbarEndTask' }
        '100% DPI scaling' { return 'ForceDpi100' }
        'Disable fix scaling for apps' { return 'ForceDpi100' }
        'Disable automatic maintenance' { return 'NoAutoMaintenance' }
        # Upstream groups that do the same job as an existing option belong to it, so skipping the option
        # really keeps the feature (before, the Registry option still applied them).
        'Turn off enhance pointer precision' { return 'MouseAccel' }
        'Disable notifications' { return 'NotificationSettings' }
        'Disable sleep study' { return 'SleepStudy' }
        'Disable background apps global' { return 'PrivacyDenials' }
        'Disable fault tolerant heap' { return 'FaultTolerantHeap' }
        'Disable delivery optimization' { return 'SvcDeliveryOpt' }
        'Turn on hardware accelerated GPU scheduling' { return 'HardwareGpuScheduling' }
        default { return 'Registry' }
    }
}

# A single upstream value can need its own option when its side effect is out of proportion to its group.
# NoRecentDocsHistory sits in two unrelated groups and quietly breaks Quick Access pins.
function Get-RegOpOption {
    param($Op)
    if ($Op.Name -eq 'NoRecentDocsHistory') { return 'NoRecentDocsHistory' }
    return Get-RegGroupOption $Op.Group
}

function Show-RegGroups {
    $ops = ConvertFrom-RegText -Text $UpstreamRegText
    $ops | Group-Object Group | ForEach-Object {
        Write-Host ('{0,-22} {1,3} item(s)  {2}' -f (Get-RegGroupOption $_.Name), $_.Count, $_.Name)
    }
}

function Test-HagsDriverSupport {
    # Hardware accelerated GPU scheduling needs a WDDM 2.7 driver (DirectX blog, June 2020). The first field of a
    # display driver's version is the WDDM version it is built for (27 = WDDM 2.7, 31 = WDDM 3.1); the Microsoft Basic
    # Display Adapter reports 10.x. One capable adapter is enough, so hybrid graphics laptops qualify.
    param([string[]]$DriverVersions = @())
    foreach ($v in $DriverVersions) {
        $m = [regex]::Match([string]$v, '^(\d+)\.')
        if ($m.Success -and [int]$m.Groups[1].Value -ge 27) { return $true }
    }
    return $false
}

function Get-GatedRegOptions {
    # Upstream registry options that this machine cannot use, with the reason. Their values are not written, and the
    # health check notes them instead of judging them.
    $gated = @{}
    if ($Opt['HardwareGpuScheduling']) {
        $versions = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object { [string]$_.DriverVersion } | Where-Object { $_ })
        if (-not (Test-HagsDriverSupport -DriverVersions $versions)) {
            $found = 'none'; if ($versions.Count -gt 0) { $found = $versions -join ', ' }
            $gated['HardwareGpuScheduling'] = "no display driver is WDDM 2.7 or later (driver versions found: $found)"
        }
    }
    return $gated
}

function Test-StartupKept {
    param([string]$Name)
    return (Test-NameMatch $Name $StartupKeepBuiltIn) -or (Test-NameMatch $Name $StartupKeep)
}

function Remove-StartupEntries {
    # RunKeys: every value of a Run key goes, except the kept ones. Each removal is journaled with its value, so
    # -Revert puts back exactly what was there, and entries added later are never touched by -Revert.
    param([Parameter(Mandatory)][string]$Path)
    $full = ConvertTo-FullRegPath $Path
    $key = Open-RegKey -Full $full
    if (-not $key) { return }
    try { $names = @($key.GetValueNames() | Where-Object { $_ }) } finally { $key.Close() }
    $kept = @($names | Where-Object { Test-StartupKept $_ })
    foreach ($n in @($names | Where-Object { -not (Test-StartupKept $_) })) {
        Remove-RegValue -Path $full -Name $n
        if (-not $Ctx.DryRun -and -not (Get-RegSnapshot -Full $full -Name $n).Existed) { Write-Log "Startup entry removed: $n ($full)" 'OK' }
    }
    if ($kept.Count -gt 0) { Write-Log "Startup entries kept in $full`: $($kept -join ', ')" }
}

function Import-UpstreamRegistry {
    $ops = ConvertFrom-RegText -Text $UpstreamRegText
    $applied = 0; $byOption = 0; $byGroup = 0
    $gated = Get-GatedRegOptions
    foreach ($g in $gated.Keys) { Write-Log "$g skipped on this PC: $($gated[$g])." 'WARN' }
    foreach ($op in $ops) {
        $Ctx.JournalOption = Get-RegOpOption $op
        if (-not $Opt[$Ctx.JournalOption]) { $byOption++; continue }
        if ($gated.ContainsKey($Ctx.JournalOption)) { $byOption++; continue }
        if (Test-NameMatch $op.Group $SkipRegGroup) { $byGroup++; continue }
        switch ($op.Action) {
            'Set' { Set-RegValue -Path $op.Path -Name $op.Name -Value $op.Value -Type $op.Type }
            'DeleteValue' { Remove-RegValue -Path $op.Path -Name $op.Name }
            'DeleteKey' {
                # The Run keys lose their entries one by one, so -StartupKeep can spare some and -Revert restores each.
                if ($Ctx.JournalOption -eq 'RunKeys') { Remove-StartupEntries -Path $op.Path } else { Remove-RegKey -Path $op.Path }
            }
        }
        $applied++
    }
    Write-Log "Registry import: $applied item(s) processed, $byOption left out by option, $byGroup left out by -SkipRegGroup."
}
#endregion

if ($ListRegGroups) { Show-RegGroups; exit 0 }

#region Hosts file ------------------------------------------------------------------------
function Remove-HostsText {
    param([string]$Text, [string]$Name)
    $n = [regex]::Escape($Name)
    return [regex]::Replace($Text, "(?ms)^# FocusedTweaks BEGIN $n\r?\n.*?^# FocusedTweaks END $n\r?\n?", '')
}

function Write-HostsFile {
    param([string]$Text)
    $enc = New-Object System.Text.UTF8Encoding($false)
    for ($i = 1; $i -le 5; $i++) {
        try { [IO.File]::WriteAllText($HostsPath, $Text, $enc); return }
        catch [System.IO.IOException] { Start-Sleep -Milliseconds 600 }
    }
    throw 'The hosts file is locked or protected (security software can block this).'
}

function Set-HostsBlock {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string[]]$Domains)
    $block = "# FocusedTweaks BEGIN $Name`r`n" + (($Domains | ForEach-Object { "0.0.0.0 $_" }) -join "`r`n") + "`r`n# FocusedTweaks END $Name`r`n"
    if ($Ctx.Reapply -and ([IO.File]::ReadAllText($HostsPath)).Contains($block)) { return }
    if (Test-DryRun "add $($Domains.Count) entries to the hosts file ($Name)") { return }
    $backup = Join-Path $StateDir 'hosts.original'
    if (-not (Test-Path -LiteralPath $backup)) { Copy-Item -LiteralPath $HostsPath -Destination $backup -Force }
    $text = Remove-HostsText -Text ([IO.File]::ReadAllText($HostsPath)) -Name $Name
    if ($text.Length -gt 0 -and -not $text.EndsWith("`n")) { $text += "`r`n" }
    if (-not (Test-RecordedFirst $script:State.Hosts { param($e) $e -eq $Name })) { Add-StateRecord -Section 'Hosts' -Item $Name }
    Write-HostsFile -Text ($text + $block)
    Write-Log "Hosts file: blocked $($Domains.Count) domain(s) ($Name)." 'OK'
}
#endregion

#region Software: packages, debloat, NVIDIA ----------------------------------------------
function ConvertFrom-DmtfDate {
    # System Restore stores times as DMTF text (yyyyMMddHHmmss.ffffff+UUU, UUU = minutes from UTC). Local time, or $null.
    param($Value)
    if ($Value -is [DateTime]) { return $Value }
    $m = [regex]::Match([string]$Value, '^(\d{14})\.\d{6}([+-])(\d{3})$')
    if (-not $m.Success) { return $null }
    $clock = [DateTime]::ParseExact($m.Groups[1].Value, 'yyyyMMddHHmmss', [Globalization.CultureInfo]::InvariantCulture)
    $offset = [TimeSpan]::FromMinutes([int]$m.Groups[3].Value)
    if ($m.Groups[2].Value -eq '-') { $offset = $offset.Negate() }
    return ([DateTimeOffset]::new($clock, $offset)).LocalDateTime
}

function Get-RestorePoints {
    # Through CIM, which works in Windows PowerShell 5.1 and PowerShell 7 alike (Get-ComputerRestorePoint is 5.1 only).
    return @(Get-CimInstance -Namespace 'root/default' -ClassName 'SystemRestore' -ErrorAction SilentlyContinue)
}

function Test-RestorePointSince {
    param([DateTime]$Since, [object[]]$Points = @())
    foreach ($p in $Points) {
        $made = ConvertFrom-DmtfDate $p.CreationTime
        if ($made -and $made -ge $Since.AddSeconds(-2)) { return $true }
    }
    return $false
}

function Invoke-Checkpoint {
    # Asks Windows for a restore point and returns what it said when it refused: the error, or the warning Windows
    # gives when one was made in the last 24 hours. Empty when it said nothing.
    $said = $null
    try { Checkpoint-Computer -Description 'Before FocusedTweaks' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop -WarningAction SilentlyContinue -WarningVariable said }
    catch { return $_.Exception.Message }
    return ((@($said) | ForEach-Object { "$_" }) -join ' ').Trim()
}

function New-SafetyRestorePoint {
    # docs/AUDIT.md A-07: a restore point counts only when System Restore lists one made since this step started, so a
    # refusal that arrives as a warning (one per 24 hours) is not mistaken for success. Returns Created and Reason.
    $start = Get-Date
    $reason = Invoke-Checkpoint
    if (Test-RestorePointSince -Since $start -Points (Get-RestorePoints)) {
        Write-Log 'Restore point created (System Restore lists it).' 'OK'
        return [pscustomobject]@{ Created = $true; Reason = '' }
    }
    if (-not $reason) { $reason = 'Checkpoint-Computer reported nothing, but System Restore lists no restore point made since the run started.' }
    if ($Opt['EnableSystemRestore']) {
        Write-Log "Restore point not created. Windows said: $reason Turning System Protection on for $env:SystemDrive and trying again (EnableSystemRestore)."
        try {
            # Same approach as other tweak scripts: allow several restore points per day, switch System Protection on, retry.
            Set-RegValue -Path 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' -Name 'SystemRestorePointCreationFrequency' -Value 0
            Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
        }
        catch { $reason = "$reason Turning System Protection on failed: $($_.Exception.Message)" }
        $retry = Invoke-Checkpoint
        if (Test-RestorePointSince -Since $start -Points (Get-RestorePoints)) {
            Write-Log 'Restore point created after turning System Protection on (-Revert does not turn it off again).' 'OK'
            return [pscustomobject]@{ Created = $true; Reason = '' }
        }
        if ($retry) { $reason = $retry }
    }
    $hint = " Run with -Enable EnableSystemRestore to turn System Protection on for $env:SystemDrive and allow more than one restore point a day."
    if ($Opt['EnableSystemRestore']) { $hint = ' The System Restore or Volume Shadow Copy service may be disabled on this machine.' }
    Write-Log "Restore point NOT created. Windows said: $reason$hint" 'WARN'
    return [pscustomobject]@{ Created = $false; Reason = $reason }
}

function Confirm-NoRestorePoint {
    # A run that turns off mitigations and deletes tasks should not start without a way back unless the user agrees.
    param([string]$Reason)
    if ($Force) { Write-Log "Continuing without a restore point because of -Force. Reason it failed: $Reason" 'WARN'; return $true }
    $answer = Read-Host "No restore point was created ($Reason). -Revert still undoes what this script records. Type YES to continue without one"
    return ($answer -ceq 'YES')
}

function Install-RuntimePackages {
    # -Soft: a package that fails to install is a warning, not a failure (the tool bundle depends on third party download links).
    param([string[]]$Ids = $PackageIds, [switch]$Soft)
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
        Write-Log 'winget not found in this session (common on a fresh VM). Update App Installer from the Microsoft Store, open a new elevated window and run again.' 'WARN'
        return
    }
    $acceptable = @(0, -1978335189, -1978335135)
    $nvidia = Test-NvidiaGpu
    foreach ($id in $Ids) {
        if ($NvidiaOnlyPackages -contains $id -and -not $nvidia) { Write-Log "Package $id skipped: no NVIDIA GPU."; continue }
        if (Test-DryRun "winget install $id") { continue }
        # Tools this script later runs elevated go into an administrator-only folder (see Find-ProfileInspector).
        $scope = @()
        if ($NvidiaOnlyPackages -contains $id) { $scope = @('--scope', 'machine') }
        & winget.exe install --id $id --exact --silent --disable-interactivity --accept-package-agreements --accept-source-agreements @scope | Out-Null
        if ($acceptable -contains $LASTEXITCODE) { Write-Log "Package ready: $id" 'OK' }
        elseif ($Soft) { Write-Log "Package $id was not installed (winget exit code $LASTEXITCODE). Its download link may be broken; try later with: winget install $id" 'WARN' }
        else { $Ctx.Failures++; Write-Log "Package $id returned exit code $LASTEXITCODE (check the ID with: winget search $id)" 'ERROR' }
    }
}

function Remove-BloatApps {
    if ($PSVersionTable.PSEdition -eq 'Core') { Import-Module Appx -UseWindowsPowerShell -WarningAction SilentlyContinue }
    $removed = 0
    foreach ($pkg in @(Get-AppxPackage -AllUsers | Where-Object { -not $_.IsFramework -and -not $_.NonRemovable })) {
        if (-not (Test-NameMatch $pkg.Name $AppsToRemove)) { continue }
        if (Test-NameMatch $pkg.Name $KeepApps) { Write-Log "Kept (protected): $($pkg.Name)"; continue }
        # -Reapply removes only apps the earlier run removed that came back, never ones installed since.
        if ($Ctx.Reapply -and @($script:State.Removed) -notcontains $pkg.Name) { continue }
        if (Test-DryRun "remove app $($pkg.Name)") { continue }
        try {
            Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction Stop
            Add-StateRecord -Section 'Removed' -Item $pkg.Name; $removed++
            Write-Log "Removed app: $($pkg.Name)" 'OK'
        }
        catch { Write-Log "Could not remove $($pkg.Name). $($_.Exception.Message)" 'WARN' }
    }
    foreach ($prov in @(Get-AppxProvisionedPackage -Online)) {
        if (-not (Test-NameMatch $prov.DisplayName $AppsToRemove)) { continue }
        if (Test-NameMatch $prov.DisplayName $KeepApps) { continue }
        if ($Ctx.Reapply -and @($script:State.Removed) -notcontains $prov.DisplayName) { continue }
        if (Test-DryRun "remove provisioned app $($prov.DisplayName)") { continue }
        try { Remove-AppxProvisionedPackage -Online -PackageName $prov.PackageName -ErrorAction Stop | Out-Null; Write-Log "Removed provisioned app: $($prov.DisplayName)" 'OK' }
        catch { Write-Log "Could not remove provisioned $($prov.DisplayName). $($_.Exception.Message)" 'WARN' }
    }
    if (-not $Ctx.DryRun -and -not ($Ctx.Reapply -and $removed -eq 0)) { Write-Log "Debloat removed $removed installed app(s). Not reversible by -Revert, reinstall from the Store or winget." 'WARN' }
}

function Get-NvidiaInstallerPath {
    if ($NvidiaInstaller) {
        if (-not (Test-Path -LiteralPath $NvidiaInstaller -PathType Leaf)) { throw "Installer not found: $NvidiaInstaller" }
        return $NvidiaInstaller
    }
    # Same lookup service and URL patterns as upstream NvidiaAutoinstall.ps1 (GeForce desktop and notebook DCH drivers).
    $uri = 'https://gfwsl.geforce.com/services_toolkit/services/com/nvidia/services/AjaxDriverService.php' +
    '?func=DriverManualLookup&psid=120&pfid=929&osID=57&languageCode=1033&isWHQL=1&dch=1&sort1=0&numberOfResults=4'
    $version = $NvidiaVersion
    if (-not $version) {
        $resp = Invoke-RestMethod -Uri $uri -UseBasicParsing
        $versions = @($resp.IDS.downloadInfo.Version)
        if ($versions.Count -eq 0) { throw 'Could not read the driver list from NVIDIA. Pass -NvidiaVersion (for example 576.80) or -NvidiaInstaller.' }
        $version = $versions[0]
    }
    $num = $version -replace 'hf', ''
    $kind = if ($NvidiaNotebook) { 'notebook' } else { 'desktop' }
    $base = "https://international.download.nvidia.com/Windows/$version"
    $candidates = if ($version -like '*hf') {
        @("$base/$num-$kind-win10-win11-64bit-international-dch-hf.exe", "$base/$num-desktop-notebook-win10-win11-64bit-international-dch.hf.exe")
    }
    else { @("$base/$version-$kind-win10-win11-64bit-international-dch-whql.exe") }

    if (Test-DryRun "download the NVIDIA $kind driver $version from $($candidates[0])") { return $null }
    # Admin-only folder: a non-elevated process could swap a file in %TEMP% between the signature check and the elevated run.
    $dlDir = Join-Path $StateDir 'nvidia-download'
    New-Item -ItemType Directory -Path $dlDir -Force | Out-Null
    $dest = Join-Path $dlDir "nvidia-driver-$version.exe"
    foreach ($url in $candidates) {
        try {
            Write-Log "Downloading $url"
            try { Start-BitsTransfer -Source $url -Destination $dest -ErrorAction Stop }
            catch { Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing -ErrorAction Stop }
            if ((Test-Path -LiteralPath $dest) -and (Get-Item -LiteralPath $dest).Length -gt 100MB) { return $dest }
        }
        catch { Write-Log "Download failed for $url. $($_.Exception.Message)" 'WARN' }
    }
    throw "Could not download NVIDIA driver $version. Try -NvidiaVersion with another version, or download it from nvidia.com and use -NvidiaInstaller."
}

function Remove-NvidiaTelemetry {
    $store = Join-Path $env:windir 'System32\DriverStore\FileRepository'
    $dirs = @(Get-ChildItem -Path (Join-Path $store 'nv_dispi*') -Directory -ErrorAction SilentlyContinue)
    if ($dirs.Count -eq 0) { $dirs = @(Get-ChildItem -Path (Join-Path $store 'nvmdi*') -Directory -ErrorAction SilentlyContinue) }
    $plugins = '_DisplayDriverRAS.dll', '_NvMsgBusBroadcast.dll', '_nvtopps.dll', 'nvprofileupdaterplugin.dll', 'wksServicePlugin.dll', 'wksServicePluginZ.dll', '_NvGSTPlugin.dll'
    Stop-Service NVDisplay.ContainerLocalSystem -Force -ErrorAction SilentlyContinue
    foreach ($d in $dirs) {
        $targets = @()
        $dll = Join-Path $d.FullName 'NvTelemetry64.dll'
        if (Test-Path -LiteralPath $dll) { $targets += $dll }
        $pluginDir = Join-Path $d.FullName 'Display.NvContainer\plugins'
        if (Test-Path -LiteralPath $pluginDir) {
            $targets += @(Get-ChildItem -LiteralPath $pluginDir -Recurse -File | Where-Object { $plugins -contains $_.Name } | ForEach-Object { $_.FullName })
        }
        foreach ($f in $targets) {
            $null = Invoke-Native takeown.exe @('/f', $f)
            $null = Invoke-Native icacls.exe @($f, '/grant', '*S-1-5-32-544:F', '/t')
            Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $f) { Write-Log "Could not remove NVIDIA telemetry file: $f" 'WARN' }
            else { Write-Log "Removed NVIDIA telemetry file: $(Split-Path $f -Leaf)" 'OK' }
        }
    }
    foreach ($pattern in '*NvDriverUpdateCheckDaily*', '*NVIDIA GeForce Experience SelfUpdate*', '*NvProfileUpdaterDaily*', '*NvProfileUpdaterOnLogon*', '*NvTmRep_CrashReport*') {
        # Recorded like every other task change, so -Revert turns them back on.
        foreach ($task in @(Get-ScheduledTask -TaskName $pattern -ErrorAction SilentlyContinue)) { Disable-TaskRecorded -Task $task }
    }
    Start-Service NVDisplay.ContainerLocalSystem -ErrorAction SilentlyContinue
}

function Test-NvidiaGpu {
    return @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_ -and $_.PNPDeviceID -like 'PCI\VEN_10DE*' }).Count -gt 0
}

function Find-ProfileInspector {
    # This runs elevated, so only folders that need administrator rights to write are searched: never PATH or
    # %LOCALAPPDATA%, where any program running as the user could plant a file named like Profile Inspector.
    # Packages installs it per machine (winget --scope machine); other scripts use their own folder under Program Files.
    $candidates = @(
        @(Get-ChildItem -Path (Join-Path $env:ProgramFiles 'WinGet\Packages\Orbmu2k.nvidiaProfileInspector_*') -Directory -ErrorAction SilentlyContinue)
        @(Get-Item -LiteralPath (Join-Path ${env:ProgramFiles(x86)} 'Nvidia Profile Inspector') -ErrorAction SilentlyContinue)
    )
    foreach ($dir in $candidates) {
        $hit = Get-ChildItem -LiteralPath $dir.FullName -Recurse -File -Depth 2 -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^(nvidiaProfileInspector|Nvidia Profile Inspector)\.exe$' -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } |
            Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    return $null
}

function Save-NvidiaDrs {
    # The driver keeps every profile setting in its DRS database. A copy taken before the first import is what
    # -Revert puts back, so the import is fully undone. Taken once: later runs must not overwrite the original.
    if ($script:State.NvidiaDrs) { return }
    $backup = Join-Path $StateDir 'nvidia-drs'
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    $files = @(Get-ChildItem -LiteralPath $NvidiaDrsDir -Filter 'nvdrsdb*.bin' -File -ErrorAction SilentlyContinue)
    if ($files.Count -eq 0) { throw "No NVIDIA settings database found in $NvidiaDrsDir. Is the NVIDIA driver installed?" }
    foreach ($f in $files) { Copy-Item -LiteralPath $f.FullName -Destination $backup -Force }
    Set-StateValue -Name 'NvidiaDrs' -Value $true
}

function Import-NvidiaSettings {
    param([Parameter(Mandatory)][string]$Label, [Parameter(Mandatory)][object[]]$Settings)
    if (-not (Test-NvidiaGpu)) { Write-Log "$Label skipped: no NVIDIA GPU."; return }
    $list = ($Settings | ForEach-Object { "$($_.Name) = $($_.Value)" }) -join ', '
    if (Test-DryRun "import into the NVIDIA global profile with Profile Inspector ($Label): $list") { return }
    $npi = Find-ProfileInspector
    if (-not $npi) { throw 'NVIDIA Profile Inspector not found in an administrator-only folder. Keep the Packages option on, or install it with: winget install Orbmu2k.nvidiaProfileInspector --scope machine' }
    Save-NvidiaDrs
    $rows = foreach ($s in $Settings) {
        "      <ProfileSetting>`r`n        <SettingNameInfo>$($s.Name)</SettingNameInfo>`r`n        <SettingID>$($s.Id)</SettingID>`r`n        <SettingValue>$($s.Value)</SettingValue>`r`n        <ValueType>Dword</ValueType>`r`n      </ProfileSetting>"
    }
    $nip = "<?xml version=`"1.0`" encoding=`"utf-16`"?>`r`n<ArrayOfProfile>`r`n  <Profile>`r`n    <ProfileName>Base Profile</ProfileName>`r`n    <Executables />`r`n    <Settings>`r`n" + ($rows -join "`r`n") + "`r`n    </Settings>`r`n  </Profile>`r`n</ArrayOfProfile>"
    $file = Join-Path $StateDir ("nvidia-$Label.nip" -replace '\s', '-')
    Set-Content -LiteralPath $file -Value $nip -Encoding Unicode
    Get-ChildItem -LiteralPath $NvidiaDrsDir -File -ErrorAction SilentlyContinue | Unblock-File -ErrorAction SilentlyContinue
    $proc = Start-Process -FilePath $npi -ArgumentList '-silentImport', '-mergeImport', '-silent', "`"$file`"" -Wait -PassThru
    if ($proc.ExitCode -ne 0) { throw "Profile Inspector returned exit code $($proc.ExitCode) importing $Label." }
    Write-Log "NVIDIA global profile updated ($Label): $list. Takes effect for games started from now on." 'OK'
}

function Restore-NvidiaDrs {
    # Fixed backup path, never one read from the state file.
    $backup = Join-Path $StateDir 'nvidia-drs'
    $files = @(Get-ChildItem -LiteralPath $backup -Filter 'nvdrsdb*.bin' -File -ErrorAction SilentlyContinue)
    if ($files.Count -eq 0) { Write-Log "No NVIDIA settings backup in $backup, nothing to restore." 'WARN'; return }
    # The display container holds the database open; stop it while the files are put back.
    $svc = Get-Service -Name NVDisplay.ContainerLocalSystem -ErrorAction SilentlyContinue
    if ($svc -and $svc.Status -eq 'Running') { [void](Stop-ServiceBounded -Name $svc.Name) }
    try { foreach ($f in $files) { Copy-Item -LiteralPath $f.FullName -Destination $NvidiaDrsDir -Force } }
    finally { if ($svc) { Start-Service -Name $svc.Name -ErrorAction SilentlyContinue } }
    Write-Log 'NVIDIA settings database restored from before the run. Restart Windows so every app sees it.' 'OK'
}

function Install-NvidiaDriver {
    if (-not (Test-NvidiaGpu)) { Write-Log 'No NVIDIA GPU detected, skipping the driver install.' 'WARN'; return }
    $installer = Get-NvidiaInstallerPath
    if (Test-DryRun "extract and install the NVIDIA driver ($(if ($installer) { $installer } else { 'the downloaded package' }))") { return }

    $sig = Get-AuthenticodeSignature -FilePath $installer
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'NVIDIA Corporation') {
        throw 'The installer is not validly signed by NVIDIA Corporation. Refusing to run it.'
    }
    $sevenZip = Join-Path $env:ProgramFiles '7-Zip\7z.exe'
    if (-not (Test-Path -LiteralPath $sevenZip)) { throw '7-Zip is required to unpack the driver. Keep the Packages option on, or install 7-Zip first.' }

    # Same component selection as upstream: display driver, installer core and setup files.
    $files = @('Display.Driver', 'NVI2', 'EULA.txt', 'ListDevices.txt', 'setup.cfg', 'setup.exe')
    if ($NvidiaApp) {
        $num = $null
        try { $num = [version](($NvidiaVersion -replace 'hf', '')) } catch { }
        $files += $(if ($num -and $num -lt [version]'566.36') { 'GFExperience' } else { 'NvApp' })
    }
    if ($NvidiaHdAudio) { $files += 'HDAudio' }

    $work = Join-Path $StateDir ('nvidia-' + [guid]::NewGuid().ToString('N'))
    try {
        Write-Log "Extracting: $($files -join ', ')"
        & $sevenZip x $installer "-o$work" -y @files | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "7-Zip failed with exit code $LASTEXITCODE" }
        $setup = Join-Path $work 'setup.exe'
        if (-not (Test-Path -LiteralPath $setup)) { throw 'setup.exe not found in the extracted package.' }
        $setupArgs = @('-s', '-noreboot', '-noeula', '-nofinish')
        if (-not $NvidiaNoClean) { $setupArgs += '-clean' }
        $proc = Start-Process -FilePath $setup -ArgumentList $setupArgs -WorkingDirectory $work -Wait -PassThru
        if (@(0, 1, 1641, 3010) -contains $proc.ExitCode) { Write-Log "NVIDIA driver installed (exit code $($proc.ExitCode)). Restart before gaming." 'OK' }
        else { throw "NVIDIA setup returned exit code $($proc.ExitCode)" }
    }
    finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }

    if ($Opt['NvidiaTelemetryStrip']) { Remove-NvidiaTelemetry }
    if (-not $NvidiaInstaller) { Remove-Item -LiteralPath (Split-Path -Parent $installer) -Recurse -Force -ErrorAction SilentlyContinue }
}
#endregion

#region Services and scheduled tasks ------------------------------------------------------
function Set-ServiceStart {
    param([Parameter(Mandatory)][string]$Name, [ValidateSet('Disabled', 'Manual')][string]$Mode = 'Disabled')
    $reg = "HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\$Name"
    $probe = Open-RegKey -Full $reg
    if (-not $probe) { Write-Log "Service not present: $Name"; return }
    $probe.Close()
    if ($Ctx.Reapply -and (Get-ServiceStartNow $Name) -eq $(if ($Mode -eq 'Disabled') { 4 } else { 3 })) { return }
    Set-RegValue -Path $reg -Name 'Start' -Value $(if ($Mode -eq 'Disabled') { 4 } else { 3 }) -Type DWord
    if ($Mode -eq 'Disabled' -and -not $Ctx.DryRun) {
        foreach ($svc in @(Get-Service -Name $Name, "${Name}_*" -ErrorAction SilentlyContinue)) {
            # Disabled is what counts; a service that will not stop now stays stopped after the next restart.
            if (-not (Stop-ServiceBounded -Name $svc.Name)) { Write-Log "Service $($svc.Name) is disabled but did not stop within 30 s. It stops at the next restart." }
        }
    }
}

$ServicesRoot = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services'

function Remove-ServiceKey {
    # -ServiceMode Delete: the service is gone after the next restart. Its key, and the keys of its per user copies
    # (Name_xxxxx), are exported first by Remove-RegKey, so -Revert brings them back (also after a restart).
    param([Parameter(Mandatory)][string]$Name)
    $root = Open-RegKey -Full $ServicesRoot
    if (-not $root) { return }
    try { $keys = @($root.GetSubKeyNames() | Where-Object { $_ -ieq $Name -or $_ -like "${Name}_*" }) } finally { $root.Close() }
    if (@($keys | Where-Object { $_ -ieq $Name }).Count -eq 0) { Write-Log "Service not present: $Name"; return }
    if (-not $Ctx.DryRun) {
        foreach ($svc in @(Get-Service -Name $Name, "${Name}_*" -ErrorAction SilentlyContinue)) {
            if (-not (Stop-ServiceBounded -Name $svc.Name)) { Write-Log "Service $($svc.Name) did not stop within 30 s; it is gone after the next restart anyway." }
        }
    }
    foreach ($k in $keys) { Remove-RegKey -Path "$ServicesRoot\$k" }
}

function Test-ServiceKeyDeletedByRun {
    # A missing service key counts as done only when this script deleted it (it holds the export).
    param([string]$Name)
    $path = "$ServicesRoot\$Name"
    return @($script:State.KeyBackups | Where-Object { $_.Path -ieq $path }).Count -gt 0
}

function Set-VendorServices {
    $present = 0
    foreach ($pair in @(@($VendorServicesDisable, 'Disabled'), @($VendorServicesManual, 'Manual'))) {
        foreach ($name in $pair[0]) {
            if (-not (Get-Service -Name $name -ErrorAction SilentlyContinue)) { continue }
            $present++
            Set-ServiceStart -Name $name -Mode $pair[1]
        }
    }
    if ($present -eq 0) { Write-Log 'Vendor services: none of the Lenovo and Intel services this option handles is installed.' }
}

function Disable-ServiceGroups {
    foreach ($g in $ServiceGroups.Keys) {
        if (-not $Opt[$g]) { Write-Log "Services kept (option $g is off): $($ServiceGroups[$g] -join ', ')" }
    }
    if ($ServiceMode -eq 'Delete') { Write-Log 'Service mode Delete: the services below are deleted (their keys are exported first) and are gone after the next restart. A Windows update may register one again.' 'WARN' }
    $done = @()
    foreach ($g in $ServiceGroups.Keys) {
        if (-not $Opt[$g]) { continue }
        $Ctx.JournalOption = $g
        foreach ($name in $ServiceGroups[$g]) {
            if ($done -contains $name) { continue }
            if ($ServiceMode -eq 'Delete') { Remove-ServiceKey -Name $name } else { Set-ServiceStart -Name $name -Mode Disabled }
            $done += $name
        }
    }
}

function Get-TaskRecord {
    param([string]$Path, [string]$Name)
    return @($script:State.Tasks | Where-Object { $_.Path -eq $Path -and $_.Name -eq $Name }) | Select-Object -First 1
}

function Save-TaskState {
    # Returns what it did: 'new', 'upgraded' (a Disabled record became Deleted) or 'kept'. The first record keeps the
    # original WasEnabled; a task disabled by one run and deleted by a later one must still be restorable from XML.
    # -Also: journal events to write in the same flushed write (the change line that announces the delete), so each
    # task costs one forced disk write before it changes, not two.
    param($Task, [string]$Action, [string]$XmlFile = $null, [object[]]$Also = @())
    $e = Get-TaskRecord -Path $Task.TaskPath -Name $Task.TaskName
    $mode = 'kept'
    if (-not $e) { $mode = 'new' }
    elseif ($Action -eq 'Deleted' -and $e.Action -eq 'Disabled') { $mode = 'upgraded' }
    if ($mode -eq 'kept') { Add-JournalEvents $Also; return 'kept' }
    $wasEnabled = ($Task.State -ne 'Disabled')
    if ($e) { $wasEnabled = [bool]$e.WasEnabled }
    $record = [pscustomobject]@{ Path = $Task.TaskPath; Name = $Task.TaskName; Action = $Action; WasEnabled = $wasEnabled; XmlFile = $XmlFile }
    Add-JournalEvents (@([ordered]@{ Op = 'Task'; Mode = $mode; Record = $record }) + @($Also))
    return $mode
}

function Undo-TaskRecord {
    # A delete that failed must not leave a record claiming the task was removed.
    param($Task, [string]$Outcome)
    if ($Outcome -notin 'new', 'upgraded') { return }
    Add-JournalEvents @([ordered]@{ Op = 'TaskUndo'; Path = $Task.TaskPath; Name = $Task.TaskName; Outcome = $Outcome })
}

function New-TaskChange {
    # The journal line announcing one task change. Before is what a rollback of the step registers or enables again:
    # the task as it is right now, from the export that holds it.
    param($Task, [string]$Action, [string]$XmlFile = $null)
    $before = [pscustomobject]@{ Path = $Task.TaskPath; Name = $Task.TaskName; Action = $Action; WasEnabled = ($Task.State -ne 'Disabled'); XmlFile = $XmlFile }
    return [ordered]@{ Op = 'Change'; Kind = 'Task'; Target = "$($Task.TaskPath)$($Task.TaskName)"; Before = $before; After = $Action }
}

function Disable-TaskRecorded {
    param($Task)
    $full = "$($Task.TaskPath)$($Task.TaskName)"
    if ($Task.State -eq 'Disabled') { return }
    if (Test-DryRun "disable task $full") { return }
    [void](Save-TaskState -Task $Task -Action 'Disabled')
    $change = New-TaskChange -Task $Task -Action 'Disabled'
    Add-JournalEvents @($change)
    try { Disable-ScheduledTask -InputObject $Task -ErrorAction Stop | Out-Null }
    catch {
        # Through cmd.exe: schtasks reports failure on stderr, which stops the step under 'Stop' in PowerShell 5.1.
        $null = & cmd.exe /d /c "schtasks.exe /Change /TN `"$full`" /Disable >nul 2>&1"
        if ($LASTEXITCODE -ne 0) {
            # Tasks that belong to SYSTEM, such as the Update Orchestrator tasks UsoSvc registers again, need SYSTEM.
            [void](Invoke-AsTI -PsCommand "Disable-ScheduledTask -TaskPath $(ConvertTo-PsLiteral $Task.TaskPath) -TaskName $(ConvertTo-PsLiteral $Task.TaskName) | Out-Null")
        }
    }
    $now = Get-ScheduledTask -TaskPath $Task.TaskPath -TaskName $Task.TaskName -ErrorAction SilentlyContinue
    if ($now -and $now.State -ne 'Disabled') {
        Write-Log "Could not disable task $full, not even as TrustedInstaller." 'WARN'
        Add-JournalEvents @(New-ChangeResult -Change $change -Result 'MISMATCH' -Now ([string]$now.State))
    }
    else { Add-JournalEvents @(New-ChangeResult -Change $change -Result 'OK' -Now 'Disabled') }
}

function Disable-TelemetryTasks {
    foreach ($t in $TelemetryTasks) {
        $task = Get-ScheduledTask -TaskPath $t.Path -TaskName $t.Name -ErrorAction SilentlyContinue
        if ($task) { Disable-TaskRecorded -Task $task }
    }
}

# Per task work goes to Task Scheduler directly through its COM interface (Schedule.Service), the one its own console
# uses. The ScheduledTasks cmdlets go through WMI instead: in the VM run of 13 Nov 2026 WMI Provider Host took most of
# the CPU and deleting or restoring a task took 2 seconds or more each. The full task list is still read once with
# Get-ScheduledTask, and protected tasks still go through TrustedInstaller with the cmdlets.
function Get-TaskIndex {
    # Every task, by full path (case-insensitive), from one query. Checking 220 tasks one Get-ScheduledTask at a time
    # took 8 minutes in the revert check of the VM run of 13 Nov 2026.
    $index = @{}
    foreach ($x in @(Get-ScheduledTask -ErrorAction SilentlyContinue)) { $index["$($x.TaskPath)$($x.TaskName)"] = $x }
    return $index
}

function Get-TaskSchedulerService {
    # Get-Variable, not $script:..., which strict mode refuses to read before the first assignment.
    if (-not (Get-Variable -Name TaskSchedulerService -Scope Script -ValueOnly -ErrorAction SilentlyContinue)) {
        $service = New-Object -ComObject Schedule.Service
        $service.Connect()
        $script:TaskSchedulerService = $service
    }
    return $script:TaskSchedulerService
}

function Get-TaskFolderDirect {
    # $Path is a task path as the cmdlets give it ('\Microsoft\Windows\Defrag\'). -Create makes missing folders.
    param([Parameter(Mandatory)][string]$Path, [switch]$Create)
    $service = Get-TaskSchedulerService
    $folder = $service.GetFolder('\')
    foreach ($part in @($Path.Trim('\') -split '\\' | Where-Object { $_ })) {
        $next = $null
        try { $next = $folder.GetFolder($part) } catch { if (-not $Create) { throw } }
        if (-not $next) { $next = $folder.CreateFolder($part) }
        $folder = $next
    }
    return $folder
}

function Export-TaskXmlDirect {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Name)
    return [string](Get-TaskFolderDirect -Path $Path).GetTask($Name).Xml
}

function Remove-TaskDirect {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Name)
    (Get-TaskFolderDirect -Path $Path).DeleteTask($Name, 0)
}

function Register-TaskXmlDirect {
    # Registers the exported XML as it is: the account and logon type come from the XML's own principal, as with
    # Register-ScheduledTask -Xml. 6 = create or update.
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Xml)
    $definition = (Get-TaskSchedulerService).NewTask(0)
    $definition.XmlText = $Xml
    [void](Get-TaskFolderDirect -Path $Path -Create).RegisterTaskDefinition($Name, $definition, 6, $null, $null, $definition.Principal.LogonType)
}

function Get-TaskMissingAccount {
    # The accounts a task's XML names (principal, logon trigger, group) that no longer exist. Such a task cannot run,
    # and Task Scheduler refuses to register it again from its export ("No mapping between account names and security
    # IDs"), so deleting it could never be undone. Seen on the Windows 11 ARM runner: a Visual Studio per user task
    # whose logon trigger names the account that built the image.
    param([AllowEmptyString()][string]$Xml)
    $missing = @()
    foreach ($m in [regex]::Matches($Xml, '<(UserId|GroupId)>([^<]+)</\1>')) {
        $id = $m.Groups[2].Value.Trim()
        try {
            if ($id -match '^S-\d-') { [void]([Security.Principal.SecurityIdentifier]::new($id)).Translate([Security.Principal.NTAccount]) }
            else { [void]([Security.Principal.NTAccount]::new($id)).Translate([Security.Principal.SecurityIdentifier]) }
        }
        catch { $missing += $id }
    }
    return @($missing | Select-Object -Unique)
}

function Remove-AllScheduledTasks {
    # Upstream behaviour: unregister every task except three. Each task is exported first so -Revert can restore it.
    # The built-in keep list survives on top: deleting those gains no speed but stops time sync, TPM upkeep,
    # BitLocker and SSD retrim.
    $dir = Join-Path $StateDir 'tasks'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $tasks = @(Get-ScheduledTask | Where-Object {
            $_.TaskName -notin @('SvcRestartTask', 'MsCtfMonitor') -and "$($_.TaskPath)$($_.TaskName)" -ne '\Microsoft\Windows\Shell\CreateObjectTask'
        })
    $deleted = 0; $failed = 0; $seen = 0
    foreach ($t in $tasks) {
        $full = "$($t.TaskPath)$($t.TaskName)"
        if (Test-NameMatch $full $TaskKeepBuiltIn) { continue }
        if (Test-NameMatch $full $TaskKeep) { continue }
        # -Reapply deletes only tasks the earlier run deleted and Windows registered again, never ones added since.
        if ($Ctx.Reapply -and -not (Get-TaskRecord -Path $t.TaskPath -Name $t.TaskName)) { continue }
        if ($Ctx.Reapply -and (Test-NameMatch $full $WindowsManagedTasks)) { continue }
        # Exported here (reading only) to see which accounts it names; the same export becomes the backup below.
        $xml = ''
        try { $xml = Export-TaskXmlDirect -Path $t.TaskPath -Name $t.TaskName } catch { }
        $gone = @(Get-TaskMissingAccount -Xml $xml)
        if ($gone.Count -gt 0) { Write-Log "Task $full kept: its account ($($gone -join ', ')) no longer exists, so it cannot run and could not be restored."; continue }
        if (Test-DryRun "delete task $full (exported first)") { continue }
        # Each task takes a moment (export, journal, delete), so say that the step is still working.
        $seen++
        if ($seen % 40 -eq 0) { Write-Log "Scheduled tasks: $seen of $($tasks.Count) processed, still working." }
        $file = Join-Path $dir (($full -replace '[\\/:*?"<>| ]', '_') + '.xml')
        $outcome = $null
        $change = $null
        try {
            # The first export is the original. A later run may meet a copy that Windows registered again (UsoSvc
            # after the cache cleanup) and the script then disabled; exporting that would overwrite the original.
            $prior = Get-TaskRecord -Path $t.TaskPath -Name $t.TaskName
            $haveOriginal = $prior -and $prior.Action -eq 'Deleted' -and $prior.XmlFile -and (Test-Path -LiteralPath $prior.XmlFile)
            if (-not $haveOriginal) {
                if (-not $xml) { throw 'the task could not be exported, so it is not deleted' }
                $xml | Set-Content -LiteralPath $file -Encoding Unicode
                # The task record and the line announcing the delete go to disk in one write.
                $pending = New-TaskChange -Task $t -Action 'Deleted' -XmlFile $file
                $outcome = Save-TaskState -Task $t -Action 'Deleted' -XmlFile $file -Also @($pending)
                $change = $pending
            }
            else {
                $file = [string]$prior.XmlFile
                $change = New-TaskChange -Task $t -Action 'Deleted' -XmlFile $file
                Add-JournalEvents @($change)
            }
            Remove-TaskDirect -Path $t.TaskPath -Name $t.TaskName
            Add-JournalEvents @(New-ChangeResult -Change $change -Result 'OK' -Now 'Deleted')
            $deleted++
        }
        catch {
            $failed++
            if ($outcome) { Undo-TaskRecord -Task $t -Outcome $outcome }
            if ($change) { Add-JournalEvents @(New-ChangeResult -Change $change -Result 'FAILED' -Now $_.Exception.Message) }
            Write-Log "Task $full not deleted: $($_.Exception.Message)"
        }
    }
    if (-not $Ctx.DryRun) {
        $level = 'OK'; if ($failed -gt 0) { $level = 'WARN' }
        Write-Log "Scheduled tasks deleted: $deleted (backups in $dir). $failed could not be removed (protected by the system, listed above)." $level
    }
}

function Invoke-TaskMode {
    switch ($TaskMode) {
        'Delete' { Remove-AllScheduledTasks }
        'Disable' { Disable-TelemetryTasks }
        'None' { Write-Log 'Scheduled tasks left untouched (-TaskMode None).' }
    }
}

function Set-TaskEnabledState {
    # Brings a task back to enabled or disabled as it was before the run.
    param([string]$Path, [string]$Name, [bool]$Enabled)
    $task = (Get-TaskFolderDirect -Path $Path).GetTask($Name)
    if ([bool]$task.Enabled -ne $Enabled) { $task.Enabled = $Enabled }
}

function Restore-Tasks {
    param([object[]]$Tasks = @($script:State.Tasks))
    $denied = [System.Collections.Generic.List[object]]::new()
    $problems = 0
    foreach ($t in $Tasks) {
        try {
            if ($t.Action -eq 'Deleted') {
                if (-not $t.XmlFile -or -not (Test-Path -LiteralPath $t.XmlFile)) {
                    Write-Log "Could not restore task $($t.Path)$($t.Name): its backup file is missing ($($t.XmlFile))." 'WARN'
                    $problems++
                    continue
                }
                $xmlText = [IO.File]::ReadAllText($t.XmlFile)
                try { Register-TaskXmlDirect -Path $t.Path -Name $t.Name -Xml $xmlText }
                catch {
                    # Task Scheduler's own interface refuses a few exports that the cmdlet still registers, such as
                    # \Microsoft\Windows\Server Manager\CleanupOldPerfLogs on Windows Server ("invalid owner",
                    # 0xD000005A, CI from 13 Nov 2026). Those take the slower cmdlet; access denied goes on to
                    # TrustedInstaller below.
                    if (Test-AccessDenied $_) { throw }
                    Register-ScheduledTask -Xml $xmlText -TaskName $t.Name -TaskPath $t.Path -Force -ErrorAction Stop | Out-Null
                }
            }
            # The export may hold a disabled copy (a task disabled by one run, deleted by a later one).
            Set-TaskEnabledState -Path $t.Path -Name $t.Name -Enabled ([bool]$t.WasEnabled)
        }
        catch {
            # Tasks whose principal is SYSTEM or a service (BitLocker, DeviceDirectoryClient, the Update Orchestrator
            # and more) can be deleted or disabled by an administrator but only registered or enabled again by
            # SYSTEM. Retry those as TrustedInstaller.
            if (Test-AccessDenied $_) { $denied.Add($t) }
            else { Write-Log "Could not restore task $($t.Path)$($t.Name). $($_.Exception.Message)" 'WARN'; $problems++ }
        }
    }
    if ($denied.Count -gt 0) { $problems += Restore-ProtectedTasks -Tasks $denied }
    if ($problems -eq 0) { Write-Log "Scheduled tasks restored: $(@($Tasks).Count)." 'OK' }
    else { Write-Log "Scheduled tasks restored with $problems problem(s), listed above." 'WARN' }
}

function Restore-SelectedTasks {
    # -RestoreTask: bring back only the deleted or disabled tasks whose full path matches, leaving the rest of the run
    # in place. Entries stay in the state file, so a later full -Revert still covers them (registering again is harmless).
    $picked = @($script:State.Tasks | Where-Object { Test-NameMatch "$($_.Path)$($_.Name)" $RestoreTask })
    if ($picked.Count -eq 0) { Write-Log "No recorded task matches $($RestoreTask -join ', '). The task backups are in $(Join-Path $StateDir 'tasks')." 'WARN'; return }
    foreach ($t in $picked) { Write-Log "Restoring task $($t.Path)$($t.Name) ($($t.Action.ToLowerInvariant()) by the run)." }
    Restore-Tasks -Tasks $picked
}

function Restore-ProtectedTasks {
    param([object[]]$Tasks)
    # One TrustedInstaller call for all of them (each call stops and restarts the service). The commands go into a
    # file in the state folder, because the service command line goes through cmd.exe and its 8191 character limit.
    # Each line registers the task again (Deleted) and sets it enabled or disabled as it was; the result is checked
    # below, so a failure inside the batch still shows up as a warning.
    $calls = foreach ($t in $Tasks) {
        $register = ''
        if ($t.Action -eq 'Deleted') {
            $register = 'Register-ScheduledTask -Xml (Get-Content -LiteralPath {0} -Raw) -TaskName {1} -TaskPath {2} -Force -ErrorAction Stop | Out-Null; ' -f
                (ConvertTo-PsLiteral $t.XmlFile), (ConvertTo-PsLiteral $t.Name), (ConvertTo-PsLiteral $t.Path)
        }
        $state = 'Disable-ScheduledTask'; if ($t.WasEnabled) { $state = 'Enable-ScheduledTask' }
        'try {{ {0}{1} -TaskPath {2} -TaskName {3} -ErrorAction Stop | Out-Null }} catch {{ }}' -f $register, $state, (ConvertTo-PsLiteral $t.Path), (ConvertTo-PsLiteral $t.Name)
    }
    $file = Join-Path $StateDir 'restore-protected-tasks.ps1'
    Set-Content -LiteralPath $file -Value $calls -Encoding UTF8
    # Read and run as a script block, not as a .ps1 file, so the execution policy does not block it.
    try { [void](Invoke-AsTI -PsCommand ". ([scriptblock]::Create((Get-Content -LiteralPath $(ConvertTo-PsLiteral $file) -Raw)))") }
    finally { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
    $restored = 0
    $index = Get-TaskIndex
    foreach ($t in $Tasks) {
        $now = $index["$($t.Path)$($t.Name)"]
        if ($now -and (($now.State -ne 'Disabled') -eq [bool]$t.WasEnabled)) { $restored++ }
        elseif ($now) { Write-Log "Task $($t.Path)$($t.Name) is back but still $($now.State), not even TrustedInstaller could change it." 'WARN' }
        else { Write-Log "Could not restore task $($t.Path)$($t.Name), not even as TrustedInstaller." 'WARN' }
    }
    $level = 'OK'; if ($restored -lt @($Tasks).Count) { $level = 'WARN' }
    Write-Log "Protected tasks restored as TrustedInstaller: $restored of $(@($Tasks).Count)." $level
    return @($Tasks).Count - $restored
}
#endregion

#region Telemetry, updates, vendor blocks -------------------------------------------------
function Invoke-TelemetryTweaks {
    if ($Opt['TelemetryPolicy']) {
        $Ctx.JournalOption = 'TelemetryPolicy'
        Set-TweakList $TelemetryRegs
        foreach ($s in $TelemetryServices) { Set-ServiceStart -Name $s -Mode Disabled }
        # Stop every logger under the DiagTrack autologger.
        $logger = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\WMI\Autologger\Diagtrack-Listener'
        $k = Open-RegKey -Full $logger
        if ($k) {
            try { foreach ($sub in $k.GetSubKeyNames()) { Set-RegValue -Path "$logger\$sub" -Name 'Enabled' -Value 0 } }
            finally { $k.Close() }
        }
    }
    if ($Opt['BiometricsPolicy']) { $Ctx.JournalOption = 'BiometricsPolicy'; Set-TweakList $BiometricsRegs }
    if ($Opt['Cdp']) {
        $Ctx.JournalOption = 'Cdp'
        foreach ($s in $CdpServices) { Set-ServiceStart -Name $s -Mode Disabled }
        $cdpCache = Join-Path $env:LOCALAPPDATA 'ConnectedDevicesPlatform'
        if (-not $Ctx.Reapply -and (Test-Path -LiteralPath $cdpCache) -and -not (Test-DryRun "delete the Connected Devices Platform cache $cdpCache (not reversible, Windows rebuilds it)")) {
            Remove-Item -LiteralPath $cdpCache -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    if ($Opt['TelemetryHosts']) { $Ctx.JournalOption = 'TelemetryHosts'; Set-HostsBlock -Name 'telemetry' -Domains $TelemetryDomains }
}

function Set-UpdatePolicies {
    $classifications = @($UpdateClassifications)
    if ($Opt['KeepDefinitionUpdates']) { $classifications = @($classifications | Where-Object { $_ -notlike '*e0789628-ce08-4437-be74-2495b842f43b*' }) }
    $classString = $classifications -join ';'
    $wu = 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    $ux = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'

    if ($Opt['DriverExclusion']) { $Ctx.JournalOption = 'DriverExclusion'; Set-TweakList $DriverExclusionRegs }
    if ($Opt['SecurityUpdatesOnly']) {
        $Ctx.JournalOption = 'SecurityUpdatesOnly'
        Set-TweakList $SecurityUpdatesRegs
        Set-RegValue -Path $wu -Name 'ExcludeUpdateClassifications' -Value $classString -Type String
        Write-Log 'Update policy: long deferrals set and update classifications excluded (upstream behaviour).' 'WARN'
    }
    if ($Opt['PauseUpdates']) {
        $Ctx.JournalOption = 'PauseUpdates'
        $fmt = 'yyyy-MM-ddTHH:mm:ssZ'
        $inv = [System.Globalization.CultureInfo]::InvariantCulture
        $now = [DateTime]::UtcNow
        $start = $now.ToString($fmt, $inv)
        $end = $now.AddDays($PauseDays).ToString($fmt, $inv)
        # -Reapply keeps the pause dates of the run: writing them again would extend the pause every time.
        if (-not $Ctx.Reapply) {
            foreach ($n in 'PauseUpdatesStartTime', 'PauseFeatureUpdatesStartTime', 'PauseQualityUpdatesStartTime') { Set-RegValue -Path $ux -Name $n -Value $start -Type String }
            foreach ($n in 'PauseUpdatesExpiryTime', 'PauseFeatureUpdatesEndTime', 'PauseQualityUpdatesEndTime') { Set-RegValue -Path $ux -Name $n -Value $end -Type String }
        }
        foreach ($s in 'wuauserv', 'UsoSvc', 'WaaSMedicSvc') { Set-ServiceStart -Name $s -Mode Manual }
        $deferDays = [Math]::Min($PauseDays, 365)
        foreach ($t in $PauseRegs) {
            $v = $t.Value
            if ($t.Name -in 'DeferFeatureUpdatesPeriodInDays', 'DeferQualityUpdatesPeriodInDays') { $v = $deferDays }
            Set-RegValue -Path $t.Path -Name $t.Name -Value $v -Type $t.Type
        }
        if ($Ctx.Reapply) {
            # -Reapply keeps the pause of the run: after it ended, updates stay on; before, the policy and its end come back.
            $expiry = Get-PauseExpiry
            if ($expiry -and $expiry -gt [DateTime]::UtcNow) {
                Set-TweakList $NoAutoUpdateRegs
                if (-not (Get-ScheduledTask -TaskPath $PauseEndTaskPath -TaskName $PauseEndTaskName -ErrorAction SilentlyContinue)) { Register-PauseEndTask -EndUtc $expiry }
            }
        }
        else {
            Set-TweakList $NoAutoUpdateRegs
            Register-PauseEndTask -EndUtc $now.AddDays($PauseDays)
        }
        # ExcludeUpdateClassifications belongs to SecurityUpdatesOnly only: it never expires, unlike the pause.
        if ($Opt['PauseStopsUpdateTasks']) { $Ctx.JournalOption = 'PauseStopsUpdateTasks'; Disable-UpdateTasks }
        if (-not $Ctx.DryRun -and -not $Ctx.Reapply) { Write-Log "Updates paused until $end (-PauseDays $PauseDays), with automatic update checks off for the same time (NoAutoUpdate). Security patches are delayed; Settings, Check for updates still works." 'WARN' }
    }
}

function Get-PauseExpiry {
    # The end of the update pause the run wrote, in UTC, or $null.
    param([string]$Text = [string](Get-RegSnapshot -Full 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -Name 'PauseUpdatesExpiryTime').Value)
    if (-not $Text) { return $null }
    $styles = [Globalization.DateTimeStyles]::AssumeUniversal -bor [Globalization.DateTimeStyles]::AdjustToUniversal
    $when = [DateTime]::MinValue
    if ([DateTime]::TryParse($Text, [Globalization.CultureInfo]::InvariantCulture, $styles, [ref]$when)) { return $when }
    return $null
}

function Register-PauseEndTask {
    # NoAutoUpdate has no end date of its own. This one-off task removes it as SYSTEM when the pause ends, also when the
    # PC was off at that moment. Its only action is reg.exe deleting that one value: no script or user file runs.
    param([Parameter(Mandatory)][DateTime]$EndUtc)
    if (Test-DryRun "schedule $PauseEndTaskPath$PauseEndTaskName for $($EndUtc.ToLocalTime().ToString('yyyy-MM-dd HH:mm')) to turn automatic update checks back on") { return }
    $action = New-ScheduledTaskAction -Execute (Join-Path $env:SystemRoot 'System32\reg.exe') -Argument 'delete "HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU" /v NoAutoUpdate /f'
    $trigger = New-ScheduledTaskTrigger -Once -At $EndUtc.ToLocalTime()
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    $principal = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
    Set-StateValue -Name 'PauseEndTask' -Value $true   # recorded first, so -Revert removes the task even after a crash here
    Register-ScheduledTask -TaskPath $PauseEndTaskPath -TaskName $PauseEndTaskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null
    Write-Log "Automatic update checks come back on $($EndUtc.ToLocalTime().ToString('yyyy-MM-dd')), when the pause ends." 'OK'
}

function Remove-PauseEndTask {
    if (Get-ScheduledTask -TaskPath $PauseEndTaskPath -TaskName $PauseEndTaskName -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskPath $PauseEndTaskPath -TaskName $PauseEndTaskName -Confirm:$false
        Write-Log 'The task that ends the update pause is removed.' 'OK'
    }
}

function Register-ReapplyTask {
    param([string]$Source = $PSCommandPath)
    # Runs -Reapply ten minutes after every sign in, as the account that ran this script (per user settings need it),
    # elevated. It runs a copy of this script in the state folder, which only administrators can write, so nothing a
    # normal user can change runs with elevated rights.
    $target = Join-Path $StateDir 'FocusedTweaks.ps1'
    if (Test-DryRun "copy this script to $target and schedule $ReapplyTaskPath$ReapplyTaskName at sign in to run -Reapply") { return }
    if (-not $Source) { throw 'The path of this script is unknown, so the reapply task cannot be set up.' }
    $user = '{0}\{1}' -f $env:USERDOMAIN, $env:USERNAME
    Set-StateValue -Name 'ReapplyTask' -Value $true   # recorded first, so -Revert removes the task even after a crash here
    if ((Resolve-Path -LiteralPath $Source).ProviderPath -ine $target) { Copy-Item -LiteralPath $Source -Destination $target -Force }
    $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arguments = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" -Reapply -Force -StateDir "{1}"' -f $target, $StateDir
    $action = New-ScheduledTaskAction -Execute $exe -Argument $arguments
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $trigger.Delay = 'PT10M'
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 1)
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
    Register-ScheduledTask -TaskPath $ReapplyTaskPath -TaskName $ReapplyTaskName -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Force | Out-Null
    Write-Log "$ReapplyTaskPath$ReapplyTaskName runs -Reapply ten minutes after you sign in as $user." 'OK'
}

function Remove-ReapplyTask {
    if (Get-ScheduledTask -TaskPath $ReapplyTaskPath -TaskName $ReapplyTaskName -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskPath $ReapplyTaskPath -TaskName $ReapplyTaskName -Confirm:$false
        Write-Log 'The reapply task is removed.' 'OK'
    }
    $copy = Join-Path $StateDir 'FocusedTweaks.ps1'
    if (Test-Path -LiteralPath $copy) { Remove-Item -LiteralPath $copy -Force }
}

function Disable-UpdateTasks {
    foreach ($pattern in $UpdateTaskPaths) {
        foreach ($task in @(Get-ScheduledTask -TaskPath $pattern -ErrorAction SilentlyContinue)) {
            if ($task.State -ne 'Disabled') { Disable-TaskRecorded -Task $task }
        }
    }
}

function Set-RazerAsusBlock {
    Set-HostsBlock -Name 'razer-asus' -Domains ($RazerDomains + $AsusDomains)
}
#endregion

#region Power -----------------------------------------------------------------------------
function Get-GuidFromText {
    param([string]$Text)
    $m = [regex]::Match($Text, '[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}')
    if ($m.Success) { return $m.Value }
    return $null
}

function Get-TweakedPlanGuids {
    $found = @()
    foreach ($line in @(powercfg /list)) {
        if ($line -match [regex]::Escape($PowerPlanBase)) { $g = Get-GuidFromText $line; if ($g) { $found += $g } }
    }
    return $found
}

function Set-PlanValue {
    param([string]$Guid, [string]$Sub, [string]$Setting, [string]$Value)
    foreach ($mode in '/setacvalueindex', '/setdcvalueindex') {
        powercfg $mode $Guid $Sub $Setting $Value | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Log "powercfg $mode failed for $Setting" 'WARN' }
    }
}

function Set-PerformancePowerPlan {
    if ((Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue) -and -not $ForcePowerPlanOnLaptop) {
        Write-Log 'Battery detected, skipping the custom power plan. Use -ForcePowerPlanOnLaptop to override.' 'WARN'
        return
    }
    $spec = $PowerProfiles[$PowerProfile]
    $planName = '{0} ({1})' -f $PowerPlanBase, $PowerProfile
    if (Test-DryRun "create and activate the power plan '$planName'") { return }
    $active = Get-GuidFromText ((powercfg /getactivescheme) | Out-String)
    $existing = powercfg /list | Select-String -SimpleMatch $planName | Select-Object -First 1
    if ($existing) { $guid = Get-GuidFromText $existing.Line }
    else {
        $guid = $null
        foreach ($base in $spec.Base) {
            $guid = Get-GuidFromText (Invoke-Native powercfg.exe @('/duplicatescheme', $base))
            if ($guid) { break }
        }
        if (-not $guid) {
            Write-Log 'Base scheme unavailable (common on Modern Standby systems), cloning the active scheme instead.' 'WARN'
            $guid = Get-GuidFromText (Invoke-Native powercfg.exe @('/duplicatescheme', $active))
        }
        if (-not $guid) { throw 'Unable to create the custom power plan.' }
        powercfg /changename $guid $planName "Created by FocusedTweaks ($PowerProfile)" | Out-Null
    }
    if (-not $script:State.Power) {
        $previous = if ($active -and $active -ne $guid -and -not (@(Get-TweakedPlanGuids) -contains $active)) { $active } else { $BalancedGuid }
        Set-StateValue -Name 'Power' -Value ([pscustomobject]@{ Previous = $previous; Custom = $guid })
    }
    else { Set-StateValue -Name 'Power' -Value ([pscustomobject]@{ Previous = $script:State.Power.Previous; Custom = $guid }) }
    foreach ($s in $spec.Settings) { Set-PlanValue -Guid $guid -Sub $s[0] -Setting $s[1] -Value $s[2] }
    powercfg /setactive $guid | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'powercfg /setactive failed.' }
    Write-Log "Active power plan set to '$planName' ($guid)." 'OK'
    foreach ($old in @(Get-TweakedPlanGuids)) { if ($old -ne $guid) { powercfg /delete $old | Out-Null } }
}

function Get-PowerSource {
    # 'Ac' or 'Dc' (battery). powercfg /OverlaySetActive changes the overlay of whichever source is active.
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        if ([System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus -eq 'Offline') { return 'Dc' }
    }
    catch { }   # no way to tell: treat as AC, which is also what a desktop is
    return 'Ac'
}

function Set-PowerModeOverlay {
    $overlay = if ($PowerMode -eq 'Best') { 'OVERLAY_SCHEME_MAX' } else { 'OVERLAY_SCHEME_NONE' }
    if (Test-DryRun "set the Windows power mode overlay to $overlay") { return }
    if (-not $script:State.PowerOverlay) {
        # Recorded first so -Revert can put the previous power mode back, for the same power source the change hits.
        # A missing value means Windows' default.
        $source = Get-PowerSource
        $prev = Get-RegSnapshot -Full 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes' -Name "ActiveOverlay$($source)PowerScheme"
        Set-StateValue -Name 'PowerOverlay' -Value $(if ($prev.Existed -and $prev.Value) { [string]$prev.Value } else { '00000000-0000-0000-0000-000000000000' })
        Set-StateValue -Name 'PowerOverlaySource' -Value $source
    }
    powercfg /OverlaySetActive $overlay | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Log 'Power mode overlays are not available on this Windows build.' 'WARN'; return }
    Set-StateValue -Name 'PowerOverlaySet' -Value $overlay   # what the health check compares against
    Write-Log "Power mode set ($PowerMode)." 'OK'
}

function Restore-PowerMode {
    $guid = ([string]$script:State.PowerOverlay).ToLowerInvariant()
    $name = $PowerOverlayNames[$guid]
    if (-not $name) {
        if ($guid -notmatch '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$') { throw "Unexpected saved power mode '$guid', not restoring it." }
        $name = $guid
    }
    # The overlay can only be set for the active power source. State from older runs has no source: AC.
    $source = 'Ac'
    if ($script:State.PowerOverlaySource -eq 'Dc') { $source = 'Dc' }
    if ((Get-PowerSource) -ne $source) {
        # powercfg only reaches the active source, so write the other source's stored overlay directly; Windows
        # uses it the next time that source becomes active.
        Write-RegRaw -Full 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes' -Name "ActiveOverlay$($source)PowerScheme" -Value $guid -Kind 'String'
        Write-Log "Power mode for $(if ($source -eq 'Dc') { 'battery' } else { 'AC power' }) restored ($name). It applies when the PC next runs on that power source." 'OK'
        return
    }
    $null = Invoke-Native powercfg.exe @('/OverlaySetActive', $name)
    if ($LASTEXITCODE -ne 0) { throw "powercfg could not set the power mode back to $name." }
    Write-Log "Power mode restored ($name)." 'OK'
}

function Restore-PowerPlan {
    if (-not $script:State.Power) { return }
    $list = (powercfg /list) | Out-String
    $target = $script:State.Power.Previous
    if (-not $target -or $list -notmatch [regex]::Escape($target)) { $target = $BalancedGuid }
    powercfg /setactive $target | Out-Null
    foreach ($g in @(Get-TweakedPlanGuids)) { powercfg /delete $g | Out-Null }
    Write-Log "Power plan restored to $target and tweaked plans deleted." 'OK'
}

function Restore-Hibernation {
    powercfg /hibernate on | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Log "powercfg /hibernate on returned $LASTEXITCODE (this PC may not support hibernation)." 'WARN'; return }
    Write-Log 'Hibernation re-enabled.' 'OK'
}

function Disable-Hibernation {
    if ($Ctx.Reapply) {
        $h = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled -ErrorAction SilentlyContinue
        if ($h -and $h.PSObject.Properties['HibernateEnabled'] -and $h.HibernateEnabled -eq 0) { return }
    }
    if (Test-DryRun 'turn hibernation off (this also removes Fast Startup)') { return }
    if ($null -eq $script:State.Hibernate) {
        $p = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' -Name HibernateEnabled -ErrorAction SilentlyContinue
        Set-StateValue -Name 'Hibernate' -Value ([bool]($p -and $p.PSObject.Properties['HibernateEnabled'] -and $p.HibernateEnabled -eq 1))
    }
    powercfg /hibernate off | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'powercfg /hibernate off failed.' }
    Write-Log 'Hibernation disabled (Fast Startup is unavailable while it is off).' 'OK'
}
#endregion

#region Mouse and registry helper actions -------------------------------------------------
function Sync-MouseSettings {
    if ($Ctx.DryRun) { return }
    if (-not ('Native.User32' -as [type])) {
        Add-Type -Namespace Native -Name User32 -MemberDefinition @'
[DllImport("user32.dll", SetLastError = true)]
public static extern bool SystemParametersInfo(uint uiAction, uint uiParam, int[] pvParam, uint fWinIni);
'@
    }
    $key = 'HKCU:\Control Panel\Mouse'
    $read = {
        param($n, $default)
        $p = Get-ItemProperty -LiteralPath $key -Name $n -ErrorAction SilentlyContinue
        if ($p -and $p.PSObject.Properties[$n]) { [int]$p.$n } else { $default }
    }
    $values = [int[]]@((& $read 'MouseThreshold1' 6), (& $read 'MouseThreshold2' 10), (& $read 'MouseSpeed' 1))
    [void][Native.User32]::SystemParametersInfo(0x0004, 0, $values, 0x03)
}

function Disable-MouseAcceleration {
    # Upstream logic: pick the profile that matches the current display scaling.
    $metrics = Get-ItemProperty -LiteralPath 'HKCU:\Control Panel\Desktop\WindowMetrics' -Name AppliedDPI -ErrorAction SilentlyContinue
    $dpi = if ($metrics -and $metrics.PSObject.Properties['AppliedDPI']) { [int]$metrics.AppliedDPI } else { 96 }
    $scaling = [int]([Math]::Round(($dpi / 96) * 100))
    $mouse = $MouseProfiles[$scaling]
    if (-not $mouse) { Write-Log "Display scaling $scaling% is not supported by the mouse profiles (100, 125, 150, 175, 200, 225). Change it in Display settings, restart and run again." 'WARN'; return }
    Write-Log "Mouse profile for $scaling% display scaling."
    foreach ($path in 'HKEY_CURRENT_USER\Control Panel\Mouse', 'HKEY_USERS\.DEFAULT\Control Panel\Mouse') {
        Set-RegValue -Path $path -Name 'MouseSensitivity' -Value '10' -Type String
        Set-RegValue -Path $path -Name 'MouseSpeed' -Value $mouse.Speed -Type String
        Set-RegValue -Path $path -Name 'MouseThreshold1' -Value $mouse.T1 -Type String
        Set-RegValue -Path $path -Name 'MouseThreshold2' -Value $mouse.T2 -Type String
        if ($mouse.X) {
            Set-RegValue -Path $path -Name 'SmoothMouseXCurve' -Value (ConvertFrom-RegHex $mouse.X) -Type Binary
            Set-RegValue -Path $path -Name 'SmoothMouseYCurve' -Value (ConvertFrom-RegHex $mouse.Y) -Type Binary
        }
        else {
            Remove-RegValue -Path $path -Name 'SmoothMouseXCurve'
            Remove-RegValue -Path $path -Name 'SmoothMouseYCurve'
        }
    }
    Set-RegValue -Path 'HKEY_CURRENT_USER\Control Panel\Desktop' -Name 'Win8DpiScaling' -Value 0
    Set-RegValue -Path 'HKEY_CURRENT_USER\Control Panel\Desktop' -Name 'LogPixels' -Value $mouse.LogPixels
    Set-RegValue -Path 'HKEY_CURRENT_USER\Control Panel\Desktop' -Name 'EnablePerProcessSystemDPI' -Value $mouse.PerProc
    Sync-MouseSettings
}

function Set-MsiMode {
    foreach ($dev in @(Get-PnpDevice -Class Display -ErrorAction SilentlyContinue)) {
        $p = "HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Enum\$($dev.InstanceId)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties"
        Set-RegValue -Path $p -Name 'MSISupported' -Value 1
    }
}

# docs/AUDIT.md B-05: below this much RAM, compression avoids page file reads under load, so it stays on.
$MemoryCompressionMinGB = 32

function Test-MemoryCompressionTarget {
    param([double]$RamGB)
    return $RamGB -ge $MemoryCompressionMinGB
}

function Disable-MemoryCompression {
    $ram = (Get-CimInstance Win32_PhysicalMemory | Measure-Object -Property Capacity -Sum).Sum / 1GB
    if (-not (Test-MemoryCompressionTarget -RamGB $ram)) { Write-Log "Memory compression kept (RAM is $([Math]::Round($ram, 1)) GB, the change needs $MemoryCompressionMinGB GB or more)."; return }
    if ($Ctx.Reapply -and -not (Get-MMAgent).MemoryCompression) { return }
    if (Test-DryRun 'disable memory compression') { return }
    if ($null -eq $script:State.MemCompress) { Set-StateValue -Name 'MemCompress' -Value ([bool](Get-MMAgent).MemoryCompression) }
    Disable-MMAgent -MemoryCompression
    Write-Log 'Memory compression disabled (takes effect after a restart).' 'OK'
}

$SleepStudyLogs = 'Microsoft-Windows-SleepStudy/Diagnostic', 'Microsoft-Windows-Kernel-Processor-Power/Diagnostic', 'Microsoft-Windows-UserModePowerService/Diagnostic'

function Disable-SleepStudy {
    if ($Ctx.Reapply -and @($SleepStudyLogs | Where-Object { ((& wevtutil.exe gl $_) | Out-String) -match 'enabled:\s*true' }).Count -eq 0) { return }
    if (Test-DryRun 'turn off the Sleep Study and power diagnostic event logs') { return }
    # Record which logs were on, the first time only, so -Revert turns back on exactly those and no more.
    if ($script:State.SleepStudy -eq $false) {
        Set-StateValue -Name 'SleepStudy' -Value @($SleepStudyLogs | Where-Object { ((& wevtutil.exe gl $_) | Out-String) -match 'enabled:\s*true' })
    }
    foreach ($log in $SleepStudyLogs) {
        & wevtutil.exe sl $log /e:false | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Log "wevtutil could not turn off $log ($LASTEXITCODE)." 'WARN' }
    }
}

function Get-MaxPasswordAge {
    # Days, or 'unlimited'. net accounts prints localised labels and words, but its line order is fixed: the third
    # line is the maximum password age, and a number there is days while any word means unlimited.
    $lines = @(& net.exe accounts)
    if ($LASTEXITCODE -ne 0 -or $lines.Count -lt 3) { throw "net accounts failed ($LASTEXITCODE)." }
    $value = ($lines[2] -split ':')[-1].Trim()
    if ($value -match '^\d+$') { return $value }
    return 'unlimited'
}

function Set-PasswordExpiry {
    if ([Environment]::OSVersion.Version.Build -le 19045) { Write-Log 'Password expiry change skipped (Windows 11 only).'; return }
    if ($Ctx.Reapply -and (Get-MaxPasswordAge) -eq 'unlimited') { return }
    if (Test-DryRun 'set the maximum local password age to unlimited') { return }
    if ($script:State.PwAge -eq $false) { Set-StateValue -Name 'PwAge' -Value (Get-MaxPasswordAge) }
    & net.exe accounts /maxpwage:unlimited | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "net accounts /maxpwage:unlimited failed ($LASTEXITCODE)." }
}

function Restore-MemoryCompression {
    Enable-MMAgent -MemoryCompression
    Write-Log 'Memory compression re-enabled.' 'OK'
}

function Restore-SleepStudy {
    # State from older runs only says $true (all were turned off); newer runs list the logs that were on.
    $logs = @($SleepStudyLogs)
    if ($script:State.SleepStudy -ne $true) { $logs = @($script:State.SleepStudy | Where-Object { $SleepStudyLogs -contains $_ }) }
    foreach ($log in $logs) {
        & wevtutil.exe sl $log /e:true | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Log "wevtutil could not turn $log back on ($LASTEXITCODE)." 'WARN' }
    }
    Write-Log "Sleep Study logs restored: $($logs.Count) turned back on." 'OK'
}

function Restore-PasswordExpiry {
    # Older runs stored $true and no value: 42 days is the Windows default.
    $age = '42'
    if ($script:State.PwAge -ne $true) { $age = [string]$script:State.PwAge }
    if ($age -notmatch '^(\d{1,3}|unlimited)$') { throw "Saved password age '$age' is not valid, not restoring it." }
    & net.exe accounts "/maxpwage:$age" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "net accounts /maxpwage:$age failed ($LASTEXITCODE)." }
    Write-Log "Maximum password age set back to $age$(if ($age -ne 'unlimited') { ' days' })." 'OK'
}

function Restore-ConsentDatabase {
    Stop-Service -Name camsvc -Force -ErrorAction SilentlyContinue
    Copy-Item -Path (Join-Path $script:State.ConsentDb '*') -Destination (Join-Path $env:ProgramData 'Microsoft\Windows\CapabilityAccessManager') -Force
}

function Reset-FaultTolerantHeap {
    if (Test-DryRun 'reset the fault tolerant heap') { return }
    Start-Process rundll32.exe -ArgumentList 'fthsvc.dll, FthSysprepSpecialize' -WindowStyle Hidden
}

function Disable-NotificationSettings {
    $root = 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings'
    $key = Open-RegKey -Full $root
    if (-not $key) { return }
    $subs = @()
    try {
        $stack = [System.Collections.Generic.Stack[object]]::new()
        $stack.Push(@($key, $root))
        while ($stack.Count -gt 0) {
            $item = $stack.Pop(); $k = $item[0]; $p = $item[1]
            $subs += $p
            foreach ($n in $k.GetSubKeyNames()) {
                $child = $k.OpenSubKey($n)
                if ($child) { $stack.Push(@($child, "$p\$n")) }
            }
            if ($k -ne $key) { $k.Close() }
        }
    }
    finally { $key.Close() }
    foreach ($p in ($subs | Where-Object { $_ -ne $root })) { Set-RegValue -Path $p -Name 'Enabled' -Value 0 }
}

function Reset-ConsentDatabase {
    # Upstream clears the stored app permissions so the privacy denials apply to apps that were already allowed.
    $dir = Join-Path $env:ProgramData 'Microsoft\Windows\CapabilityAccessManager'
    $files = @(Get-ChildItem -Path (Join-Path $dir 'CapabilityConsentStorage.db*') -ErrorAction SilentlyContinue)
    if ($files.Count -eq 0) { return }
    if (Test-DryRun 'back up and delete the capability consent database') { return }
    $backup = Join-Path $StateDir 'consent-db'
    New-Item -ItemType Directory -Path $backup -Force | Out-Null
    if (-not $script:State.ConsentDb) {
        foreach ($f in $files) { Copy-Item -LiteralPath $f.FullName -Destination $backup -Force }
        Set-StateValue -Name 'ConsentDb' -Value $backup
    }
    Stop-Service -Name camsvc -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1
    foreach ($f in $files) {
        try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop }
        catch {
            if (-not (Invoke-AsTI -PsCommand "Remove-Item -LiteralPath $(ConvertTo-PsLiteral $f.FullName) -Force")) { Write-Log "Could not delete $($f.FullName); app permissions already granted stay as they are." 'WARN' }
        }
    }
    Write-Log 'Capability consent database reset (backup kept).' 'OK'
}

function Restore-ExplorerValues {
    # For -Revert: Explorer saves its own copy of its settings when it exits, so it is stopped first (forced, so it
    # saves nothing), the values are written again, and Explorer is started if Windows did not start it by itself.
    param([object[]]$Entries)
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 500
    $entries = @($Entries)
    [array]::Reverse($entries)   # oldest record last, as in the main restore
    foreach ($e in $entries) {
        try { Restore-RegValue -Entry $e }
        catch { Write-Log "Could not restore $($e.Path)\$(Show-RegName $e.Name) again. $($_.Exception.Message)" 'WARN' }
    }
    $writtenAt = Get-Date
    Start-Sleep -Seconds 3
    # Windows starts Explorer again by itself a second or two after the kill. One that came up before the values were
    # written read the old ones and keeps them in memory, saving them over the restored ones later (HideIcons was back
    # at 1 after the revert of 15 Nov 2026). Stop any such Explorer; the next one reads the restored values.
    $stale = @(Get-Process -Name explorer -ErrorAction SilentlyContinue | Where-Object { $_ -and $_.StartTime -lt $writtenAt })
    if ($stale.Count -gt 0) {
        $stale | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 3
    }
    if (-not (Get-Process -Name explorer -ErrorAction SilentlyContinue)) { Start-Process -FilePath (Join-Path $env:windir 'explorer.exe') }
    Write-Log "Explorer restarted with $($entries.Count) restored setting(s)." 'OK'
}

function Update-UserVisuals {
    if ($Ctx.DryRun) { Write-Log 'DRY RUN, would: refresh user settings and restart Explorer.'; return }
    1..5 | ForEach-Object { & rundll32.exe user32.dll, UpdatePerUserSystemParameters, 1, True; Start-Sleep -Milliseconds 5 }
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
}
#endregion

#region Start menu and Quick Assist -------------------------------------------------------
$script:StartLayoutDir = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy\LocalState'

function Get-DesktopFolders {
    $dirs = @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('CommonDesktopDirectory'))
    return @($dirs | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -Unique)
}

function Clear-DesktopIcons {
    $panel = 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons'
    # Recycle Bin, This PC, user files, Network, Control Panel.
    $system = '{645FF040-5081-101B-9F08-00AA002F954E}', '{20D04FE0-3AEA-1069-A2D8-08002B30309D}', '{59031a47-3f72-44a7-89c5-5595fe6b30ee}', '{F02C1A0D-BE21-4350-88B0-7367FC96EF3C}', '{5399E694-6CE5-4D6C-8FCE-1D8870FDCBA0}'
    foreach ($p in 'NewStartPanel', 'ClassicStartMenu') {
        foreach ($g in $system) { Set-RegValue -Path "$panel\$p" -Name $g -Value 1 }
    }
    if ($Opt['HideAllDesktopIcons']) {
        Set-RegValue -Path 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'HideIcons' -Value 1
    }
    # Shortcuts are moved (not deleted) so -Revert can put them back. Other files and folders are never touched.
    $moved = 0; $left = 0
    foreach ($dir in Get-DesktopFolders) {
        foreach ($item in @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' })) {
            if ($item.PSIsContainer -or $item.Extension -notin '.lnk', '.url') { $left++; continue }
            if (Test-DryRun "move the shortcut $($item.FullName) out of the desktop") { continue }
            $target = Join-Path $StateDir ('desktop-backup\' + (($dir -replace '[\\/:*?"<>| ]', '_')))
            New-Item -ItemType Directory -Path $target -Force | Out-Null
            $to = Join-Path $target $item.Name
            # Recorded first: Restore-DesktopIcons only moves back what really arrived in the backup folder.
            Add-StateRecord -Section 'DesktopMoved' -Item ([pscustomobject]@{ From = $item.FullName; To = $to })
            Move-Item -LiteralPath $item.FullName -Destination $to -Force
            $moved++
        }
    }
    if (-not $Ctx.DryRun) {
        Write-Log "Desktop cleared: $moved shortcut(s) moved to the backup folder. $left file or folder item(s) were left on the desktop untouched." 'OK'
        $Ctx.ShellDirty = $true
    }
}

function Restore-DesktopIcons {
    foreach ($m in $script:State.DesktopMoved) {
        if ((Test-Path -LiteralPath $m.To) -and -not (Test-Path -LiteralPath $m.From)) {
            New-Item -ItemType Directory -Path (Split-Path $m.From -Parent) -Force | Out-Null
            Move-Item -LiteralPath $m.To -Destination $m.From -Force
        }
    }
    Write-Log 'Desktop shortcuts restored.' 'OK'
    $Ctx.ShellDirty = $true
}

function Clear-StartPins {
    if ([Environment]::OSVersion.Version.Build -le 19045) { Write-Log 'Start pin reset is for Windows 11 only, skipped.'; return }
    if (-not (Test-Path -LiteralPath $script:StartLayoutDir)) { Write-Log 'Start menu data folder not found, skipped.' 'WARN'; return }
    if (Test-DryRun 'clear every pinned app in the Start menu (the current layout is backed up first)') { return }
    $file = Join-Path $script:StartLayoutDir 'start2.bin'
    $backup = Join-Path $StateDir 'start2.bin.original'
    # Backed up once per run cycle, keyed on the state: a backup left by an earlier, reverted cycle is outdated.
    if (-not $script:State.StartLayout -and (Test-Path -LiteralPath $file)) {
        Copy-Item -LiteralPath $file -Destination $backup -Force
        Set-StateValue -Name 'StartLayout' -Value $backup
    }
    $bytes = [Convert]::FromBase64String(($EmptyStartLayout -join ''))
    # Same approach as upstream: stop the shell host, replace the layout file, let the Start menu reload.
    Stop-Process -Name sihost -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1
    [IO.File]::WriteAllBytes($file, $bytes)
    Stop-Process -Name StartMenuExperienceHost -Force -ErrorAction SilentlyContinue
    Write-Log 'Start menu pins cleared. If old pins still show, sign out and back in. All apps are still under All apps.' 'OK'
}

function Restore-StartPins {
    if (-not $script:State.StartLayout -or -not (Test-Path -LiteralPath $script:State.StartLayout)) { return }
    Stop-Process -Name sihost -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 1
    Copy-Item -LiteralPath $script:State.StartLayout -Destination (Join-Path $script:StartLayoutDir 'start2.bin') -Force
    Stop-Process -Name StartMenuExperienceHost -Force -ErrorAction SilentlyContinue
    # Used up: the next run takes a fresh backup of whatever layout exists then.
    Remove-Item -LiteralPath $script:State.StartLayout -Force -ErrorAction SilentlyContinue
    Write-Log 'Start menu layout restored.' 'OK'
}

# Optional features turned off by LegacyFeatures and HypervisorFeatures. Turning a feature off removes it from the
# running system; -Revert turns back on only the ones the run turned off. Names missing on a build are skipped.
$FeatureGroups = [ordered]@{
    LegacyFeatures     = @('SMB1Protocol', 'MicrosoftWindowsPowerShellV2Root', 'MicrosoftWindowsPowerShellV2', 'Recall', 'WorkFolders-Client', 'WindowsMediaPlayer')
    HypervisorFeatures = @('Microsoft-Hyper-V-All', 'VirtualMachinePlatform', 'HypervisorPlatform', 'Microsoft-Windows-Subsystem-Linux', 'Containers-DisposableClientVM')
}

function Get-EnabledFeatureNames {
    # Listing every feature through Windows servicing took about a minute on the Windows 11 ARM runner, in every dry
    # run, run and -Reapply pass (CI step times, 13 Nov 2026). Win32_OptionalFeature answers for just these names in
    # about a second. It may still call a feature turned off before the restart "enabled", so each one it calls enabled
    # is confirmed by name through servicing, which tells Enabled from DisablePending.
    param([string[]]$Names)
    $filter = (@($Names) | ForEach-Object { "Name='$($_ -replace "'", "''")'" }) -join ' OR '
    $maybe = @(Get-CimInstance -ClassName Win32_OptionalFeature -Filter $filter -ErrorAction Stop | Where-Object { $_.InstallState -eq 1 } | ForEach-Object { $_.Name })
    return @(foreach ($name in $maybe) {
            $f = Get-WindowsOptionalFeature -Online -FeatureName $name -ErrorAction Stop
            if ($f -and [string]$f.State -eq 'Enabled') { $name }
        })
}

function Get-FeaturesNotBackOn {
    # For the revert check: the named features that are neither on nor turning on at the next restart, as
    # "Name (State)". The light query settles the ones that are on; the rest, usually the few -Revert just turned
    # back on, are asked by name through servicing, which knows EnablePending. Listing every feature took 82 s on
    # the Windows 11 ARM runner (CI step times, 13 Nov 2026).
    param([string[]]$Names)
    $filter = (@($Names) | ForEach-Object { "Name='$($_ -replace "'", "''")'" }) -join ' OR '
    $on = @(Get-CimInstance -ClassName Win32_OptionalFeature -Filter $filter -ErrorAction SilentlyContinue | Where-Object { $_.InstallState -eq 1 } | ForEach-Object { $_.Name })
    return @(foreach ($name in $Names) {
            if ($on -contains $name) { continue }
            $f = Get-WindowsOptionalFeature -Online -FeatureName $name -ErrorAction SilentlyContinue
            $state = if ($f) { [string]$f.State } else { 'not found' }
            if ($state -notin 'Enabled', 'EnablePending') { "$name ($state)" }
        })
}

function Disable-FeatureGroup {
    param([Parameter(Mandatory)][string]$Group)
    $on = @(Get-EnabledFeatureNames -Names $FeatureGroups[$Group])
    if ($on.Count -eq 0) { Write-Log "$Group`: none of $($FeatureGroups[$Group] -join ', ') is turned on."; return }
    $todo = @($on | Where-Object { -not (Test-DryRun "turn off the optional feature $_") })
    if ($todo.Count -eq 0) { return }
    foreach ($name in $todo) { if (@($script:State.Features) -notcontains $name) { Add-StateRecord -Section 'Features' -Item $name } }
    Set-FeatureState -Names $todo -Enable $false
}

function Set-FeatureState {
    # All names in one call: each call is one Windows servicing session and waits its turn in the servicing queue,
    # which took minutes per feature in the VM test of 13 Nov 2026. If the joint call fails, each name is tried alone
    # so the log says which one failed.
    param([Parameter(Mandatory)][string[]]$Names, [Parameter(Mandatory)][bool]$Enable)
    $verb = if ($Enable) { 'turned back on' } else { 'turned off' }
    $call = {
        param([string[]]$n)
        if ($Enable) { Enable-WindowsOptionalFeature -Online -FeatureName $n -All -NoRestart -ErrorAction Stop | Out-Null }
        else { Disable-WindowsOptionalFeature -Online -FeatureName $n -NoRestart -ErrorAction Stop | Out-Null }
    }
    try {
        & $call $Names
        foreach ($name in $Names) { Write-Log "Optional feature $verb`: $name (finishes at the next restart)." 'OK' }
        return
    }
    catch {
        if ($Names.Count -eq 1) { Write-Log "Could not change the optional feature $($Names[0]). $($_.Exception.Message)" 'WARN'; return }
        Write-Log "Changing the optional features $($Names -join ', ') together failed ($($_.Exception.Message)); trying one at a time."
    }
    foreach ($name in $Names) {
        try { & $call @(, $name); Write-Log "Optional feature $verb`: $name (finishes at the next restart)." 'OK' }
        catch { Write-Log "Could not change the optional feature $name. $($_.Exception.Message)" 'WARN' }
    }
}

function Restore-Features {
    # Only names this script knows, never whatever a state file says.
    $known = @($FeatureGroups.Values | ForEach-Object { $_ })
    $names = @()
    foreach ($name in @($script:State.Features)) {
        if ($known -notcontains $name) { Write-Log "Unexpected feature '$name' in the state file, not restoring it." 'WARN'; continue }
        $names += $name
    }
    if ($names.Count -gt 0) { Set-FeatureState -Names $names -Enable $true }
}

function Test-QuickAssistPresent {
    if (@(Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*QuickAssist*' }).Count -gt 0) { return $true }
    return Test-Path -LiteralPath (Join-Path $env:windir 'System32\quickassist.exe')
}

function Remove-QuickAssist {
    # -Reapply: Quick Assist that is still gone is not drift.
    if ($Ctx.Reapply -and -not (Test-QuickAssistPresent)) { return }
    if (Test-DryRun 'remove Quick Assist (Windows capability, package and app)') { return }
    $removed = 0
    foreach ($cap in @(Get-WindowsCapability -Online | Where-Object { $_.Name -like 'App.Support.QuickAssist~~~~*' -and $_.State -eq 'Installed' })) {
        try { Remove-WindowsCapability -Online -Name $cap.Name -ErrorAction Stop | Out-Null; $removed++; Write-Log "Removed capability: $($cap.Name)" 'OK' }
        catch { Write-Log "Could not remove capability $($cap.Name). $($_.Exception.Message)" 'WARN' }
    }
    foreach ($pkg in @(Get-WindowsPackage -Online | Where-Object { $_.PackageName -like 'Microsoft-Windows-QuickAssist-Package*' -and $_.PackageName -notlike '*wow64*' -and $_.PackageState -eq 'Installed' })) {
        try { Remove-WindowsPackage -Online -PackageName $pkg.PackageName -NoRestart -ErrorAction Stop | Out-Null; $removed++; Write-Log "Removed package: $($pkg.PackageName)" 'OK' }
        catch { Write-Log "Could not remove package $($pkg.PackageName). $($_.Exception.Message)" 'WARN' }
    }
    if ($PSVersionTable.PSEdition -eq 'Core') { Import-Module Appx -UseWindowsPowerShell -WarningAction SilentlyContinue }
    foreach ($app in @(Get-AppxPackage -AllUsers | Where-Object { $_.Name -like '*QuickAssist*' })) {
        try { Remove-AppxPackage -Package $app.PackageFullName -AllUsers -ErrorAction Stop; $removed++; Write-Log "Removed app: $($app.Name)" 'OK' }
        catch { Write-Log "Could not remove app $($app.Name). $($_.Exception.Message)" 'WARN' }
    }
    if ($removed -eq 0) { Write-Log 'Quick Assist was not found, nothing to remove.' }
    else { Write-Log 'Quick Assist removed. To get it back: Add-WindowsCapability -Online -Name App.Support.QuickAssist~~~~0.0.1.0, or install it from the Store.' 'WARN' }
}

function Get-OneDriveState {
    # Where OneDrive is installed (per user, or per machine in Program Files), its uninstallers, and the accounts
    # signed in for the user running the script.
    param([string]$LocalAppData = $env:LOCALAPPDATA, [string[]]$ProgramDirs = @($env:ProgramFiles, ${env:ProgramFiles(x86)}))
    $machineDirs = @($ProgramDirs | Where-Object { $_ } | ForEach-Object { Join-Path $_ 'Microsoft OneDrive' })
    $installed = @(@((Join-Path $LocalAppData 'Microsoft\OneDrive')) + $machineDirs | ForEach-Object { Join-Path $_ 'OneDrive.exe' } | Where-Object { Test-Path -LiteralPath $_ })
    # This runs elevated, so uninstallers come only from folders that need administrator rights to write to: never
    # the per user copy under %LOCALAPPDATA%, which any program running as the user could replace. The Windows stub
    # below uninstalls a per user install as well.
    $uninstallers = [System.Collections.Generic.List[object]]::new()
    foreach ($d in $machineDirs) {
        foreach ($f in @(Get-ChildItem -Path (Join-Path $d '*\OneDriveSetup.exe') -ErrorAction SilentlyContinue)) { $uninstallers.Add([pscustomobject]@{ Path = $f.FullName; Arguments = @('/uninstall', '/allusers') }) }
    }
    foreach ($f in @('System32', 'SysWOW64' | ForEach-Object { Join-Path $env:windir "$_\OneDriveSetup.exe" } | Where-Object { Test-Path -LiteralPath $_ })) { $uninstallers.Add([pscustomobject]@{ Path = $f; Arguments = @('/uninstall') }) }
    $accounts = @()
    $key = Open-RegKey -Full 'HKEY_CURRENT_USER\Software\Microsoft\OneDrive\Accounts'
    if ($key) {
        try {
            foreach ($n in $key.GetSubKeyNames()) {
                $k = $key.OpenSubKey($n)
                if (-not $k) { continue }
                try { if ([string]$k.GetValue('UserEmail', '')) { $accounts += $n } } finally { $k.Close() }
            }
        }
        finally { $key.Close() }
    }
    return [pscustomobject]@{ Installed = $installed; Uninstallers = $uninstallers.ToArray(); SignedIn = $accounts }
}

function Get-EdgeState {
    # Edge itself, its uninstallers (always under Program Files, which only administrators can write to), and whether
    # the WebView2 runtime is present. WebView2 lives in its own EdgeWebView folder and is never touched here.
    param([string[]]$ProgramDirs = @(${env:ProgramFiles(x86)}, $env:ProgramFiles))
    $roots = @($ProgramDirs | Where-Object { $_ } | ForEach-Object { Join-Path $_ 'Microsoft\Edge\Application' })
    $installed = @($roots | ForEach-Object { Join-Path $_ 'msedge.exe' } | Where-Object { Test-Path -LiteralPath $_ })
    $setups = @($roots | ForEach-Object { Get-ChildItem -Path (Join-Path $_ '*\Installer\setup.exe') -ErrorAction SilentlyContinue } | Sort-Object { [version]($_.Directory.Parent.Name -replace '[^0-9.]', '') } -Descending -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
    $webview = @($ProgramDirs | Where-Object { $_ } | ForEach-Object { Join-Path $_ 'Microsoft\EdgeWebView\Application' } | Where-Object { Test-Path -LiteralPath $_ }).Count -gt 0
    return [pscustomobject]@{ Installed = ($installed.Count -gt 0); Paths = $installed; Setups = $setups; WebView2 = $webview }
}

function Get-DefaultHandler {
    # The ProgId the user chose for a URL protocol or file type, or '' when Windows decides.
    param([string]$Key)
    $snap = Get-RegSnapshot -Full "HKEY_CURRENT_USER\Software\Microsoft\Windows\Shell\Associations\$Key\UserChoice" -Name 'ProgId'
    if ($snap.Existed) { return [string]$snap.Value }
    return ''
}

function Get-EdgeRemovalBlock {
    # Why Edge must stay, or $null. Removing the default browser would leave links with nothing to open them.
    param([string]$HttpsHandler, [string]$HttpHandler)
    foreach ($h in $HttpsHandler, $HttpHandler) {
        if (-not $h -or $h -like 'MSEdge*') { return 'Edge is the default browser. Set another browser as default (Settings, Apps, Default apps) and run again.' }
    }
    return $null
}

function Remove-Edge {
    # Gone or kept, never half: Edge's own uninstaller runs, and Windows lets it finish only where Edge may be
    # uninstalled (device region in the EEA, Windows 11 23H2 or later). Elsewhere it refuses and Edge is kept; the
    # region is not faked. WebView2 and Microsoft Edge Update stay: apps embed WebView2 and it updates through them.
    $edge = Get-EdgeState
    if (-not $edge.Installed) { Write-Log 'Microsoft Edge is not installed.'; return }
    if ($Ctx.Reapply -and @($script:State.Removed) -notcontains 'Microsoft.Edge') { return }
    $block = Get-EdgeRemovalBlock -HttpsHandler (Get-DefaultHandler 'UrlAssociations\https') -HttpHandler (Get-DefaultHandler 'UrlAssociations\http')
    if ($block) { Write-Log "Edge kept: $block" 'WARN'; return }
    if ((Get-DefaultHandler 'FileAssociations\.pdf') -like 'MSEdge*') { Write-Log 'Edge opens PDF files now; after the removal choose another PDF app (Settings, Apps, Default apps).' 'WARN' }
    if ($edge.Setups.Count -eq 0) { Write-Log "Edge kept: its uninstaller was not found under $($edge.Paths -join ', ')." 'WARN'; return }
    $setup = $edge.Setups[0]
    if (Test-DryRun "uninstall Microsoft Edge with $setup (WebView2 stays)") { return }
    $sig = Get-AuthenticodeSignature -FilePath $setup
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Microsoft Corporation') { throw "The Edge uninstaller $setup is not validly signed by Microsoft. Refusing to run it." }
    Stop-Process -Name msedge -Force -ErrorAction SilentlyContinue   # only the browser; msedgewebview2 keeps running
    $proc = Start-Process -FilePath $setup -ArgumentList '--uninstall', '--system-level', '--force-uninstall', '--verbose-logging' -PassThru -WindowStyle Hidden
    $null = $proc.Handle
    if (-not $proc.WaitForExit(300000)) { Write-Log 'The Edge uninstaller did not finish within 5 minutes.' 'WARN' }
    if ((Get-EdgeState).Installed) {
        Write-Log "Edge kept: Windows refused the uninstall (exit code $($proc.ExitCode)). It allows it only when the device region is in the European Economic Area." 'WARN'
        return
    }
    if (@($script:State.Removed) -notcontains 'Microsoft.Edge') { Add-StateRecord -Section 'Removed' -Item 'Microsoft.Edge' }
    $links = @(
        (Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) 'Microsoft Edge.lnk'),
        (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Microsoft Edge.lnk'),
        (Join-Path ([Environment]::GetFolderPath('CommonPrograms')) 'Microsoft Edge.lnk'),
        (Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar\Microsoft Edge.lnk'))
    foreach ($l in $links) { Remove-Item -LiteralPath $l -Force -ErrorAction SilentlyContinue }
    Write-Log "Microsoft Edge uninstalled; WebView2 $(if ((Get-EdgeState).WebView2) { 'is still installed' } else { 'was not installed before either' }). Your Edge profile stays in %LOCALAPPDATA%\Microsoft\Edge. To get Edge back: winget install Microsoft.Edge." 'OK'
}

function Remove-OneDrive {
    # Gone or kept, never half: with an account signed in, files that live only in the cloud would become unreachable
    # here, so OneDrive stays as it is and the log says why.
    $od = Get-OneDriveState
    if ($od.SignedIn.Count -gt 0) {
        Write-Log "OneDrive kept: an account is signed in ($($od.SignedIn -join ', ')). Removing it would leave files that are only in the cloud unreachable here. Sign out of OneDrive (Settings, Account, Unlink this PC) and run again, or skip RemoveOneDrive." 'WARN'
        return
    }
    Set-TweakList $OneDriveRegs
    if ($od.Installed.Count -eq 0) { Write-Log 'OneDrive is not installed; the policy keeps it from setting itself up again.'; return }
    if (Test-DryRun "uninstall OneDrive ($($od.Installed -join ', '))") { return }
    Stop-Process -Name OneDrive -Force -ErrorAction SilentlyContinue
    foreach ($u in $od.Uninstallers) {
        if (@((Get-OneDriveState).Installed).Count -eq 0) { break }
        $proc = Start-Process -FilePath $u.Path -ArgumentList $u.Arguments -PassThru -WindowStyle Hidden
        $null = $proc.Handle   # keeps the exit code readable after the process ends
        if (-not $proc.WaitForExit(300000)) { Write-Log "OneDrive uninstaller $($u.Path) did not finish within 5 minutes." 'WARN'; continue }
        Write-Log "OneDrive uninstaller $($u.Path) $($u.Arguments -join ' ') exited with code $($proc.ExitCode)."
    }
    $left = @((Get-OneDriveState).Installed)
    if ($left.Count -eq 0) { Write-Log 'OneDrive uninstalled. Files in the OneDrive folder stay on disk. To get it back: -Revert (lifts the policy), then winget install Microsoft.OneDrive.' 'OK' }
    else { $Ctx.Failures++; Write-Log "OneDrive is still installed: $($left -join ', ')." 'ERROR' }
}
#endregion

#region Defender --------------------------------------------------------------------------
function Set-DefenderState {
    param([Parameter(Mandatory)][ValidateSet('Disable', 'Enable')][string]$Mode)
    $root = 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows Defender'
    $rtp = "$root\Real-Time Protection"
    $rtpValues = 'DisableRealtimeMonitoring', 'DisableBehaviorMonitoring', 'DisableIOAVProtection', 'DisableOnAccessProtection', 'DisableScanOnRealtimeEnable'
    if ($Mode -eq 'Disable') {
        $status = Get-MpComputerStatus -ErrorAction Stop
        if ($status.PSObject.Properties['IsTamperProtected'] -and $status.IsTamperProtected) {
            throw 'Tamper Protection is on. Turn it off yourself in Windows Security (Virus and threat protection settings), then run again. This script does not try to bypass it.'
        }
        if (Test-DryRun 'disable Defender real time protection through policy and Set-MpPreference') { return }
        Save-DefenderPrefs
        Set-RegValue -Path $root -Name 'DisableAntiSpyware' -Value 1
        foreach ($v in $rtpValues) { Set-RegValue -Path $rtp -Name $v -Value 1 }
        Set-MpPreference -DisableRealtimeMonitoring $true -DisableBehaviorMonitoring $true -DisableIOAVProtection $true -ErrorAction Stop
        Write-Log 'Defender real time protection is now disabled. Windows may switch it back on after updates.' 'WARN'
    }
    else {
        if (Test-DryRun 'remove Defender policy blocks and enable real time protection') { return }
        Save-DefenderPrefs
        Remove-RegValue -Path $root -Name 'DisableAntiSpyware'
        foreach ($v in $rtpValues) { Remove-RegValue -Path $rtp -Name $v }
        Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -ErrorAction Stop
        Write-Log 'Defender policy blocks removed and real time protection enabled.' 'OK'
    }
}

function Save-DefenderPrefs {
    # docs/AUDIT.md A-17: the three preferences -Defender changes are recorded the first time, so -Revert puts back
    # what was there instead of switching everything on.
    if ($script:State.Defender -eq $true) { return }
    $p = Get-MpPreference -ErrorAction Stop
    Set-StateValue -Name 'DefenderPrefs' -Value ([pscustomobject]@{
            DisableRealtimeMonitoring = [bool]$p.DisableRealtimeMonitoring
            DisableBehaviorMonitoring = [bool]$p.DisableBehaviorMonitoring
            DisableIOAVProtection     = [bool]$p.DisableIOAVProtection
        })
    Set-StateValue -Name 'Defender' -Value $true
}

function Restore-DefenderPrefs {
    $prefs = $script:State.DefenderPrefs
    if (-not $prefs) {
        # State from v7.4 and older holds no preferences, only that -Defender was used.
        Set-MpPreference -DisableRealtimeMonitoring $false -DisableBehaviorMonitoring $false -DisableIOAVProtection $false -ErrorAction Stop
        Write-Log 'Defender real time protection enabled (no recorded preferences: the state comes from an older version).' 'OK'
        return
    }
    Set-MpPreference -DisableRealtimeMonitoring ([bool]$prefs.DisableRealtimeMonitoring) -DisableBehaviorMonitoring ([bool]$prefs.DisableBehaviorMonitoring) -DisableIOAVProtection ([bool]$prefs.DisableIOAVProtection) -ErrorAction Stop
    Write-Log "Defender preferences restored as recorded: DisableRealtimeMonitoring $([bool]$prefs.DisableRealtimeMonitoring), DisableBehaviorMonitoring $([bool]$prefs.DisableBehaviorMonitoring), DisableIOAVProtection $([bool]$prefs.DisableIOAVProtection)." 'OK'
}
#endregion

#region Quiet Defender, network, cleanup, mitigations, timer ------------------------------
function Wait-TamperProtectionOff {
    # Tamper Protection exists to stop software from changing Defender, so a script cannot and must not switch it off.
    # Ask for it up front instead, with the right Windows Security page open. -Force skips the question.
    if ($Ctx.DryRun -or $Force) { return }
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        try { $tamper = [bool](Get-MpComputerStatus -ErrorAction Stop).IsTamperProtected }
        catch { Write-Log "Defender status is not available, so Tamper Protection was not checked. $($_.Exception.Message)"; return }
        if (-not $tamper) { return }
        Write-Log 'Tamper Protection is on. Defender settings changed by this run (policy values, real time protection) may be ignored or reverted.' 'WARN'
        try { Start-Process 'windowsdefender://threatsettings/' }
        catch { Write-Log "Could not open Windows Security. Open it yourself: Virus and threat protection, Manage settings. $($_.Exception.Message)" 'WARN' }
        $answer = Read-Host 'Turn Tamper Protection off in Windows Security, then press Enter to check again (type SKIP to continue anyway)'
        if ($answer -ceq 'SKIP') { return }
    }
    Write-Log 'Tamper Protection is still on, continuing. Defender changes may not stick; the health check will say so.' 'WARN'
}

function Set-DefenderQuiet {
    try {
        $status = Get-MpComputerStatus -ErrorAction Stop
        if ($status.PSObject.Properties['IsTamperProtected'] -and $status.IsTamperProtected) {
            Write-Log 'Tamper Protection is on, so Defender may ignore or revert these policy values. Turn it off in Windows Security first for a reliable result.' 'WARN'
        }
    }
    catch { Write-Log "Defender status is not available, so Tamper Protection was not checked. $($_.Exception.Message)" }
    Set-TweakList $DefenderQuietRegs
    if (-not $Ctx.DryRun) { Write-Log 'Defender cloud reporting, sample submission, infection reports and notifications are off by policy. Protection stays on.' 'OK' }
}

function Get-NetAdapterTweaks {
    # One tweak per value to write, for the physical adapters only (matched through the adapter GUID).
    param([string[]]$Keywords, [switch]$AllowOff)
    $tweaks = [System.Collections.Generic.List[object]]::new()
    $guids = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object { $_.InterfaceGuid })
    $class = Open-RegKey -Full $NetAdapterClassKey
    if (-not $class) { return $tweaks }
    try {
        foreach ($sub in $class.GetSubKeyNames()) {
            if ($sub -notmatch '^\d{4}$') { continue }
            $child = $class.OpenSubKey($sub)
            if (-not $child) { continue }
            try {
                if ($guids -notcontains [string]$child.GetValue('NetCfgInstanceId', '')) { continue }
                $full = "$NetAdapterClassKey\$sub"
                if ($AllowOff) { $tweaks.Add((New-Tweak $full 'PnPCapabilities' 24 'DWord')) }
                $names = @($child.GetValueNames())
                foreach ($kw in $Keywords) {
                    if ($names -notcontains $kw) { continue }
                    if ($child.GetValueKind($kw) -eq [Microsoft.Win32.RegistryValueKind]::DWord) { $tweaks.Add((New-Tweak $full $kw 0 'DWord')) }
                    else { $tweaks.Add((New-Tweak $full $kw '0' 'String')) }
                }
            }
            finally { $child.Close() }
        }
    }
    finally { $class.Close() }
    return $tweaks
}

function Set-NetAdapterOff {
    # The adapter is not restarted here: a restart would drop a remote desktop session. A reboot applies the values.
    param([string]$Label, [string[]]$Keywords, [switch]$AllowOff)
    $tweaks = @(Get-NetAdapterTweaks -Keywords $Keywords -AllowOff:$AllowOff)
    if ($tweaks.Count -eq 0) { Write-Log "$Label`: no matching values on the physical network adapters." 'WARN'; return }
    Set-TweakList $tweaks
    if ($Ctx.DryRun) { return }
    $adapters = @($tweaks | ForEach-Object { $_.Path } | Select-Object -Unique).Count
    Write-Log "$Label`: $($tweaks.Count) value(s) set on $adapters adapter(s). They apply after a restart." 'OK'
}

function Get-TcpLatencyTweaks {
    # Two values per physical adapter, under the TCP/IP interface key named by its GUID (skipped when the key is absent).
    $tweaks = [System.Collections.Generic.List[object]]::new()
    foreach ($adapter in @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue)) {
        $full = "$TcpInterfacesKey\$($adapter.InterfaceGuid)"
        if (-not (Test-Path -LiteralPath "Registry::$full")) { continue }
        $tweaks.Add((New-Tweak $full 'TcpAckFrequency' 1 'DWord'))
        $tweaks.Add((New-Tweak $full 'TCPNoDelay' 1 'DWord'))
    }
    return $tweaks
}

function Set-TcpLatency {
    $tweaks = @(Get-TcpLatencyTweaks)
    if ($tweaks.Count -eq 0) { Write-Log 'TCP latency: no physical network adapter with a TCP/IP interface key.' 'WARN'; return }
    Set-TweakList $tweaks
    if ($Ctx.DryRun) { return }
    Write-Log "TCP latency: $($tweaks.Count) value(s) set on $([int]($tweaks.Count / 2)) adapter(s). They apply after a restart." 'OK'
}

function Get-ReservedStorageState {
    # 'Enabled', 'Disabled', or '' when DISM cannot say (servicing busy, or a Windows that does not answer in English).
    $out = @(& cmd.exe /d /c 'dism.exe /Online /Get-ReservedStorageState 2>&1')
    if ($LASTEXITCODE -ne 0) { return '' }
    $m = [regex]::Match(($out -join ' '), 'state is:\s*(Enabled|Disabled)', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if ($m.Success) { return $m.Groups[1].Value }
    return ''
}

function Disable-ReservedStorage {
    if (Test-DryRun 'turn reserved storage off with DISM') { return }
    $before = Get-ReservedStorageState
    if ($before -eq 'Disabled') { Write-Log 'Reserved storage is already off.'; return }
    if ($before -eq '') { Write-Log 'DISM could not report the reserved storage state (Windows servicing may be busy), so it was left as it is.' 'WARN'; return }
    Set-StateValue -Name 'ReservedStorage' -Value $true   # recorded first: it was on, -Revert turns it on again
    $null = & cmd.exe /d /c 'dism.exe /Online /Set-ReservedStorageState /State:Disabled >nul 2>&1'
    if ($LASTEXITCODE -ne 0) { Write-Log "DISM could not turn reserved storage off (exit code $LASTEXITCODE). Try again after a restart." 'WARN'; return }
    Write-Log 'Reserved storage is off. The space it held is free again.' 'OK'
}

function Restore-ReservedStorage {
    $null = & cmd.exe /d /c 'dism.exe /Online /Set-ReservedStorageState /State:Enabled >nul 2>&1'
    if ($LASTEXITCODE -ne 0) { throw "DISM could not turn reserved storage back on (exit code $LASTEXITCODE)." }
    Write-Log 'Reserved storage is on again.' 'OK'
}

function Clear-ComponentStore {
    # StartComponentCleanup without /ResetBase: superseded versions go, installed updates can still be uninstalled.
    if (Test-DryRun 'clean up the component store with DISM (superseded update files are deleted, not reversible)') { return }
    Write-Log 'Component store cleanup started. It can take several minutes.'
    $null = & cmd.exe /d /c 'dism.exe /Online /Cleanup-Image /StartComponentCleanup >nul 2>&1'
    if ($LASTEXITCODE -ne 0) { Write-Log "Component store cleanup did not finish (DISM exit code $LASTEXITCODE). Windows servicing may be busy; try again after a restart." 'WARN'; return }
    Write-Log 'Component store cleaned up.' 'OK'
}

function Test-ProtectedPath {
    # Never delete the running script, the state folder, or a folder that holds either.
    param([string]$Path, [string[]]$Keep = @($PSCommandPath, $StateDir))
    foreach ($keep in $Keep) {
        if (-not $keep) { continue }
        if ($keep -ieq $Path) { return $true }
        if ($keep.StartsWith($Path.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
        if ($Path.StartsWith($keep.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Test-ReparsePoint {
    param([Parameter(Mandatory)]$Item)
    return [bool]($Item.Attributes -band [IO.FileAttributes]::ReparsePoint)
}

function Get-CleanupTree {
    # Lists everything below a folder without entering junctions or symbolic links. Windows PowerShell 5.1 follows them
    # with -Recurse, and Windows\Temp is writable by standard users, who could plant a link to files elsewhere.
    param([Parameter(Mandatory)][string]$Path)
    $pending = [System.Collections.Generic.Stack[string]]::new()
    $pending.Push($Path)
    while ($pending.Count -gt 0) {
        foreach ($child in @(Get-ChildItem -LiteralPath $pending.Pop() -Force -ErrorAction SilentlyContinue)) {
            $child
            if ($child.PSIsContainer -and -not (Test-ReparsePoint $child)) { $pending.Push($child.FullName) }
        }
    }
}

function Remove-CleanupEntry {
    # Files and links go first. A link is removed as a link only, so its target is never touched.
    param([Parameter(Mandatory)]$Item)
    if (-not (Test-ReparsePoint $Item) -and ($Item.Attributes -band [IO.FileAttributes]::ReadOnly)) {
        [IO.File]::SetAttributes($Item.FullName, [IO.FileAttributes]::Normal)
    }
    if ($Item.PSIsContainer) { [IO.Directory]::Delete($Item.FullName, $false) }
    else { [IO.File]::Delete($Item.FullName) }
}

function Clear-FolderContents {
    param([string]$Label, [string]$Path, [string[]]$Skip = @())
    if (-not (Test-Path -LiteralPath $Path)) { Write-Log "$Label`: $Path does not exist, nothing to do."; return }
    $top = @(Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue | Where-Object { -not (Test-NameMatch $_.Name $Skip) -and -not (Test-ProtectedPath $_.FullName) })
    $all = @(foreach ($item in $top) {
            $item
            if ($item.PSIsContainer -and -not (Test-ReparsePoint $item)) { Get-CleanupTree -Path $item.FullName }
        })
    $leaves = @($all | Where-Object { -not $_.PSIsContainer -or (Test-ReparsePoint $_) })
    $folders = @($all | Where-Object { $_.PSIsContainer -and -not (Test-ReparsePoint $_) } | Sort-Object { $_.FullName.Length } -Descending)
    # Summed by hand: Measure-Object returns no Sum property for empty input, which fails under StrictMode
    # whenever the folder holds only empty subfolders (a fresh SoftwareDistribution\Download, for example).
    [long]$bytes = 0
    foreach ($leaf in $leaves) { if (-not $leaf.PSIsContainer) { $bytes += $leaf.Length } }
    $mb = [Math]::Round($bytes / 1MB, 1)
    if (Test-DryRun "$Label`: delete $($top.Count) item(s), $mb MB, from $Path (links are removed as links, never followed)") { return }
    $kept = 0; $swapped = 0
    $root = $Path.TrimEnd('\') + '\'
    foreach ($entry in @($leaves) + @($folders)) {
        try {
            # Listed earlier, deleted by path now: a top level folder swapped for a link meanwhile (by another account)
            # would lead the delete elsewhere, so it is checked again right before. This narrows that gap; it cannot
            # close it.
            $rel = $entry.FullName.Substring($root.Length)
            if ($rel.Contains('\')) {
                $topPath = $root + $rel.Split('\')[0]
                if (([IO.File]::GetAttributes($topPath) -band [IO.FileAttributes]::ReparsePoint) -ne 0) { $swapped++; continue }
            }
            Remove-CleanupEntry -Item $entry
        }
        catch { $kept++ }   # in use, or changed meanwhile: left in place and counted
    }
    if ($swapped -gt 0) { Write-Log "$Label`: $swapped entr(ies) not deleted because a folder above them became a link during the cleanup." 'WARN' }
    Write-Log "$Label`: cleaned $Path ($($top.Count) top level item(s), $mb MB before). $kept entr(ies) in use and kept." 'OK'
}

function Clear-TempFiles {
    # C:\XboxGames is deliberately not touched: installed Xbox games live there.
    foreach ($path in @($env:TEMP, (Join-Path $env:SystemRoot 'Temp') | Select-Object -Unique)) {
        Clear-FolderContents -Label 'Temp cleanup' -Path $path -Skip 'ft-ti-*'
    }
}

function Stop-ServiceBounded {
    # Stop-Service waits forever for a service that will not stop. Returns $true once it is stopped.
    param([Parameter(Mandatory)][string]$Name, [int]$Seconds = 30)
    $svc = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if (-not $svc -or $svc.Status -eq 'Stopped') { return $true }
    try {
        if ($svc.Status -ne 'StopPending') { $svc.Stop() }
        $svc.WaitForStatus('Stopped', [TimeSpan]::FromSeconds($Seconds))
        return $true
    }
    catch { return $false }   # timed out, or the service refused the stop request
}

function Clear-UpdateDownloadCache {
    $path = Join-Path $env:SystemRoot 'SoftwareDistribution\Download'
    $stopped = @()
    if (Test-DryRun "stop UsoSvc, wuauserv and bits for up to 30 s each while the cache is cleared, then start them again") { $notStopped = @() }
    else {
        # UsoSvc first: while it runs it starts wuauserv again, which made this step wait forever.
        $notStopped = @(foreach ($name in 'UsoSvc', 'wuauserv', 'bits') {
                $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
                if (-not $svc -or $svc.Status -eq 'Stopped') { continue }
                $stopped += $name
                if (-not (Stop-ServiceBounded -Name $name)) { $name }
            })
    }
    if ($notStopped.Count -gt 0) {
        Write-Log "Update cache cleanup skipped: $($notStopped -join ', ') did not stop within 30 s. Windows Update may be installing something; run it again later." 'WARN'
    }
    try { if ($notStopped.Count -eq 0) { Clear-FolderContents -Label 'Update cache cleanup' -Path $path } }
    finally {
        foreach ($name in $stopped) {
            try { Start-Service -Name $name -ErrorAction Stop }
            catch { Write-Log "Could not start service $name again. $($_.Exception.Message)" 'WARN' }
        }
    }
}

function Disable-SpectreMeltdownMitigations {
    Set-TweakList $MitigationRegs
    if (-not $Ctx.DryRun) { Write-Log 'Spectre and Meltdown mitigations are switched off. Restart Windows to apply.' 'WARN' }
}

function Get-BcdValue {
    # Value of one element of the current boot entry, or $null when the entry does not set it.
    param([Parameter(Mandatory)][string]$Name)
    $out = Invoke-Native bcdedit.exe @('/enum', '{current}')
    if ($LASTEXITCODE -ne 0) { throw "bcdedit /enum failed: $($out.Trim())" }
    $m = [regex]::Match($out, "(?m)^$([regex]::Escape($Name))\s+(\S+)\s*$")
    if ($m.Success) { return $m.Groups[1].Value }
    return $null
}

function Restore-Dep {
    # Kept for state files from v7.4 and older, whose runs could turn DEP off with the removed DepOff option.
    # The saved value comes from a file, so only values bcdedit accepts for nx are passed on.
    $previous = $script:State.Dep.Previous
    if ($previous -and @('OptIn', 'OptOut', 'AlwaysOn', 'AlwaysOff') -notcontains [string]$previous) { throw "Unexpected saved nx value '$previous', not restoring it." }
    if ($previous) { $out = Invoke-Native bcdedit.exe @('/set', 'nx', $previous) }
    else { $out = Invoke-Native bcdedit.exe @('/deletevalue', 'nx') }
    if ($LASTEXITCODE -ne 0 -and ($previous -or (Get-BcdValue 'nx'))) { throw "bcdedit could not restore nx: $($out.Trim())" }
    Write-Log "Data Execution Prevention restored ($(if ($previous) { $previous } else { 'value removed' })). Restart Windows to apply." 'OK'
}

function Get-TimerSkipReason {
    # docs/AUDIT.md B-03: the timer service stays on by default, but only where it pays. Windows 10 ignores the global
    # flag, so the service would raise the resolution for itself only; on a battery machine the 0.5 ms tick keeps the
    # CPU out of deep idle states all the time. -ForcePowerPlanOnLaptop overrides the battery rule, as for the power plan.
    param([int]$Build, [bool]$HasBattery, [bool]$Force)
    if ($Build -lt 22000) { return "Windows 10 (build $Build) honours timer requests per process only, so a service cannot set the timer for other programs" }
    if ($HasBattery -and -not $Force) { return 'a battery was found, and a 0.5 ms timer held all the time drains it (use -ForcePowerPlanOnLaptop to install it anyway)' }
    return $null
}

function Get-TimerSkipReasonHere {
    return Get-TimerSkipReason -Build ([Environment]::OSVersion.Version.Build) -HasBattery ([bool](Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue)) -Force ([bool]$ForcePowerPlanOnLaptop)
}

function Install-TimerResolutionService {
    $dir = Join-Path $env:ProgramFiles 'FocusedTweaks'
    $exe = Join-Path $dir 'TimerResolution.exe'
    $csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    $skip = Get-TimerSkipReasonHere
    if ($skip) { Write-Log "Timer resolution service skipped: $skip." 'WARN'; return }
    if ($Ctx.Reapply -and (Get-Service -Name $TimerServiceName -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Running' })) { return }
    if (Test-DryRun "build $exe with csc.exe, install and start the service '$TimerServiceName', set GlobalTimerResolutionRequests 1") { return }
    if (-not (Test-Path -LiteralPath $csc)) { throw "csc.exe was not found at $csc (.NET Framework 4 is required)." }
    Set-StateValue -Name 'TimerService' -Value ([pscustomobject]@{ Name = $TimerServiceName; Dir = $dir; Exe = $exe })
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $existing = Get-Service -Name $TimerServiceName -ErrorAction SilentlyContinue
    if ($existing -and $existing.Status -ne 'Stopped') { Stop-Service -Name $TimerServiceName -Force }
    $source = Join-Path $dir 'TimerResolution.cs'
    Set-Content -LiteralPath $source -Value $TimerServiceSource -Encoding ASCII
    try {
        $out = Invoke-Native $csc @('/nologo', '/target:exe', "/out:$exe", '/reference:System.ServiceProcess.dll', $source)
        if ($LASTEXITCODE -ne 0) { throw "csc.exe failed: $($out.Trim())" }
    }
    finally { Remove-Item -LiteralPath $source -Force -ErrorAction SilentlyContinue }
    if (-not $existing) {
        & sc.exe create $TimerServiceName binPath= "`"$exe`"" start= auto DisplayName= 'Set Timer Resolution (FocusedTweaks)' | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "sc.exe create failed ($LASTEXITCODE)." }
    }
    Set-TweakList $TimerGlobalRegs
    Start-Service -Name $TimerServiceName
    Write-Log "Timer resolution service '$TimerServiceName' installed and running ($exe)." 'OK'
}

function Remove-TimerResolutionService {
    # Name and paths are fixed, never read from the saved state file, so a planted state file cannot point this at other files.
    $dir = Join-Path $env:ProgramFiles 'FocusedTweaks'
    $t = [pscustomobject]@{ Name = $TimerServiceName; Dir = $dir; Exe = (Join-Path $dir 'TimerResolution.exe') }
    if (Get-Service -Name $t.Name -ErrorAction SilentlyContinue) {
        Stop-Service -Name $t.Name -Force -ErrorAction SilentlyContinue
        & sc.exe delete $t.Name | Out-Null
        if ($LASTEXITCODE -ne 0) { Write-Log "sc.exe delete returned $LASTEXITCODE for $($t.Name)." 'WARN' }
    }
    Remove-Item -LiteralPath $t.Exe -Force -ErrorAction SilentlyContinue
    if ((Test-Path -LiteralPath $t.Dir) -and -not (Get-ChildItem -LiteralPath $t.Dir -Force)) { Remove-Item -LiteralPath $t.Dir -Force }
    Write-Log 'Timer resolution service removed.' 'OK'
}
#endregion

#region Devices, shutdown, updates, search, time, right click menu ------------------------
function Set-TweakListBatched {
    # For long lists (one entry per device). Values that need TrustedInstaller are written together in a few calls,
    # because each call restarts a service and takes seconds. A dry run prints one summary line, not every value.
    # The journal gets one flushed write per registry key before its values change and one for their results, instead
    # of two per value: device options touch thousands of values.
    param([string]$Label, [object[]]$Tweaks)
    if ($Ctx.Reapply) { $Tweaks = @($Tweaks | Where-Object { -not (Test-RegValueIs -Full (ConvertTo-FullRegPath $_.Path) -Name $_.Name -Value $_.Value -Type $_.Type) }) }
    if ($Tweaks.Count -eq 0) { Write-Log "$Label`: nothing to change on this machine."; return }
    $keys = @($Tweaks | ForEach-Object { $_.Path } | Select-Object -Unique).Count
    if (Test-DryRun "$Label`: set $($Tweaks.Count) value(s) under $keys registry key(s)") { return }
    $denied = [System.Collections.Generic.List[object]]::new()
    $failed = 0
    foreach ($group in @($Tweaks | Group-Object { ConvertTo-FullRegPath $_.Path })) {
        $full = $group.Name
        $events = [System.Collections.Generic.List[object]]::new()
        $pending = [System.Collections.Generic.List[object]]::new()
        foreach ($e in @(Get-MissingKeyEvents -Full $full)) { $events.Add($e) }
        foreach ($t in $group.Group) {
            $change = $null
            foreach ($e in @(New-RegChangeEvents -Full $full -Name $t.Name -After (Format-RegIntent -Value $t.Value -Kind $t.Type) -SkipKeys)) { $events.Add($e); $change = $e }
            $pending.Add([pscustomobject]@{ Full = $full; Tweak = $t; Change = $change })
        }
        Add-JournalEvents $events.ToArray()
        $results = [System.Collections.Generic.List[object]]::new()
        foreach ($p in $pending) {
            try {
                Write-RegRaw -Full $full -Name $p.Tweak.Name -Value $p.Tweak.Value -Kind $p.Tweak.Type
                $r = Complete-RegChange -Change $p.Change -Full $full -Name $p.Tweak.Name -Value $p.Tweak.Value -Kind $p.Tweak.Type -Quiet
                if ($r.Result -ne 'OK') { $failed++ }
                $results.Add($r)
            }
            catch {
                if (Test-AccessDenied $_) { $denied.Add($p); continue }
                $Ctx.Failures++
                Write-Log "Registry write failed: $full\$(Show-RegName $p.Tweak.Name). $($_.Exception.Message)" 'ERROR'
                $results.Add((New-ChangeResult -Change $p.Change -Result 'FAILED' -Now $_.Exception.Message))
            }
        }
        if ($results.Count -gt 0) { Add-JournalEvents $results.ToArray() }
    }
    # About 30 commands keep the encoded command well below the service command line limit.
    for ($i = 0; $i -lt $denied.Count; $i += 30) {
        $chunk = @($denied[$i..([Math]::Min($i + 29, $denied.Count - 1))])
        [void](Invoke-AsTI -PsCommand (($chunk | ForEach-Object { Format-TiRegAdd -Full $_.Full -Name $_.Tweak.Name -Value $_.Tweak.Value -Kind $_.Tweak.Type }) -join '; '))
    }
    if ($denied.Count -gt 0) {
        $results = @(foreach ($p in $denied) { Complete-RegChange -Change $p.Change -Full $p.Full -Name $p.Tweak.Name -Value $p.Tweak.Value -Kind $p.Tweak.Type -Quiet })
        $failed += @($results | Where-Object { $_.Result -ne 'OK' }).Count
        Add-JournalEvents $results
    }
    if ($failed -gt 0) { Write-Log "$Label`: $failed of $($Tweaks.Count) value(s) did not read back as set (MISMATCH in the journal), even as TrustedInstaller." 'WARN' }
    Write-Log "$Label`: $($Tweaks.Count - $failed) value(s) set under $keys registry key(s). They apply after a restart." 'OK'
}

function Get-DeviceParameterKeys {
    # The 'Device Parameters' key of every device instance under the given Enum roots (present or not).
    param([string[]]$Roots, [string]$HardwareLike = '*')
    foreach ($root in $Roots) {
        $rootPath = "HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Enum\$root"
        $rootKey = Open-RegKey -Full $rootPath
        if (-not $rootKey) { continue }
        try {
            foreach ($hw in @($rootKey.GetSubKeyNames() | Where-Object { $_ -like $HardwareLike })) {
                $hwKey = $rootKey.OpenSubKey($hw)
                if (-not $hwKey) { continue }
                try {
                    foreach ($inst in $hwKey.GetSubKeyNames()) {
                        try { $params = $hwKey.OpenSubKey("$inst\Device Parameters") }
                        catch { continue }   # a few instance keys are readable by SYSTEM only, nothing to change there
                        if (-not $params) { continue }
                        [pscustomobject]@{ Path = "$rootPath\$hw\$inst\Device Parameters"; HasWdf = (@($params.GetSubKeyNames()) -contains 'WDF') }
                        $params.Close()
                    }
                }
                finally { $hwKey.Close() }
            }
        }
        finally { $rootKey.Close() }
    }
}

function Get-DeviceTweaks {
    param([switch]$Power, [switch]$Wake)
    foreach ($d in @(Get-DeviceParameterKeys -Roots $DeviceEnumRoots)) {
        if ($Power) {
            foreach ($v in $DevicePowerValues) { New-Tweak $d.Path $v.Name $v.Value $v.Type }
            if ($d.HasWdf) { New-Tweak "$($d.Path)\WDF" 'IdleInWorkingState' 0 'DWord' }
        }
        if ($Wake) { New-Tweak $d.Path 'WaitWakeEnabled' 0 'DWord' }
    }
}

function Get-WriteCacheTweaks {
    # Disks only: Enum\SCSI also lists optical drives, which other scripts change as well.
    foreach ($d in @(Get-DeviceParameterKeys -Roots 'SCSI', 'NVME' -HardwareLike 'Disk*')) { New-Tweak "$($d.Path)\Disk" 'CacheIsPowerProtected' 1 'DWord' }
}

function Set-DevicePowerSaving {
    if ((Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue) -and -not $ForcePowerPlanOnLaptop) {
        Write-Log 'Battery detected, device power saving kept. Use -ForcePowerPlanOnLaptop to override.' 'WARN'
        return
    }
    Set-TweakListBatched -Label 'Device power saving' -Tweaks @(Get-DeviceTweaks -Power)
}

function Get-FeatureUpgradeTweaks {
    # Same policy as upstream: pin the current product and version, so Windows Update offers no newer version.
    $nt = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $version = if ($nt.PSObject.Properties['DisplayVersion']) { [string]$nt.DisplayVersion } elseif ($nt.PSObject.Properties['ReleaseId']) { [string]$nt.ReleaseId } else { '' }
    if (-not $version) { throw 'Could not read the current Windows version (DisplayVersion).' }
    $product = if ([Environment]::OSVersion.Version.Build -ge 22000) { 'Windows 11' } else { 'Windows 10' }
    $wu = 'HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    New-Tweak $wu 'ProductVersion' $product 'String'
    New-Tweak $wu 'TargetReleaseVersion' 1 'DWord'
    New-Tweak $wu 'TargetReleaseVersionInfo' $version 'String'
}

function Set-FeatureUpgradeBlock {
    $tweaks = @(Get-FeatureUpgradeTweaks)
    Set-TweakList $tweaks
    if (-not $Ctx.DryRun) { Write-Log "Windows stays on $($tweaks[0].Value) $($tweaks[2].Value). Remove this before that version reaches end of support." 'WARN' }
}

function Update-TimeService {
    # Makes the time service read its settings again and sync. A failed sync is not fatal: it retries on its own.
    Start-Service -Name W32Time -ErrorAction SilentlyContinue
    $out = Invoke-Native w32tm.exe @('/config', '/update')
    if ($LASTEXITCODE -ne 0) { Write-Log "w32tm /config /update failed: $($out.Trim())" 'WARN'; return }
    $out = Invoke-Native w32tm.exe @('/resync', '/nowait')
    if ($LASTEXITCODE -ne 0) { Write-Log "w32tm /resync failed, Windows will retry on its own: $($out.Trim())" 'WARN' }
}

function Set-TimeServer {
    if ($Ctx.Reapply -and @($TimeServerRegs | Where-Object { -not (Test-RegValueIs -Full (ConvertTo-FullRegPath $_.Path) -Name $_.Name -Value $_.Value -Type $_.Type) }).Count -eq 0) { return }
    Set-TweakList $TimeServerRegs
    if ($Ctx.DryRun) { return }
    Update-TimeService
    Write-Log 'Time is now synced from pool.ntp.org.' 'OK'
}
#endregion

#region NVMe, IPv4, startup review, benchmark ------------------------------------------------
function Set-NvmeNativeDriver {
    # The native NVMe stack ships with Windows 11 24H2 (build 26100). On older builds the overrides do nothing useful.
    if ([Environment]::OSVersion.Version.Build -lt 26100) { Write-Log 'Native NVMe driver needs Windows 11 24H2 (build 26100) or later, skipped.' 'WARN'; return }
    Set-TweakList $NvmeRegs
    if (-not $Ctx.DryRun) { Write-Log 'Native NVMe driver switched on. It takes effect after a restart; -Revert switches it off again.' 'WARN' }
}

function Set-IPv4Only {
    # Only IPv6 is unbound. Other scripts also unbind file sharing, the SMB client and QoS, which breaks network shares.
    $bindings = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object {
            Get-NetAdapterBinding -Name $_.Name -ComponentID 'ms_tcpip6' -ErrorAction SilentlyContinue
        } | Where-Object { $_.Enabled })
    if ($bindings.Count -eq 0) { Write-Log 'IPv4 only: IPv6 is already off on every physical adapter.'; return }
    foreach ($b in $bindings) {
        if (Test-DryRun "turn off IPv6 on adapter '$($b.Name)' (the connection drops for a moment)") { continue }
        if (-not (Test-RecordedFirst $script:State.NetBindings { param($e) $e.Name -eq $b.Name })) {
            Add-StateRecord -Section 'NetBindings' -Item ([pscustomobject]@{ Name = $b.Name; ComponentId = 'ms_tcpip6' })
        }
        Disable-NetAdapterBinding -Name $b.Name -ComponentID 'ms_tcpip6' -ErrorAction Stop
        Write-Log "IPv6 turned off on '$($b.Name)'." 'OK'
    }
}

function Restore-NetBindings {
    foreach ($b in $script:State.NetBindings) {
        if ($b.ComponentId -ne 'ms_tcpip6') { Write-Log "Unexpected saved binding '$($b.ComponentId)', not restoring it." 'WARN'; continue }
        try { Enable-NetAdapterBinding -Name $b.Name -ComponentID 'ms_tcpip6' -ErrorAction Stop; Write-Log "IPv6 turned back on for '$($b.Name)'." 'OK' }
        catch { Write-Log "Could not turn IPv6 back on for '$($b.Name)' (adapter renamed or removed?). $($_.Exception.Message)" 'WARN' }
    }
}

function Show-StartupReview {
    # Lists what starts with Windows, for a person to review. Changes nothing (RunKeys is the option that clears).
    $rows = [System.Collections.Generic.List[object]]::new()
    $runKeys = 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce',
    'HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce',
    'HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'HKEY_CURRENT_USER\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
    foreach ($k in $runKeys) {
        $key = Open-RegKey -Full $k
        if (-not $key) { continue }
        try { foreach ($n in $key.GetValueNames()) { $rows.Add([pscustomobject]@{ Kind = 'Run key'; Name = $n; Command = [string]$key.GetValue($n); Where = $k }) } }
        finally { $key.Close() }
    }
    foreach ($dir in @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))) {
        foreach ($f in @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' })) {
            $rows.Add([pscustomobject]@{ Kind = 'Startup folder'; Name = $f.Name; Command = $f.FullName; Where = $dir })
        }
    }
    foreach ($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.State -ne 'Disabled' -and $_.TaskPath -notlike '\Microsoft\*' })) {
        $triggers = @($t.Triggers | ForEach-Object { $_.CimClass.CimClassName })
        if (-not ($triggers -match 'Logon|Boot')) { continue }
        $rows.Add([pscustomobject]@{ Kind = 'Task'; Name = "$($t.TaskPath)$($t.TaskName)"; Command = (@($t.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)".Trim() }) -join '; '); Where = ($triggers -join ', ') })
    }
    foreach ($s in @(Get-CimInstance -ClassName Win32_Service -Filter "StartMode = 'Auto'" -ErrorAction SilentlyContinue)) {
        $exe = ([string]$s.PathName) -replace '^"([^"]+)".*$', '$1' -replace '^(\S+\.exe).*$', '$1'
        $company = ''
        try { $company = [string](Get-Item -LiteralPath $exe -ErrorAction Stop).VersionInfo.CompanyName } catch { $company = '' }   # driver paths and svchost groups have no readable file here
        if ($company -match 'Microsoft') { continue }
        $rows.Add([pscustomobject]@{ Kind = 'Service'; Name = "$($s.Name) ($($s.DisplayName))"; Command = $s.PathName; Where = $(if ($company) { $company } else { 'unknown publisher' }) })
    }
    $file = Join-Path $StateDir ('startup-review-{0:yyyyMMdd-HHmmss}.txt' -f (Get-Date))
    $text = ($rows | Sort-Object Kind, Name | Format-Table Kind, Name, Command, Where -AutoSize -Wrap | Out-String -Width 220)
    Set-Content -LiteralPath $file -Value $text -Encoding UTF8
    if (-not $Json) { Write-Host $text }
    Write-Log "Startup review: $($rows.Count) entr(ies), nothing was changed. Saved to $file. Autoruns (installed by ToolPackages) shows more detail."
}

#endregion

#region Health check ---------------------------------------------------------------------
$script:Health = @{ PASS = 0; WARN = 0; FAIL = 0; INFO = 0 }
$script:HealthItems = [System.Collections.Generic.List[object]]::new()

function Write-Health {
    param([ValidateSet('PASS', 'WARN', 'FAIL', 'INFO')][string]$Status, [string]$Area, [string]$Message)
    $script:Health[$Status]++
    $script:HealthItems.Add([pscustomobject]@{ Status = $Status; Area = $Area; Message = $Message })
    $colour = switch ($Status) { 'PASS' { 'Green' } 'WARN' { 'Yellow' } 'FAIL' { 'Red' } default { 'Gray' } }
    $line = '{0:HH:mm:ss} [{1}] {2,-9} {3}' -f (Get-Date), $Status, $Area, $Message
    if (-not $Json) { Write-Host $line -ForegroundColor $colour }
    Add-Content -Path $LogFile -Value $line
}

# Runtime state (running services, memory compression) lags behind the registry until a restart.
function Get-RuntimeStatus { if ($Ctx.SoftRuntime) { return 'INFO' } return 'FAIL' }

function Invoke-HealthArea {
    param([string]$Name, [scriptblock]$Check)
    try { Invoke-Timed -Name "Health: $Name" -Block $Check }
    catch { Write-Health 'WARN' $Name "This check could not run: $($_.Exception.Message)" }
}

function Get-ServiceStartNow {
    param([string]$Name)
    $s = Get-RegSnapshot -Full "HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\$Name" -Name 'Start'
    if ($s.Existed) { return [int]$s.Value }
    return $null
}

function Test-RegMatchesOp {
    param($Snap, $Op)
    if (-not $Snap.Existed) { return $false }
    if ($Op.Type -eq 'None') { return $Snap.Kind -eq 'None' }
    if ($Snap.Kind -ne $Op.Type) { return $false }
    $expected = ConvertTo-StoredValue -Value $Op.Value -Kind $Op.Type
    return ((@($Snap.Value) -join ',') -ieq (@($expected) -join ','))
}

function Format-RegValueShort {
    param($Snap)
    if (-not $Snap.Existed) { return '<missing>' }
    if ($Snap.Kind -eq 'Binary') { return '<binary>' }
    return [string]$Snap.Value
}

function Test-ServiceStartChanged {
    # True when this script recorded a different original Start value, so it was the one that disabled the service.
    param([string]$Name)
    $path = "HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\$Name"
    return Test-RecordedFirst $script:State.Registry { param($e) $e.Path -ieq $path -and $e.Name -eq 'Start' -and $e.Existed -and [int]$e.Value -ne 4 }
}

function Test-HealthServices {
    foreach ($g in $ServiceGroups.Keys) {
        $present = 0; $wrong = @(); $native = @(); $deleted = 0
        foreach ($name in $ServiceGroups[$g]) {
            $start = Get-ServiceStartNow $name
            if ($null -eq $start) {
                if ($Opt[$g] -and (Test-ServiceKeyDeletedByRun $name)) { $deleted++ }
                continue
            }
            $present++
            if ($Opt[$g] -eq ($start -eq 4)) { continue }
            # A service that is disabled although the option is off only counts when this script disabled it.
            # Some (RemoteRegistry, shpamsvc) are disabled by Windows itself.
            if ($Opt[$g] -or (Test-ServiceStartChanged $name)) { $wrong += $name } else { $native += $name }
        }
        if ($present -eq 0 -and $deleted -eq 0) { continue }
        if ($Opt[$g]) {
            $how = "all $present service(s) are disabled."
            if ($deleted -gt 0) { $how = "$deleted service(s) deleted, $present disabled." }
            if ($wrong.Count -eq 0) { Write-Health 'PASS' 'Services' "$g`: $how" }
            else { Write-Health 'WARN' 'Services' "$g`: still enabled: $($wrong -join ', '). Protected services may need a restart." }
        }
        elseif ($wrong.Count -eq 0) {
            if ($present -gt $native.Count) { Write-Health 'PASS' 'Services' "$g`: $($present - $native.Count) service(s) kept, as you asked." }
            if ($native.Count -gt 0) { Write-Health 'INFO' 'Services' "$g`: $($native -join ', ') disabled by Windows itself or an earlier tool, not by this script, so they are left alone." }
        }
        else { Write-Health 'FAIL' 'Services' "$g`: disabled although you asked to keep them: $($wrong -join ', ')." }
    }
    if ($Opt['VendorServices']) {
        $wrongVendor = @()
        $seenVendor = 0
        foreach ($pair in @(@($VendorServicesDisable, 4), @($VendorServicesManual, 3))) {
            foreach ($name in $pair[0]) {
                $start = Get-ServiceStartNow $name
                if ($null -eq $start) { continue }
                $seenVendor++
                if ($start -ne $pair[1]) { $wrongVendor += $name }
            }
        }
        if ($seenVendor -eq 0) { Write-Health 'INFO' 'Services' 'VendorServices: none of its Lenovo and Intel services is installed.' }
        elseif ($wrongVendor.Count -eq 0) { Write-Health 'PASS' 'Services' "VendorServices: all $seenVendor installed vendor service(s) are set as intended." }
        else { Write-Health 'WARN' 'Services' "VendorServices: not as intended: $($wrongVendor -join ', '). A vendor update may have reset them; -Reapply sets them again." }
    }
    $core = @('BITS', 'CryptSvc', 'Winmgmt', 'StorSvc', 'AppXSvc', 'ClipSVC', 'InstallService', 'LicenseManager', 'BFE', 'mpssvc', 'Dnscache', 'NlaSvc', 'wuauserv', 'UsoSvc', 'WaaSMedicSvc')
    if ($Defender -ne 'Disable') { $core += 'WinDefend' }
    $disabledCore = @($core | Where-Object { (Get-ServiceStartNow $_) -eq 4 })
    # Only a service this script disabled is a failure of the run. One that was disabled before it (the Windows 11 ARM
    # runner image ships StorSvc disabled, 13 Nov 2026) is reported, but the run did not cause it.
    $byRun = @($disabledCore | Where-Object { $n = $_; @($script:State.Registry | Where-Object { $_.Path -like "*\Services\$n" -and $_.Name -eq 'Start' }).Count -gt 0 })
    $before = @($disabledCore | Where-Object { $byRun -notcontains $_ })
    if ($disabledCore.Count -eq 0) { Write-Health 'PASS' 'Services' 'Store, Windows Update, BITS, Delivery Optimization path and firewall services are not disabled.' }
    if ($byRun.Count -gt 0) { Write-Health 'FAIL' 'Services' "Core services are disabled: $($byRun -join ', '). Store installs or updates may fail." }
    if ($before.Count -gt 0) { Write-Health 'WARN' 'Services' "Core services were already disabled before FocusedTweaks ran (it did not change them): $($before -join ', '). Store installs or updates may fail; set them back to Manual if that matters." }
}

function Test-HealthTools {
    # The tool bundle is best effort, so a missing tool is a warning. winget runs through cmd.exe: its stderr output would
    # stop the check under Windows PowerShell 5.1.
    if (-not $Opt['ToolPackages']) { return }
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { Write-Health 'INFO' 'Tools' 'winget is not available in this session, so the tool packages were not checked.'; return }
    foreach ($id in $ToolPackageIds) {
        $null = & cmd.exe /d /c "winget.exe list --id $id --exact --accept-source-agreements >nul 2>&1"
        if ($LASTEXITCODE -eq 0) { Write-Health 'PASS' 'Tools' "$id is installed." }
        else { Write-Health 'WARN' 'Tools' "$id is not installed (winget list exit code $LASTEXITCODE). Its download link may be broken; try: winget install $id" }
    }
}

function Test-HealthPackages {
    # Same winget call as Test-HealthTools. Profile Inspector is only installed on a PC with an NVIDIA GPU.
    if (-not $Opt['Packages']) { return }
    if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) { Write-Health 'INFO' 'Packages' 'winget is not available in this session, so the packages were not checked.'; return }
    $nvidia = Test-NvidiaGpu
    foreach ($id in $PackageIds) {
        if ($NvidiaOnlyPackages -contains $id -and -not $nvidia) { continue }
        $null = & cmd.exe /d /c "winget.exe list --id $id --exact --accept-source-agreements >nul 2>&1"
        if ($LASTEXITCODE -eq 0) { Write-Health 'PASS' 'Packages' "$id is installed." }
        else { Write-Health 'WARN' 'Packages' "$id is not installed (winget list exit code $LASTEXITCODE). Try: winget install $id" }
    }
}

function Test-HealthNvidiaTelemetry {
    # The strip runs only after a driver install by this script, so what is left is a note, not a warning.
    if (-not $Opt['NvidiaTelemetryStrip']) { return }
    if (-not (Test-NvidiaGpu)) { return }
    $store = Join-Path $env:windir 'System32\DriverStore\FileRepository'
    $dlls = @(Get-ChildItem -Path (Join-Path $store 'nv*') -Directory -ErrorAction SilentlyContinue | ForEach-Object { Join-Path $_.FullName 'NvTelemetry64.dll' } | Where-Object { Test-Path -LiteralPath $_ })
    $tasks = @(foreach ($pattern in '*NvDriverUpdateCheckDaily*', '*NVIDIA GeForce Experience SelfUpdate*', '*NvProfileUpdaterDaily*', '*NvProfileUpdaterOnLogon*', '*NvTmRep_CrashReport*') {
            Get-ScheduledTask -TaskName $pattern -ErrorAction SilentlyContinue | Where-Object { $_.State -ne 'Disabled' }
        })
    if ($dlls.Count -eq 0 -and $tasks.Count -eq 0) { Write-Health 'PASS' 'Nvidia' 'NvTelemetry64.dll is gone and the NVIDIA update and telemetry tasks are disabled.'; return }
    Write-Health 'INFO' 'Nvidia' "NVIDIA telemetry is still present ($($dlls.Count) NvTelemetry64.dll, $($tasks.Count) enabled task(s)). It is removed after a driver install by this script (-NvidiaDownload or -NvidiaInstaller); a driver update puts it back."
}

function Test-HealthMaintenance {
    if ($Opt['ReapplyTask']) {
        $task = Get-ScheduledTask -TaskPath $ReapplyTaskPath -TaskName $ReapplyTaskName -ErrorAction SilentlyContinue
        $copy = Test-Path -LiteralPath (Join-Path $StateDir 'FocusedTweaks.ps1')
        if ($task -and $copy) { Write-Health 'PASS' 'Maintenance' "$ReapplyTaskPath$ReapplyTaskName is registered and its script copy is in the state folder." }
        else { Write-Health 'WARN' 'Maintenance' "The reapply task or its script copy is missing (task $([bool]$task), copy $copy). Run the script again with -Enable ReapplyTask." }
    }
    if ($Opt['ReservedStorageOff']) {
        $state = Get-ReservedStorageState
        if ($state -eq 'Disabled') { Write-Health 'PASS' 'Maintenance' 'Reserved storage is off.' }
        elseif ($state -eq 'Enabled') { Write-Health $(if ($Ctx.SoftRuntime) { 'INFO' } else { 'WARN' }) 'Maintenance' 'Reserved storage is still on (Windows may apply the change after a restart, or servicing was busy during the run).' }
        else { Write-Health 'INFO' 'Maintenance' 'DISM could not report the reserved storage state, so it was not checked.' }
    }
}

function Test-DisabledServiceEvent {
    # A service this run disabled logs 7023 or 7034 while it goes down: that is the change taking effect, not a fault.
    param([string]$Message, [string[]]$DisabledNames = @())
    $m = [regex]::Match($Message, '^The (.+) service terminated')
    if (-not $m.Success) { return $false }
    return @($DisabledNames) -contains $m.Groups[1].Value
}

function Test-HealthApps {
    $installed = @(Get-AppxPackage -AllUsers | ForEach-Object { $_.Name })
    $expect = [ordered]@{
        'Microsoft Store'      = 'Microsoft.WindowsStore'
        'Xbox app'             = 'Microsoft.GamingApp'
        'Xbox identity'        = 'Microsoft.XboxIdentityProvider'
        'Gaming services'      = 'Microsoft.GamingServices'
        'Photos'               = 'Microsoft.Windows.Photos'
        'Paint'                = 'Microsoft.Paint'
        'App Installer/winget' = 'Microsoft.DesktopAppInstaller'
    }
    foreach ($k in $expect.Keys) {
        if ($installed -contains $expect[$k]) { Write-Health 'PASS' 'Apps' "$k is installed." }
        else { Write-Health 'WARN' 'Apps' "$k not found. Ignore this if it was never on the image, otherwise reinstall it from the Store." }
    }
    $edge = Get-EdgeState
    $removedByRun = @($script:State.Removed) -contains 'Microsoft.Edge'
    if ($Opt['RemoveEdge']) {
        if (-not $edge.Installed) { Write-Health 'PASS' 'Apps' 'Microsoft Edge is removed.' }
        elseif ($removedByRun) { Write-Health 'WARN' 'Apps' 'Microsoft Edge is installed again (a Windows update brings it back). -Reapply removes it again.' }
        else { Write-Health 'INFO' 'Apps' 'Microsoft Edge was kept; the run log says why (region outside the EEA, or it is the default browser).' }
    }
    elseif ($edge.Installed) { Write-Health 'PASS' 'Apps' 'Microsoft Edge is installed.' }
    else { Write-Health 'WARN' 'Apps' 'Microsoft Edge was not found.' }
    if ($edge.WebView2) { Write-Health 'PASS' 'Apps' 'The WebView2 runtime is installed (apps that show web content need it).' }
    else { Write-Health 'WARN' 'Apps' 'The WebView2 runtime was not found. Apps such as Teams, widgets and many installers need it: winget install Microsoft.EdgeWebView2Runtime.' }
    if ($Opt['Debloat'] -and $script:State.Removed.Count -gt 0) {
        $back = @($script:State.Removed | Sort-Object -Unique | Where-Object { $installed -contains $_ })
        if ($back.Count -eq 0) { Write-Health 'PASS' 'Apps' "Debloat holds: $(@($script:State.Removed | Sort-Object -Unique).Count) removed app(s) are gone." }
        else { Write-Health 'WARN' 'Apps' "Removed apps came back: $($back -join ', '). A feature update can reinstall them." }
    }
}

function Test-HealthTweakTable {
    param([string]$Label, [object[]]$Tweaks)
    $bad = @(); $stuck = @()
    foreach ($t in $Tweaks) {
        $full = ConvertTo-FullRegPath $t.Path
        $snap = Get-RegSnapshot -Full $full -Name $t.Name
        if (-not (Test-RegMatchesOp -Snap $snap -Op ([pscustomobject]@{ Type = $t.Type; Value = $t.Value }))) {
            $text = '{0}\{1} is {2}, expected {3}' -f $full, $t.Name, (Format-RegValueShort $snap), $t.Value
            if ($KnownStuckValues -contains "$full|$($t.Name)") { $stuck += $text } else { $bad += $text }
        }
    }
    foreach ($s in $stuck) { Write-Health 'INFO' 'Registry' "$Label`: $s. Windows protects this value, even from TrustedInstaller." }
    if ($bad.Count -eq 0) { Write-Health 'PASS' 'Registry' "$Label`: $($Tweaks.Count - $stuck.Count) of $($Tweaks.Count) value(s) match, none unexpected." }
    else {
        Write-Health 'WARN' 'Registry' "$Label`: $($bad.Count) of $($Tweaks.Count) differ. First: $($bad[0])"
        foreach ($b in $bad) { Add-Content -Path $LogFile -Value "          differs: $b" }
    }
}

function Get-LaterOverrideKeys {
    # Upstream sets some values twice (for example telemetry level 1 in RegTweaks, then 0 in its telemetry block).
    # The later step wins, so the earlier one is not judged against its own value.
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $tables = @()
    if ($Opt['TelemetryPolicy']) { $tables += $TelemetryRegs }
    if ($Opt['Registry']) { $tables += $LastAccessRegs }
    if ($Opt['BiometricsPolicy']) { $tables += $BiometricsRegs }
    if ($Opt['DriverExclusion']) { $tables += $DriverExclusionRegs }
    if ($Opt['SecurityUpdatesOnly']) { $tables += $SecurityUpdatesRegs }
    if ($Opt['PauseUpdates']) { $tables += $PauseRegs; $tables += $NoAutoUpdateRegs }
    foreach ($t in $tables) { [void]$set.Add((ConvertTo-FullRegPath $t.Path) + '|' + $t.Name) }
    if ($Opt['MouseAccel']) {
        foreach ($p in 'HKEY_CURRENT_USER\Control Panel\Mouse', 'HKEY_USERS\.DEFAULT\Control Panel\Mouse') {
            foreach ($n in 'MouseSensitivity', 'MouseSpeed', 'MouseThreshold1', 'MouseThreshold2', 'SmoothMouseXCurve', 'SmoothMouseYCurve') { [void]$set.Add("$p|$n") }
        }
        foreach ($n in 'Win8DpiScaling', 'LogPixels', 'EnablePerProcessSystemDPI') { [void]$set.Add("HKEY_CURRENT_USER\Control Panel\Desktop|$n") }
    }
    return , $set
}

function Test-HealthRegistry {
    $ops = ConvertFrom-RegText -Text $UpstreamRegText
    $later = Get-LaterOverrideKeys
    $checked = 0; $overridden = 0; $bad = [System.Collections.Generic.List[string]]::new(); $runEntries = 0
    $gated = Get-GatedRegOptions
    foreach ($g in $gated.Keys) { Write-Health 'INFO' 'Registry' "$g is not applied on this PC: $($gated[$g])." }
    foreach ($op in $ops) {
        $optName = Get-RegOpOption $op
        if (-not $Opt[$optName]) { continue }
        if ($gated.ContainsKey($optName)) { continue }
        if (Test-NameMatch $op.Group $SkipRegGroup) { continue }
        $full = ConvertTo-FullRegPath $op.Path
        if ($op.Action -ne 'DeleteKey' -and $later.Contains("$full|$($op.Name)")) { $overridden++; continue }
        $checked++
        switch ($op.Action) {
            'Set' {
                $snap = Get-RegSnapshot -Full $full -Name $op.Name
                if (-not (Test-RegMatchesOp -Snap $snap -Op $op)) {
                    if (Test-WindowsRewritten -Path $full -Name $op.Name) {
                        Write-Health 'INFO' 'Registry' "$full\$(Show-RegName $op.Name) is $(Format-RegValueShort $snap): Windows resets this value itself."
                    }
                    else { $bad.Add(('[{0}] {1}\{2} is {3}' -f $op.Group, $full, (Show-RegName $op.Name), (Format-RegValueShort $snap))) }
                }
            }
            'DeleteValue' {
                if ((Get-RegSnapshot -Full $full -Name $op.Name).Existed) { $bad.Add("[$($op.Group)] $full\$($op.Name) is still present") }
            }
            'DeleteKey' {
                $k = Open-RegKey -Full $full
                if ($k) {
                    # For the Run keys only the entries RunKeys would remove count; kept ones are meant to be there.
                    $n = @($k.GetValueNames() | Where-Object { $_ -and -not (Test-StartupKept $_) }).Count
                    $k.Close()
                    if ($optName -eq 'RunKeys') { $runEntries += $n } else { $bad.Add("[$($op.Group)] $full still exists") }
                }
            }
        }
    }
    if ($bad.Count -eq 0) { Write-Health 'PASS' 'Registry' "Upstream registry import: all $checked item(s) match." }
    else {
        Write-Health 'WARN' 'Registry' "Upstream registry import: $($checked - $bad.Count) of $checked match, $($bad.Count) differ (protected keys, other user profiles, or Windows rewrote them). First: $($bad[0])"
        foreach ($b in $bad) { Add-Content -Path $LogFile -Value "          differs: $b" }
    }
    if ($overridden -gt 0) { Write-Health 'INFO' 'Registry' "$overridden upstream registry item(s) are set again by a later step (telemetry, update or mouse options) and are verified there." }
    if ($Opt['RunKeys']) {
        if ($runEntries -eq 0) { Write-Health 'PASS' 'Registry' 'Startup Run keys hold only the entries you keep.' }
        else { Write-Health 'INFO' 'Registry' "$runEntries startup entr(ies) were added to the Run keys since the cleanup. This is expected after installing software." }
    }
    if ($Opt['TelemetryPolicy']) { Test-HealthTweakTable -Label 'Telemetry policy' -Tweaks $TelemetryRegs }
    if ($Opt['Registry']) { Test-HealthTweakTable -Label 'Last access time off' -Tweaks $LastAccessRegs }
    if ($Opt['BiometricsPolicy']) { Test-HealthTweakTable -Label 'Biometrics policy' -Tweaks $BiometricsRegs }
    if ($Opt['DriverExclusion']) { Test-HealthTweakTable -Label 'Driver exclusion' -Tweaks $DriverExclusionRegs }
    if ($Opt['SecurityUpdatesOnly'] -and -not $Opt['PauseUpdates']) { Test-HealthTweakTable -Label 'Update deferral' -Tweaks $SecurityUpdatesRegs }
    if ($Opt['PauseUpdates']) {
        $deferDays = [Math]::Min($PauseDays, 365)
        $effective = foreach ($t in $PauseRegs) {
            $v = $t.Value
            if ($t.Name -in 'DeferFeatureUpdatesPeriodInDays', 'DeferQualityUpdatesPeriodInDays') { $v = $deferDays }
            New-Tweak $t.Path $t.Name $v $t.Type
        }
        Test-HealthTweakTable -Label 'Update pause policy' -Tweaks @($effective)
        $expiry = Get-PauseExpiry
        if ($expiry -and $expiry -le [DateTime]::UtcNow) {
            $na = Get-RegSnapshot -Full 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -Name 'NoAutoUpdate'
            if ($na.Existed -and [int]$na.Value -eq 1) { Write-Health 'WARN' 'Updates' "The update pause ended on $($expiry.ToLocalTime().ToString('yyyy-MM-dd')), but automatic update checks are still off (NoAutoUpdate). -Revert -Only PauseUpdates turns them back on." }
            else { Write-Health 'INFO' 'Updates' "The update pause ended on $($expiry.ToLocalTime().ToString('yyyy-MM-dd')); automatic updates are back on." }
        }
        else {
            Test-HealthTweakTable -Label 'Automatic update checks off' -Tweaks $NoAutoUpdateRegs
            if ($script:State.PauseEndTask -and -not (Get-ScheduledTask -TaskPath $PauseEndTaskPath -TaskName $PauseEndTaskName -ErrorAction SilentlyContinue)) {
                Write-Health 'WARN' 'Updates' 'The task that turns automatic update checks back on when the pause ends is missing, so they would stay off. -Reapply schedules it again.'
            }
        }
    }
    if ($Opt['DefenderQuiet']) { Test-HealthTweakTable -Label 'Quiet Defender policy' -Tweaks $DefenderQuietRegs }
    if ($Opt['SpectreMeltdownOff']) { Test-HealthTweakTable -Label 'Spectre and Meltdown mitigations off' -Tweaks $MitigationRegs }
    if ($Opt['TimerResolution'] -and -not (Get-TimerSkipReasonHere)) { Test-HealthTweakTable -Label 'Global timer resolution requests' -Tweaks $TimerGlobalRegs }
    if ($Opt['NetAdapterPower'] -or $Opt['NetAdapterEee']) {
        $keywords = @(); if ($Opt['NetAdapterPower']) { $keywords += $NetPowerKeywords }; if ($Opt['NetAdapterEee']) { $keywords += $NetEeeKeywords }
        $net = @(Get-NetAdapterTweaks -Keywords $keywords -AllowOff:([bool]$Opt['NetAdapterPower']))
        if ($net.Count -gt 0) { Test-HealthTweakTable -Label 'Network adapter power settings' -Tweaks $net }
        else { Write-Health 'INFO' 'Registry' 'No physical network adapter keys were found, so the adapter power settings could not be checked.' }
    }
    # Device lists change when hardware is added, so only the values the run itself recorded are checked.
    $recorded = { param($list) @($list | Where-Object { $script:RecordedReg.Contains("$(ConvertTo-FullRegPath $_.Path)|$($_.Name)") }) }
    if ($Opt['DevicePowerSaving']) {
        $dev = @(& $recorded @(Get-DeviceTweaks -Power))
        if ($dev.Count -gt 0) { Test-HealthTweakTable -Label 'Device power saving' -Tweaks $dev }
        else { Write-Health 'INFO' 'Registry' 'Device power saving: no recorded values (skipped on battery, or not run yet).' }
    }
    if ($Opt['DeviceWakeOff']) {
        $wake = @(& $recorded @(Get-DeviceTweaks -Wake))
        if ($wake.Count -gt 0) { Test-HealthTweakTable -Label 'Device wake' -Tweaks $wake }
    }
    if ($Opt['WriteCacheFlushOff']) {
        $cache = @(& $recorded @(Get-WriteCacheTweaks))
        if ($cache.Count -gt 0) { Test-HealthTweakTable -Label 'Write cache buffer flushing off' -Tweaks $cache }
    }
    if ($Opt['MpoOff']) { Test-HealthTweakTable -Label 'Multiplane overlay off' -Tweaks $MpoRegs }
    if ($Opt['FastShutdown']) { Test-HealthTweakTable -Label 'Faster shutdown' -Tweaks $FastShutdownRegs }
    if ($Opt['BlockFeatureUpgrades']) { Test-HealthTweakTable -Label 'Feature upgrade block' -Tweaks @(Get-FeatureUpgradeTweaks) }
    if ($Opt['TimeServerPool']) {
        Test-HealthTweakTable -Label 'Time server' -Tweaks $TimeServerRegs
        # Without this task the time service is never started on a PC outside a domain, so the server setting is moot.
        if (Get-ScheduledTask -TaskPath $TimeSyncTask.Path -TaskName $TimeSyncTask.Name -ErrorAction SilentlyContinue) {
            Write-Health 'PASS' 'System' 'Time sync task is present, so the clock is kept in sync.'
        }
        else { Write-Health 'WARN' 'System' "Time sync task $($TimeSyncTask.Path)$($TimeSyncTask.Name) is missing, so the clock is not synced. Restore it from the task backups or with -Revert." }
    }
    if ($Opt['MenuKillNotResponding']) { Test-HealthTweakTable -Label 'Kill not responding menu' -Tweaks $MenuKillRegs }
    if ($Opt['MenuRestartExplorer']) { Test-HealthTweakTable -Label 'Restart Explorer menu' -Tweaks $MenuRestartExplorerRegs }
    if ($Opt['MenuTakeOwnership']) { Test-HealthTweakTable -Label 'Take ownership menu' -Tweaks $MenuTakeOwnershipRegs }
    if ($Opt['MenuRunAsAdmin']) { Test-HealthTweakTable -Label 'Run as administrator menu' -Tweaks $MenuRunAsAdminRegs }
    foreach ($m in $MenuBlocks.Keys) { if ($Opt[$m]) { Test-HealthTweakTable -Label "Right click menu ($m)" -Tweaks $MenuBlocks[$m] } }
    if ($Opt['LockScreenOff']) { Test-HealthTweakTable -Label 'Lock screen off' -Tweaks $LockScreenRegs }
    if ($Opt['ShellComfort']) { Test-HealthTweakTable -Label 'Shell comforts' -Tweaks $ShellComfortRegs }
    if ($Opt['CrossDeviceResumeOff']) {
        Test-HealthTweakTable -Label 'Cross-device resume off' -Tweaks $CrossDeviceResumeRegs
        if (Get-Process -Name CrossDeviceResume -ErrorAction SilentlyContinue) { Write-Health 'INFO' 'Registry' 'CrossDeviceResume.exe is still running. It stops after the next sign in; a Windows update can also bring it back.' }
    }
    if ($Opt['SvcHostGrouping']) { Test-HealthTweakTable -Label 'Service process grouping' -Tweaks $SvcHostGroupingRegs }
    if ($Opt['Short8dot3Off']) { Test-HealthTweakTable -Label '8.3 short names off' -Tweaks $Short8dot3Regs }
    if ($Opt['TcpLatency']) {
        $tcp = @(Get-TcpLatencyTweaks)
        if ($tcp.Count -gt 0) { Test-HealthTweakTable -Label 'TCP latency' -Tweaks $tcp }
        else { Write-Health 'INFO' 'Registry' 'TCP latency: no physical network adapter with a TCP/IP interface key to check.' }
    }
    if ($Opt['EdgeBackground']) { Test-HealthTweakTable -Label 'Edge in the background off' -Tweaks $EdgeBackgroundRegs }
    if ($Opt['WindowsAIOff']) { Test-HealthTweakTable -Label 'Copilot and Windows AI off' -Tweaks $WindowsAIRegs }
    if ($Opt['TelemetryExtra']) { Test-HealthTweakTable -Label 'More telemetry off' -Tweaks $TelemetryExtraRegs }
    if ($Opt['BrowserPolicies']) { Test-HealthTweakTable -Label 'Browser ads, telemetry and AI off' -Tweaks $BrowserPolicyRegs }
    if ($Opt['StartupDelayOff']) { Test-HealthTweakTable -Label 'Startup delay off' -Tweaks $StartupDelayRegs }
    if ($Opt['Debloat']) { Test-HealthTweakTable -Label 'Removed apps blocked from coming back' -Tweaks $DebloatRegs }
    if ($Opt['MouseFullRateBackground']) { Test-HealthTweakTable -Label 'Mouse full rate in the background' -Tweaks $MouseFullRateRegs }
    if ($Opt['NoDeviceEncryption']) { Test-HealthTweakTable -Label 'Automatic device encryption off' -Tweaks $NoDeviceEncryptionRegs }
    if ($Opt['UpdateNoReboot']) { Test-HealthTweakTable -Label 'No update restarts or early features' -Tweaks $UpdateNoRebootRegs }
    if ($Opt['StandbyNetworkOff']) { Test-HealthTweakTable -Label 'Network in standby off' -Tweaks $StandbyNetworkRegs }
    if ($Opt['NvmeNativeDriver']) { Test-HealthTweakTable -Label 'Native NVMe driver' -Tweaks $NvmeRegs }
}

function Test-HealthHosts {
    $text = [IO.File]::ReadAllText($HostsPath)
    $expected = @()
    if ($Opt['TelemetryHosts']) { $expected += , @('telemetry', $TelemetryDomains) }
    if ($Opt['RazerAsusHosts']) { $expected += , @('razer-asus', @($RazerDomains + $AsusDomains)) }
    foreach ($e in $expected) {
        $n = [regex]::Escape($e[0])
        $m = [regex]::Match($text, "(?ms)^# FocusedTweaks BEGIN $n\r?\n(.*?)^# FocusedTweaks END $n")
        if (-not $m.Success) { Write-Health 'FAIL' 'Hosts' "Block '$($e[0])' is missing from the hosts file (security software may have reverted it)."; continue }
        $count = ([regex]::Matches($m.Groups[1].Value, '(?m)^0\.0\.0\.0 ')).Count
        if ($count -eq @($e[1]).Count) { Write-Health 'PASS' 'Hosts' "Block '$($e[0])' is present with $count entries." }
        else { Write-Health 'WARN' 'Hosts' "Block '$($e[0])' has $count entries, expected $(@($e[1]).Count)." }
    }
    $blockedAddr = '0.0.0.0', '127.0.0.1', '::', '::1'
    $resolve = {
        param($h)
        try { @([System.Net.Dns]::GetHostAddresses($h) | ForEach-Object { $_.ToString() }) } catch { @() }
    }
    if ($Opt['TelemetryHosts']) {
        $answer = @(& $resolve $TelemetryDomains[0])
        if ($answer.Count -gt 0 -and @($answer | Where-Object { $blockedAddr -notcontains $_ }).Count -eq 0) { Write-Health 'PASS' 'Hosts' "$($TelemetryDomains[0]) resolves to $($answer[0]), so the block is in effect." }
        elseif ($answer.Count -gt 0) { Write-Health 'WARN' 'Hosts' "$($TelemetryDomains[0]) still resolves to $($answer[0]). The DNS cache, a VPN or secure DNS may bypass the hosts file." }
    }
    $must = 'login.live.com', 'www.microsoft.com', 'displaycatalog.mp.microsoft.com', 'licensing.mp.microsoft.com', 'user.auth.xboxlive.com'
    $blocked = @(); $silent = 0
    foreach ($h in $must) {
        $a = @(& $resolve $h)
        if ($a.Count -eq 0) { $silent++ }
        elseif (@($a | Where-Object { $blockedAddr -contains $_ }).Count -gt 0) { $blocked += $h }
    }
    if ($blocked.Count -gt 0) { Write-Health 'FAIL' 'Hosts' "Store or Xbox sign in hosts are blocked: $($blocked -join ', ')." }
    elseif ($silent -eq $must.Count) { Write-Health 'INFO' 'Hosts' 'No DNS answers for the Store and Xbox hosts (offline?), so they could not be checked.' }
    else { Write-Health 'PASS' 'Hosts' 'Store and Xbox sign in hosts resolve normally.' }
}

function Test-HealthTasks {
    switch ($TaskMode) {
        'Delete' {
            $deleted = @($script:State.Tasks | Where-Object { $_.Action -eq 'Deleted' })
            $missing = @($deleted | Where-Object { -not $_.XmlFile -or -not (Test-Path -LiteralPath $_.XmlFile) })
            Write-Health 'INFO' 'Tasks' "$($deleted.Count) scheduled task(s) deleted, $(@(Get-ScheduledTask).Count) remain."
            if ($missing.Count -gt 0) { Write-Health 'FAIL' 'Tasks' "$($missing.Count) deleted task(s) have no backup XML, so -Revert cannot restore them." }
            elseif ($deleted.Count -gt 0) { Write-Health 'PASS' 'Tasks' 'Every deleted task has a backup XML, so -Revert can restore it.' }
        }
        'Disable' { Write-Health 'INFO' 'Tasks' "$(@($script:State.Tasks | Where-Object { $_.Action -eq 'Disabled' }).Count) telemetry task(s) disabled." }
        default { Write-Health 'INFO' 'Tasks' 'Scheduled tasks were left untouched.' }
    }
    if ($Opt['PauseUpdates'] -and $Opt['PauseStopsUpdateTasks']) {
        $active = @()
        foreach ($p in $UpdateTaskPaths) { $active += @(Get-ScheduledTask -TaskPath $p -ErrorAction SilentlyContinue | Where-Object { $_.State -ne 'Disabled' } | ForEach-Object { $_.TaskName }) }
        $noAuto = Get-RegSnapshot -Full 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -Name 'NoAutoUpdate'
        $list = (@($active) | Select-Object -First 4) -join ', '
        if ($active.Count -eq 0) { Write-Health 'PASS' 'Tasks' 'Update Orchestrator, WaaSMedic and Windows Update tasks are disabled or gone.' }
        elseif ($noAuto.Existed -and [int]$noAuto.Value -eq 1) { Write-Health 'INFO' 'Tasks' "$($active.Count) update task(s) are active again ($list): the Update Orchestrator turns them back on at every start. With automatic updates off (NoAutoUpdate) they no longer scan, download or install." }
        else { Write-Health 'WARN' 'Tasks' "$($active.Count) update task(s) are still active: $list." }
    }
}

function Test-HealthUpdates {
    if ($Opt['PauseUpdates']) {
        # The same parser as the policy check above, which already reports a pause that has ended.
        $expiry = Get-PauseExpiry
        $left = if ($expiry) { [int][Math]::Floor(($expiry - [DateTime]::UtcNow).TotalDays) } else { $null }
        if (-not $expiry) { Write-Health 'WARN' 'Updates' 'The pause expiry value is missing, so updates are not paused.' }
        elseif ($left -ge 0 -and $left -le 14) { Write-Health 'WARN' 'Updates' "The update pause ends in $left day(s) ($($expiry.ToString('yyyy-MM-dd'))). Run the script again to extend it." }
        elseif ($left -gt 14) { Write-Health 'PASS' 'Updates' "Updates are paused for another $left day(s) (until $($expiry.ToString('yyyy-MM-dd')))." }
    }
    $hot = @(Get-HotFix -ErrorAction SilentlyContinue | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending | Select-Object -First 1)
    if ($hot.Count -gt 0) {
        $age = [int]((Get-Date) - [DateTime]$hot[0].InstalledOn).TotalDays
        if ($Opt['PauseUpdates'] -or $Opt['SecurityUpdatesOnly']) { Write-Health 'INFO' 'Updates' "Last Windows update was installed $age day(s) ago ($($hot[0].HotFixID)). Updates are restricted by your settings." }
        elseif ($age -gt 60) { Write-Health 'WARN' 'Updates' "Last Windows update was installed $age day(s) ago, and updates are not restricted. Check Windows Update." }
        else { Write-Health 'PASS' 'Updates' "Last Windows update was installed $age day(s) ago." }
    }
}

function Test-HealthDefender {
    $st = $null
    try { $st = Get-MpComputerStatus -ErrorAction Stop } catch { }
    if (-not $st) { Write-Health 'WARN' 'Defender' 'Defender status is not available (another antivirus may be registered).'; return }
    $rt = $false
    if ($st.PSObject.Properties['RealTimeProtectionEnabled']) { $rt = [bool]$st.RealTimeProtectionEnabled }
    if ($Defender -eq 'Disable') {
        if (-not $rt) { Write-Health 'WARN' 'Defender' 'Real time protection is off, as you chose. Windows may switch it back on after updates.' }
        else { Write-Health (Get-RuntimeStatus) 'Defender' 'Real time protection is still on although you chose to disable it.' }
    }
    elseif ($rt) { Write-Health 'PASS' 'Defender' 'Real time protection is on.' }
    else { Write-Health 'WARN' 'Defender' 'Real time protection is off. If you did not choose that, run with -Defender Enable.' }

    if ($Opt['DefenderQuiet']) {
        # Defender's live settings cannot be read while it is off (0x800106ba with -Defender Disable, VM run of 14 Nov
        # 2026); the quiet policy values themselves are checked in the Registry area either way.
        $pref = $null
        try { $pref = Get-MpPreference -ErrorAction Stop }
        catch {
            if (-not $rt) { Write-Health 'INFO' 'Defender' "Defender's live settings cannot be read while it is off; the quiet policy values are checked under Registry."; $pref = $null }
            else { throw }
        }
    }
    if ($Opt['DefenderQuiet'] -and $pref) {
        if ([int]$pref.MAPSReporting -eq 0 -and [int]$pref.SubmitSamplesConsent -eq 2) { Write-Health 'PASS' 'Defender' 'Cloud reporting is off and sample submission is set to never send.' }
        else { Write-Health 'WARN' 'Defender' "Defender still reports to the cloud (MAPSReporting $($pref.MAPSReporting), SubmitSamplesConsent $($pref.SubmitSamplesConsent)). Tamper Protection can block the policy; turn it off and run again." }
    }

    if ($st.PSObject.Properties['AntivirusSignatureLastUpdated'] -and $st.AntivirusSignatureLastUpdated) {
        $age = [int]((Get-Date) - [DateTime]$st.AntivirusSignatureLastUpdated).TotalDays
        if ($rt -and $age -gt 7) {
            $predates = $Ctx.AppliedAt -and ($age -gt (((Get-Date) - $Ctx.AppliedAt).TotalDays + 1))
            $excluded = ($Opt['SecurityUpdatesOnly'] -or $Opt['PauseUpdates']) -and -not $Opt['KeepDefinitionUpdates']
            $why = if ($predates) { ' That is older than this run, so the base image was already out of date.' } else { '' }
            if ($excluded) { $why += ' Your update options also exclude definition updates, so Windows Update will not refresh them.' }
            Write-Health 'WARN' 'Defender' "Signatures are $age day(s) old.$why Fix: Update-MpSignature, or run again with -Enable KeepDefinitionUpdates."
        }
        else { Write-Health 'PASS' 'Defender' "Signatures were updated $age day(s) ago." }
    }
}

function Test-HealthSystem {
    if ($Opt['Uac']) {
        $s = Get-RegSnapshot -Full 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name 'EnableLUA'
        if ($s.Existed -and [int]$s.Value -eq 0) {
            if ($Ctx.SoftRuntime) { Write-Health 'INFO' 'System' 'UAC is set to off. It takes effect after a restart, and some Store apps behave differently without it.' }
            else { Write-Health 'PASS' 'System' 'UAC is off (EnableLUA 0, active since the last restart).' }
        }
        else { Write-Health 'WARN' 'System' 'UAC was meant to be off but EnableLUA is not 0.' }
    }
    if ($PowerProfile -ne 'Off' -and -not (Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue)) {
        $active = (powercfg /getactivescheme) | Out-String
        if ($active -match [regex]::Escape($PowerPlanBase)) { Write-Health 'PASS' 'System' "Active power plan is '$PowerPlanBase ($PowerProfile)'." }
        else { Write-Health 'WARN' 'System' "The tweaked power plan is not active. Current: $($active.Trim())" }
    }
    if ($Opt['DisableHibernate'] -or $Opt['RegHibernateOff']) {
        $h = Get-RegSnapshot -Full 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Power' -Name 'HibernateEnabled'
        if ($h.Existed -and [int]$h.Value -eq 0) { Write-Health 'PASS' 'System' 'Hibernation is off.' } else { Write-Health (Get-RuntimeStatus) 'System' 'Hibernation is still on.' }
    }
    if ($Opt['MemoryCompression']) {
        $ram = (Get-CimInstance Win32_PhysicalMemory | Measure-Object -Property Capacity -Sum).Sum / 1GB
        if (Test-MemoryCompressionTarget -RamGB $ram) {
            if (-not (Get-MMAgent).MemoryCompression) { Write-Health 'PASS' 'System' 'Memory compression is off.' }
            else { Write-Health 'INFO' 'System' 'Memory compression is still on. It changes after a restart.' }
        }
    }
    if ($Opt['SleepStudy']) {
        $on = @($SleepStudyLogs | Where-Object { ((& wevtutil.exe gl $_) | Out-String) -match 'enabled:\s*true' })
        if ($on.Count -eq 0) { Write-Health 'PASS' 'System' 'Sleep Study and power diagnostic logs are off.' } else { Write-Health 'WARN' 'System' "$($on.Count) power diagnostic log(s) are still enabled." }
    }
    if (($Opt['NvidiaProfile'] -or $Opt['NvidiaReBar']) -and (Test-NvidiaGpu)) {
        # Profile Inspector has no command to read settings back, so compare the driver database with the backup.
        $backup = Join-Path $StateDir 'nvidia-drs'
        $changed = @(Get-ChildItem -LiteralPath $backup -Filter 'nvdrsdb*.bin' -File -ErrorAction SilentlyContinue | Where-Object {
                $live = Join-Path $NvidiaDrsDir $_.Name
                (Test-Path -LiteralPath $live) -and (Get-FileHash -LiteralPath $live).Hash -ne (Get-FileHash -LiteralPath $_.FullName).Hash
            })
        if ($script:State.NvidiaDrs -ne $true) { Write-Health 'WARN' 'NVIDIA' 'The NVIDIA profile was not imported (no backup of the driver settings was taken). Check the run log.' }
        elseif ($changed.Count -gt 0) { Write-Health 'PASS' 'NVIDIA' 'The NVIDIA global profile was imported (driver settings differ from the backup). Open Profile Inspector to see the values.' }
        else { Write-Health 'WARN' 'NVIDIA' 'The NVIDIA driver settings are identical to the backup, so the import did not take, or was undone.' }
    }
    foreach ($g in $FeatureGroups.Keys) {
        if (-not $Opt[$g]) { continue }
        $still = @(Get-EnabledFeatureNames -Names $FeatureGroups[$g])
        if ($still.Count -eq 0) { Write-Health 'PASS' 'System' "$g`: none of the listed optional features is turned on." }
        else { Write-Health 'WARN' 'System' "$g`: still turned on: $($still -join ', '). A restart may be pending." }
    }
    $svcChecks = [ordered]@{}
    if ($Opt['TelemetryPolicy']) { $svcChecks['Telemetry services'] = $TelemetryServices }
    if ($Opt['Cdp']) { $svcChecks['Connected Devices Platform services'] = $CdpServices }
    foreach ($label in $svcChecks.Keys) {
        $present = @($svcChecks[$label] | Where-Object { $null -ne (Get-ServiceStartNow $_) })
        $on = @($present | Where-Object { (Get-ServiceStartNow $_) -ne 4 })
        if ($present.Count -eq 0) { continue }
        if ($on.Count -eq 0) { Write-Health 'PASS' 'Services' "$label are disabled: $($present -join ', ')." }
        else { Write-Health 'WARN' 'Services' "$label are not disabled: $($on -join ', ')." }
    }
    if ($Opt['NotificationSettings']) {
        # Only the apps the run switched off: apps installed since then were never touched.
        $root = 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings'
        $touched = @($script:RecordedReg | Where-Object { $_ -like "$root\*|Enabled" } | ForEach-Object { $_.Substring(0, $_.Length - '|Enabled'.Length) })
        $back = @($touched | Where-Object { $s = Get-RegSnapshot -Full $_ -Name 'Enabled'; -not ($s.Existed -and [int]$s.Value -eq 0) })
        if ($touched.Count -eq 0) { Write-Health 'INFO' 'System' 'No app notifications were switched off by a run, so there is nothing to check.' }
        elseif ($back.Count -eq 0) { Write-Health 'PASS' 'System' "Notifications are off for the $($touched.Count) app(s) the run switched off." }
        else { Write-Health 'WARN' 'System' "Notifications are back on for $($back.Count) of $($touched.Count) app(s), first: $(Split-Path $back[0] -Leaf)." }
    }
    if ($script:State.PowerOverlaySet) {
        # powercfg sets the overlay of the power source active at the time, so either the AC or the DC value counts.
        $want = @($PowerOverlayNames.Keys | Where-Object { $PowerOverlayNames[$_] -eq $script:State.PowerOverlaySet })[0]
        $schemes = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes'
        $now = foreach ($n in 'ActiveOverlayAcPowerScheme', 'ActiveOverlayDcPowerScheme') {
            $s = Get-RegSnapshot -Full $schemes -Name $n
            if ($s.Existed -and $s.Value) { ([string]$s.Value).ToLowerInvariant() } else { '00000000-0000-0000-0000-000000000000' }
        }
        if (@($now) -contains $want) { Write-Health 'PASS' 'Power' "Power mode is $($script:State.PowerOverlaySet), as the run set it." }
        else { Write-Health 'WARN' 'Power' "Power mode is no longer $($script:State.PowerOverlaySet) (Settings or the laptop's own power tool may have changed it)." }
    }
    if ($Opt['PasswordExpiry'] -and [Environment]::OSVersion.Version.Build -gt 19045) {
        $age = Get-MaxPasswordAge
        if ($age -eq 'unlimited') { Write-Health 'PASS' 'System' 'Local passwords never expire.' }
        else { Write-Health 'WARN' 'System' "Local passwords still expire after $age days." }
    }
    if ($Opt['MsiMode']) {
        $display = @(Get-PnpDevice -Class Display -ErrorAction SilentlyContinue)
        $off = @($display | Where-Object {
                $s = Get-RegSnapshot -Full "HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Enum\$($_.InstanceId)\Device Parameters\Interrupt Management\MessageSignaledInterruptProperties" -Name 'MSISupported'
                -not ($s.Existed -and [int]$s.Value -eq 1)
            })
        if ($display.Count -eq 0) { Write-Health 'INFO' 'System' 'No display adapter found, so MSI mode could not be checked.' }
        elseif ($off.Count -eq 0) { Write-Health 'PASS' 'System' "MSI interrupts are on for $($display.Count) display adapter(s)." }
        else { Write-Health 'WARN' 'System' "MSI interrupts are off for: $(($off | ForEach-Object { $_.FriendlyName }) -join ', ')." }
    }
    if ($Opt['MouseAccel']) {
        $m = Get-RegSnapshot -Full 'HKEY_CURRENT_USER\Control Panel\Mouse' -Name 'MouseSpeed'
        $d = Get-RegSnapshot -Full 'HKEY_CURRENT_USER\Control Panel\Desktop\WindowMetrics' -Name 'AppliedDPI'
        $scale = if ($d.Existed) { [int]([Math]::Round(([int]$d.Value / 96) * 100)) } else { 100 }
        $want = $MouseProfiles[$scale]
        if ($want -and $m.Existed -and [string]$m.Value -eq $want.Speed) { Write-Health 'PASS' 'System' "Mouse profile for $scale% scaling is in place." }
        elseif ($want) { Write-Health 'WARN' 'System' "Mouse acceleration settings do not match the $scale% profile. Display scaling may have changed, run the script again." }
    }
    if ($Opt['ClearDesktopIcons']) {
        $shortcuts = @(foreach ($d in Get-DesktopFolders) { Get-ChildItem -LiteralPath $d -Force -ErrorAction SilentlyContinue | Where-Object { -not $_.PSIsContainer -and $_.Extension -in '.lnk', '.url' } })
        $bin = Get-RegSnapshot -Full 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel' -Name '{645FF040-5081-101B-9F08-00AA002F954E}'
        if ($shortcuts.Count -eq 0 -and $bin.Existed -and [int]$bin.Value -eq 1) { Write-Health 'PASS' 'System' 'Desktop is clear: system icons hidden and no shortcuts on it.' }
        else { Write-Health 'INFO' 'System' "Desktop has $($shortcuts.Count) shortcut(s) again. This is normal after installing software, which adds its own." }
    }
    if ($Opt['ClearStartPins'] -and [Environment]::OSVersion.Version.Build -gt 19045) {
        $f = Join-Path $script:StartLayoutDir 'start2.bin'
        if (Test-Path -LiteralPath $f) {
            $want = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Convert]::FromBase64String(($EmptyStartLayout -join ''))))
            $have = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([IO.File]::ReadAllBytes($f)))
            if ($want -eq $have) { Write-Health 'PASS' 'System' 'Start menu pins are cleared.' }
            else { Write-Health 'INFO' 'System' 'Start pins were cleared, but Windows rewrites the layout file once Start reloads, so this cannot be confirmed automatically. Open Start to check.' }
        }
    }
    if ($Opt['RemoveQuickAssist']) {
        $qa = @(Get-AppxPackage -AllUsers | Where-Object { $_.Name -like '*QuickAssist*' })
        if ($qa.Count -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $env:windir 'System32\quickassist.exe'))) { Write-Health 'PASS' 'System' 'Quick Assist is removed.' }
        else { Write-Health 'WARN' 'System' 'Quick Assist is still present. A restart may finish the removal.' }
    }
    if ($Opt['RemoveOneDrive']) {
        $od = Get-OneDriveState
        if ($od.SignedIn.Count -gt 0) { Write-Health 'INFO' 'System' "OneDrive kept because an account is signed in ($($od.SignedIn -join ', '))." }
        else {
            if ($od.Installed.Count -eq 0) { Write-Health 'PASS' 'System' 'OneDrive is removed.' }
            else { Write-Health 'WARN' 'System' "OneDrive is still installed: $($od.Installed -join ', ')." }
            Test-HealthTweakTable -Label 'OneDrive policy' -Tweaks $OneDriveRegs
        }
    }
    if ($Opt['IPv4Only']) {
        $v6 =@(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object { Get-NetAdapterBinding -Name $_.Name -ComponentID 'ms_tcpip6' -ErrorAction SilentlyContinue } | Where-Object { $_.Enabled })
        if ($v6.Count -eq 0) { Write-Health 'PASS' 'System' 'IPv6 is off on every physical network adapter.' }
        else { Write-Health 'WARN' 'System' "IPv6 is still on for: $(@($v6 | ForEach-Object { $_.Name }) -join ', ')." }
    }
    if ($Opt['SearchIndexingOff']) {
        if ((Get-ServiceStartNow 'WSearch') -eq 4) { Write-Health 'PASS' 'System' 'Windows Search indexing is disabled.' }
        else { Write-Health 'WARN' 'System' 'Windows Search indexing was meant to be disabled, but the WSearch service is not.' }
    }
    $timerSkip = $null
    if ($Opt['TimerResolution']) { $timerSkip = Get-TimerSkipReasonHere }
    if ($timerSkip) { Write-Health 'INFO' 'System' "Timer resolution service not installed on this PC: $timerSkip." }
    elseif ($Opt['TimerResolution']) {
        $svc = Get-Service -Name $TimerServiceName -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -eq 'Running') { Write-Health 'PASS' 'System' "Timer resolution service '$TimerServiceName' is running." }
        elseif ($svc) { Write-Health 'WARN' 'System' "Timer resolution service '$TimerServiceName' is installed but $($svc.Status)." }
        else { Write-Health 'WARN' 'System' "Timer resolution service '$TimerServiceName' is not installed." }
    }
    if ((Test-RebootPending) -or $Ctx.SoftRuntime) { Write-Health 'INFO' 'System' 'A restart is pending or needed, so some results above show the state before it.' }
}

function Test-HealthEvents {
    $boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
    $events = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Service Control Manager'; Level = 2; StartTime = $boot } -ErrorAction SilentlyContinue)
    if ($events.Count -eq 0) { Write-Health 'PASS' 'Events' "No service errors since the last start ($($boot.ToString('yyyy-MM-dd HH:mm')))."; return }
    $tiPattern = 'Windows Modules Installer|TrustedInstaller'
    $own = @($events | Where-Object { $_.Message -match $tiPattern })
    $other = @($events | Where-Object { $_.Message -notmatch $tiPattern })
    if ($own.Count -gt 0) {
        if ($Ctx.TiCount -gt 0) {
            Write-Health 'INFO' 'Events' "$($own.Count) Windows Modules Installer service error(s) (7000, 7009, 7031) come from this script's TrustedInstaller helper, used $($Ctx.TiCount) time(s) in this run. This is expected and harmless."
        }
        else {
            Write-Health 'WARN' 'Events' "$($own.Count) Windows Modules Installer service error(s) since the last start. If you ran this script since the last restart they come from its TrustedInstaller helper and are harmless. Otherwise Windows servicing may have a problem."
        }
    }
    $disabledNames = @(Get-CimInstance Win32_Service -ErrorAction SilentlyContinue | Where-Object { $_.StartMode -eq 'Disabled' } | ForEach-Object { $_.DisplayName })
    $expected = @($other | Where-Object { Test-DisabledServiceEvent -Message $_.Message -DisabledNames $disabledNames })
    if ($expected.Count -gt 0) {
        $names = @($expected | ForEach-Object { [regex]::Match($_.Message, '^The (.+) service terminated').Groups[1].Value } | Select-Object -Unique)
        Write-Health 'INFO' 'Events' "$($expected.Count) service error(s) come from services that are disabled now and were stopped while running ($($names -join ', ')). That is the change taking effect."
        $other = @($other | Where-Object { -not (Test-DisabledServiceEvent -Message $_.Message -DisabledNames $disabledNames) })
    }
    if ($other.Count -eq 0) { return }
    $top = $other | Group-Object { '{0}: {1}' -f $_.Id, (($_.Message -split "`r?`n")[0]) } | Sort-Object Count -Descending | Select-Object -First 5
    Write-Health 'WARN' 'Events' "$($other.Count) service error(s) since the last start. A disabled service that something depends on is the usual cause."
    foreach ($t in $top) { Write-Health 'INFO' 'Events' ("{0}x {1}" -f $t.Count, $t.Name.Substring(0, [Math]::Min(150, $t.Name.Length))) }
}

function Test-HealthAppLaunch {
    # Best effort: opens each app, waits for its process, then closes it again.
    $apps = @(
        @{ Name = 'Settings'; Uri = 'ms-settings:'; Process = 'SystemSettings'; Package = $null },
        @{ Name = 'Microsoft Store'; Uri = 'ms-windows-store:'; Process = 'WinStore.App'; Package = 'Microsoft.WindowsStore' },
        @{ Name = 'Photos'; Uri = 'ms-photos:'; Process = 'Photos'; Package = 'Microsoft.Windows.Photos' },
        @{ Name = 'Paint'; Uri = 'ms-paint:'; Process = 'mspaint'; Package = 'Microsoft.Paint' },
        @{ Name = 'Xbox'; Uri = 'xbox:'; Process = 'XboxPcApp'; Package = 'Microsoft.GamingApp' }
    )
    foreach ($a in $apps) {
        if ($a.Package -and -not (Get-AppxPackage -Name $a.Package -ErrorAction SilentlyContinue)) { Write-Health 'INFO' 'Launch' "$($a.Name) is not installed, skipped."; continue }
        $wasRunning = [bool](Get-Process -Name $a.Process -ErrorAction SilentlyContinue)
        Start-Process $a.Uri
        $up = $false
        for ($i = 0; $i -lt 30 -and -not $up; $i++) { Start-Sleep -Milliseconds 500; $up = [bool](Get-Process -Name $a.Process -ErrorAction SilentlyContinue) }
        if ($up) { Write-Health 'PASS' 'Launch' "$($a.Name) opened." }
        else { Write-Health 'WARN' 'Launch' "$($a.Name) did not start within 15 seconds (or its process name differs on this build)." }
        if ($up -and -not $wasRunning) { Start-Sleep -Seconds 1; Stop-Process -Name $a.Process -Force -ErrorAction SilentlyContinue }
    }
}

function Test-HealthEdition {
    # The registry checks above only prove a value is set. This says which policy values the edition does not honour.
    $edition = Get-EditionId
    $gaps = @(Get-EditionReport -Edition $edition)
    $notApplicable = @($gaps | Where-Object { $_.Verdict -eq 'not applicable' })
    foreach ($gap in $notApplicable) {
        Write-Health 'INFO' 'Edition' "$($gap.Path)\$($gap.Name) is not applicable on this edition ($edition): it is honoured on $($gap.Honoured) only, so Windows ignores it even though the registry value is set."
    }
    $unknown = $gaps.Count - $notApplicable.Count
    if ($unknown -gt 0) { Write-Health 'INFO' 'Edition' "$unknown policy value(s) have no confirmed effect on this edition ($edition). A matching registry value does not prove that Windows applies them." }
    if ($gaps.Count -eq 0) { Write-Health 'PASS' 'Edition' "Every policy value the options write is honoured on this edition ($edition)." }
}

function Restore-SavedRunSettings {
    # Standalone checks judge the state against the options used for the last run.
    $run = $script:State.Run
    if (-not $run) { Write-Log 'No saved run found, checking against the defaults and the options you passed now.' 'WARN'; return }
    foreach ($p in $run.Options.PSObject.Properties) { if ($Opt.ContainsKey($p.Name)) { $Opt[$p.Name] = [bool]$p.Value } }
    if ($run.TaskMode) { $script:TaskMode = $run.TaskMode }
    if ($run.Defender) { $script:Defender = $run.Defender }
    if ($run.PowerProfile) { $script:PowerProfile = $run.PowerProfile }
    if ($run.PauseDays) { $script:PauseDays = [int]$run.PauseDays }
    if ($run.SkipRegGroup) { $script:SkipRegGroup = @($run.SkipRegGroup) }
    Write-Log "Using the options saved from the run on $($run.When)."
}

function Save-ResultJson {
    # Results as JSON next to the log, so tools/Test-InVm.ps1 can summarise a run without parsing log text.
    param([string]$Kind, [hashtable]$Counts, [object[]]$Items)
    $file = Join-Path $StateDir ('{0}-{1:yyyyMMdd-HHmmss}.json' -f $Kind, (Get-Date))
    $data = [pscustomobject]@{ When = (Get-Date).ToString('o'); Build = [Environment]::OSVersion.Version.Build; Counts = $Counts; Items = @($Items) }
    ConvertTo-Json -InputObject $data -Depth 5 | Set-Content -LiteralPath $file -Encoding UTF8
}

function Invoke-HealthCheck {
    $script:Health = @{ PASS = 0; WARN = 0; FAIL = 0; INFO = 0 }
    $script:HealthItems.Clear()
    $boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
    $applied = $null
    if ($script:State.Run -and $script:State.Run.When) {
        $w = $script:State.Run.When
        try { $applied = if ($w -is [DateTime]) { $w } else { [DateTime]::Parse([string]$w, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind) } } catch { }
    }
    $Ctx.AppliedAt = $applied
    $Ctx.SoftRuntime = $Ctx.PostApply -or ($applied -and $boot -lt $applied)
    Write-Log "Health check starting$(if ($Ctx.SoftRuntime) { ' (no restart since the tweaks, so runtime state may lag)' })."

    Invoke-HealthArea 'Services' { Test-HealthServices }
    Invoke-HealthArea 'Apps' { Test-HealthApps }
    Invoke-HealthArea 'Packages' { Test-HealthPackages }
    Invoke-HealthArea 'Tools' { Test-HealthTools }
    Invoke-HealthArea 'Nvidia' { Test-HealthNvidiaTelemetry }
    Invoke-HealthArea 'Maintenance' { Test-HealthMaintenance }
    Invoke-HealthArea 'Registry' { Test-HealthRegistry }
    Invoke-HealthArea 'Edition' { Test-HealthEdition }
    Invoke-HealthArea 'Hosts' { Test-HealthHosts }
    Invoke-HealthArea 'Tasks' { Test-HealthTasks }
    Invoke-HealthArea 'Updates' { Test-HealthUpdates }
    Invoke-HealthArea 'Defender' { Test-HealthDefender }
    Invoke-HealthArea 'System' { Test-HealthSystem }
    Invoke-HealthArea 'Events' { Test-HealthEvents }
    if ($HealthCheckLaunch) { Invoke-HealthArea 'Launch' { Test-HealthAppLaunch } }
    if (-not $Ctx.PostApply) { Invoke-HealthArea 'Drift' { Test-HealthDrift } }

    $h = $script:Health
    Write-Log ("Health result: {0} passed, {1} warning(s), {2} failed, {3} note(s)." -f $h.PASS, $h.WARN, $h.FAIL, $h.INFO) $(if ($h.FAIL -gt 0) { 'ERROR' } elseif ($h.WARN -gt 0) { 'WARN' } else { 'OK' })
    if ($h.FAIL -gt 0) { Write-Log 'Failures mean something you asked to keep is broken. Undo one item with -Skip <Option>, or everything with -Revert.' 'ERROR' }
    if (-not $HealthCheckLaunch) { Write-Log 'Add -HealthCheckLaunch to also open Settings, Store, Photos, Paint and Xbox and confirm they start.' }
    if (-not $Ctx.DryRun) { Save-ResultJson -Kind 'health' -Counts $h -Items $script:HealthItems.ToArray() }
}

function Test-RevertResult {
    # Proves -Revert worked: every recorded registry value must be back to what it was before the first run, deleted
    # tasks must exist again, the hosts blocks must be gone and the timer service removed.
    $items = [System.Collections.Generic.List[object]]::new()
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $checked = 0; $rewritten = 0
    foreach ($e in $script:State.Registry) {
        # The first entry per value is the original; later duplicates come from older key spellings.
        if (-not $seen.Add("$($e.Path)|$($e.Name)")) { continue }
        $checked++
        $now = Get-RegSnapshot -Full $e.Path -Name $e.Name
        $was = if ($e.Existed) { '{0} ({1})' -f (@($e.Value) -join ','), $e.Kind } else { '<missing>' }
        $is = if ($now.Existed) { '{0} ({1})' -f (@($now.Value) -join ','), $now.Kind } else { '<missing>' }
        if ($was -eq $is) { continue }
        if (Test-WindowsRewritten -Path $e.Path -Name $e.Name) {
            $rewritten++
            Add-Content -Path $LogFile -Value "          revert check: [Note] $($e.Path)\$(Show-RegName $e.Name) was $was, is $is (Windows recomputes this value)"
            continue
        }
        $items.Add([pscustomobject]@{ Status = 'WARN'; Area = 'Registry'; Message = "$($e.Path)\$(Show-RegName $e.Name) was $was, is $is" })
    }
    if ($rewritten -gt 0) { Write-Log "Revert check: $rewritten value(s) that Windows sets itself (accent colours, Start view, Game Bar, USB root hub idle) differ, as expected." }
    $badReg = $items.Count
    $index = Get-TaskIndex
    foreach ($t in @($script:State.Tasks)) {
        $now = $index["$($t.Path)$($t.Name)"]
        if (-not $now) {
            if ($t.Action -eq 'Deleted') { $items.Add([pscustomobject]@{ Status = 'WARN'; Area = 'Tasks'; Message = "Task not restored: $($t.Path)$($t.Name)" }) }
            continue
        }
        # Disabled by the run and still disabled, although it was enabled before.
        if ($t.WasEnabled -and $now.State -eq 'Disabled') {
            if (Test-NameMatch "$($t.Path)$($t.Name)" $WindowsManagedTasks) {
                Add-Content -Path $LogFile -Value "          revert check: [Note] $($t.Path)$($t.Name) is back but disabled again (UsoSvc manages this task itself)"
                continue
            }
            $items.Add([pscustomobject]@{ Status = 'WARN'; Area = 'Tasks'; Message = "Task still disabled: $($t.Path)$($t.Name)" })
        }
    }
    if ($script:State.Features.Count -gt 0) {
        foreach ($miss in @(Get-FeaturesNotBackOn -Names @($script:State.Features))) {
            $items.Add([pscustomobject]@{ Status = 'WARN'; Area = 'Features'; Message = "Optional feature not back on: $miss" })
        }
    }
    $hosts = [IO.File]::ReadAllText($HostsPath)
    foreach ($name in $script:State.Hosts) {
        if ($hosts -match "# FocusedTweaks BEGIN $([regex]::Escape($name))") { $items.Add([pscustomobject]@{ Status = 'WARN'; Area = 'Hosts'; Message = "Hosts block still present: $name" }) }
    }
    if ($script:State.TimerService -and (Get-Service -Name $TimerServiceName -ErrorAction SilentlyContinue)) {
        $items.Add([pscustomobject]@{ Status = 'WARN'; Area = 'System'; Message = "Service $TimerServiceName still exists" })
    }
    foreach ($i in $items) { Add-Content -Path $LogFile -Value "          revert check: [$($i.Area)] $($i.Message)" }
    $level = if ($items.Count -eq 0) { 'OK' } else { 'WARN' }
    Write-Log "Revert check: $($checked - $badReg) of $checked registry value(s) are back to their original, $($items.Count) item(s) differ in total. Details in the log." $level
    Save-ResultJson -Kind 'revert-check' -Counts @{ Checked = $checked; Differ = $items.Count } -Items $items.ToArray()
}
#endregion

#region Orchestration ---------------------------------------------------------------------
# docs/AUDIT.md C-2 and A-08: checks run before a run, each with a name that -SkipCheck accepts.
$PreflightChecks = @('PendingReboot', 'WindowsUpdate', 'PowerSource', 'Managed', 'Edition', 'TamperProtection', 'SystemProtection')

function Test-RebootPending {
    return (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') -or
    (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') -or
    ($null -ne (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name PendingFileRenameOperations -ErrorAction SilentlyContinue))
}

# Enrolment entries Windows creates itself on every PC, managed or not (seen with EnrollmentState 1 on an unmanaged
# Windows 11 VM, build 26200, 11 Nov 2026). Only other providers, such as Intune's 'MS DM Server', mean real MDM.
$BuiltInMdmProviders = @('Local Authority', 'Cloud Authority', 'Deploy Authority')

function Test-MdmProvider {
    param([string]$ProviderId)
    return [bool]($ProviderId -and $BuiltInMdmProviders -notcontains $ProviderId)
}

function Get-ManagedFacts {
    # Signs that someone else manages this PC: a domain, Microsoft Entra ID, an MDM enrolment, or Group Policy objects
    # from a domain (their DSPath is an LDAP path; the local policy's is 'LocalGPO').
    $facts = [ordered]@{ PartOfDomain = $false; Domain = ''; EntraJoined = $false; MdmProviders = @(); DomainGpos = 0 }
    $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue
    if ($cs) { $facts.PartOfDomain = [bool]$cs.PartOfDomain; $facts.Domain = [string]$cs.Domain }
    $join = Open-RegKey -Full 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\CloudDomainJoin\JoinInfo'
    if ($join) { try { $facts.EntraJoined = $join.SubKeyCount -gt 0 } finally { $join.Close() } }
    $enrolments = Open-RegKey -Full 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Enrollments'
    if ($enrolments) {
        try {
            foreach ($n in $enrolments.GetSubKeyNames()) {
                $k = $enrolments.OpenSubKey($n)
                if (-not $k) { continue }
                try {
                    $provider = [string]$k.GetValue('ProviderID', '')
                    $state = $k.GetValue('EnrollmentState', $null)
                    if ((Test-MdmProvider $provider) -and $null -ne $state -and [int]$state -eq 1) { $facts.MdmProviders += $provider }
                }
                finally { $k.Close() }
            }
        }
        finally { $enrolments.Close() }
    }
    $history = Open-RegKey -Full 'HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Group Policy\History'
    if ($history) {
        try {
            foreach ($extension in $history.GetSubKeyNames()) {
                $e = $history.OpenSubKey($extension)
                if (-not $e) { continue }
                try {
                    foreach ($gpo in $e.GetSubKeyNames()) {
                        $g = $e.OpenSubKey($gpo)
                        if (-not $g) { continue }
                        try { if ([string]$g.GetValue('DSPath', '') -match '^(LDAP://)?cn=') { $facts.DomainGpos++ } }
                        finally { $g.Close() }
                    }
                }
                finally { $e.Close() }
            }
        }
        finally { $history.Close() }
    }
    return [pscustomobject]$facts
}

function Get-ManagedReasons {
    param($Facts)
    if ($Facts.PartOfDomain) { "joined to the Active Directory domain $($Facts.Domain)" }
    if ($Facts.EntraJoined) { 'joined to Microsoft Entra ID' }
    foreach ($p in @($Facts.MdmProviders)) { "enrolled in device management (MDM provider $p)" }
    if ($Facts.DomainGpos -gt 0) { "$($Facts.DomainGpos) Group Policy object setting(s) from a domain are applied" }
}

function Get-PreflightFacts {
    $tamperChecked = [bool]($Opt['DefenderQuiet'] -or $Defender -eq 'Disable')
    $tamper = $null
    if ($tamperChecked) {
        try { $tamper = [bool](Get-MpComputerStatus -ErrorAction Stop).IsTamperProtected } catch { $tamper = $null }
    }
    $gaps = @(Get-EditionReport)
    $ignored = @($gaps | Where-Object { $_.Verdict -eq 'not applicable' }).Count
    $latest = @(Get-RestorePoints | ForEach-Object { ConvertFrom-DmtfDate $_.CreationTime } | Where-Object { $_ } | Sort-Object -Descending) | Select-Object -First 1
    $srPolicy = Get-RegSnapshot -Full 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore' -Name 'DisableSR'
    return [pscustomobject]@{
        RebootPending      = [bool](Test-RebootPending)
        Servicing          = [bool](Get-Process -Name 'TiWorker' -ErrorAction SilentlyContinue)
        HasBattery         = [bool](Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue)
        OnBattery          = ((Get-PowerSource) -eq 'Dc')
        Managed            = Get-ManagedFacts
        Edition            = Get-EditionId
        EditionIgnored     = $ignored
        EditionUnknown     = $gaps.Count - $ignored
        TamperChecked      = $tamperChecked
        TamperProtected    = $tamper
        LatestRestorePoint = $latest
        SystemRestoreOff   = [bool]($srPolicy.Existed -and [int]$srPolicy.Value -eq 1)
        SkipRestorePoint   = [bool]$SkipRestorePoint
    }
}

function Get-PreflightResults {
    # One result per check: PASS, INFO, WARN or BLOCK, with the reason it fired. Only Managed blocks; -AllowManaged
    # turns that into a warning, and -SkipCheck turns any check into SKIPPED.
    param([Parameter(Mandatory)]$Facts, [string[]]$Skip = @(), [switch]$AllowManaged, [DateTime]$Now = (Get-Date))
    foreach ($name in $Skip) {
        if (-not ($PreflightChecks | Where-Object { $_ -ieq $name })) { throw "Unknown check '$name' for -SkipCheck. Valid: $($PreflightChecks -join ', ')." }
    }
    $new = { param($check, $status, $message) [pscustomobject]@{ Check = $check; Status = $status; Message = $message } }
    $results = @(
        if ($Facts.RebootPending) { & $new 'PendingReboot' 'WARN' 'A restart is pending (servicing, Windows Update or a file rename). Restart first: Windows can overwrite values changed now, and the health check would read the state before the restart.' }
        else { & $new 'PendingReboot' 'PASS' 'No restart is pending.' }
        if ($Facts.Servicing) { & $new 'WindowsUpdate' 'WARN' 'Windows servicing is installing something right now (TiWorker is running). Wait until Windows Update is done: it can reset or lock values this run changes.' }
        else { & $new 'WindowsUpdate' 'PASS' 'Windows servicing is idle.' }
        if ($Facts.OnBattery) { & $new 'PowerSource' 'WARN' 'Running on battery. The power plan and device power saving steps are skipped on battery machines, and a benchmark taken now is not comparable with one on AC power.' }
        elseif ($Facts.HasBattery) { & $new 'PowerSource' 'INFO' 'Battery present, running on AC power.' }
        else { & $new 'PowerSource' 'PASS' 'No battery (desktop).' }
        $reasons = @(Get-ManagedReasons -Facts $Facts.Managed)
        if ($reasons.Count -eq 0) { & $new 'Managed' 'PASS' 'Not joined to a domain or Entra ID, not enrolled in MDM, no domain Group Policy.' }
        elseif ($AllowManaged) { & $new 'Managed' 'WARN' "This PC is managed: $($reasons -join '; '). Allowed by -AllowManaged: its policies can undo or fight these changes, and SvcOther disables Netlogon, which domain sign in needs." }
        else { & $new 'Managed' 'BLOCK' "This PC is managed: $($reasons -join '; '). Its policies can undo or fight these changes, and SvcOther disables Netlogon, which domain sign in needs. Run it on a PC you manage yourself, or pass -AllowManaged to run anyway." }
        $editionText = "Edition $($Facts.Edition): $($Facts.EditionIgnored) policy value(s) of this run are not applicable on this edition, so Windows ignores them; for $($Facts.EditionUnknown) more the effect on this edition is not confirmed. The plan and the health check name them."
        if ($Facts.EditionIgnored -gt 0) { & $new 'Edition' 'WARN' $editionText }
        elseif ($Facts.EditionUnknown -gt 0) { & $new 'Edition' 'INFO' $editionText }
        else { & $new 'Edition' 'PASS' "Edition $($Facts.Edition) honours every policy value of this run." }
        if (-not $Facts.TamperChecked) { & $new 'TamperProtection' 'INFO' 'No Defender option of this run depends on Tamper Protection.' }
        elseif ($null -eq $Facts.TamperProtected) { & $new 'TamperProtection' 'INFO' 'Defender status is not available, so Tamper Protection was not checked.' }
        elseif ($Facts.TamperProtected) { & $new 'TamperProtection' 'WARN' 'Tamper Protection is on, so Defender may ignore or undo the Defender settings of this run. The run asks you to turn it off first.' }
        else { & $new 'TamperProtection' 'PASS' 'Tamper Protection is off.' }
        if ($Facts.SkipRestorePoint) { & $new 'SystemProtection' 'INFO' 'No restore point will be made (-SkipRestorePoint).' }
        elseif ($Facts.SystemRestoreOff) { & $new 'SystemProtection' 'WARN' 'System Restore is turned off by policy (DisableSR 1), so no restore point can be made.' }
        elseif ($Facts.LatestRestorePoint -and $Facts.LatestRestorePoint -gt $Now.AddHours(-24)) { & $new 'SystemProtection' 'WARN' "The newest restore point is from $($Facts.LatestRestorePoint.ToString('yyyy-MM-dd HH:mm')), less than 24 hours ago, so Windows will probably refuse a new one. -Enable EnableSystemRestore allows it." }
        elseif ($Facts.LatestRestorePoint) { & $new 'SystemProtection' 'PASS' "The newest restore point is from $($Facts.LatestRestorePoint.ToString('yyyy-MM-dd HH:mm'))." }
        else { & $new 'SystemProtection' 'INFO' 'No restore point exists yet. If System Protection is off for the system drive, -Enable EnableSystemRestore turns it on.' }
    )
    foreach ($r in $results) {
        if ($Skip | Where-Object { $_ -ieq $r.Check }) { $r.Message = "Skipped by -SkipCheck $($r.Check). It said: [$($r.Status)] $($r.Message)"; $r.Status = 'SKIPPED' }
    }
    return $results
}

function Invoke-Preflight {
    # Logs every check with the reason it fired. Returns $false when a check blocks a real run; a dry run goes on.
    # -Strict (used by -Reapply) blocks on a pending restart or servicing at work: an update in the middle of being
    # installed would undo the repair again.
    param([switch]$Strict)
    $script:PreflightResults = @(Get-PreflightResults -Facts (Get-PreflightFacts) -Skip $SkipCheck -AllowManaged:$AllowManaged)
    if ($Strict) {
        foreach ($p in $script:PreflightResults) {
            if ($p.Check -in 'PendingReboot', 'WindowsUpdate' -and $p.Status -eq 'WARN') { $p.Status = 'BLOCK'; $p.Message += ' -Reapply waits for this.' }
        }
    }
    foreach ($p in $script:PreflightResults) {
        $level = switch ($p.Status) { 'WARN' { 'WARN' } 'BLOCK' { 'ERROR' } default { 'INFO' } }
        Write-Log "Pre flight $($p.Check) [$($p.Status)]: $($p.Message)" $level
    }
    $blocks = @($script:PreflightResults | Where-Object { $_.Status -eq 'BLOCK' })
    if ($blocks.Count -eq 0) { return $true }
    if ($Ctx.DryRun) { Write-Log 'A real run would stop here because of the pre flight check(s) above. The dry run goes on.' 'WARN'; return $true }
    Write-Log "Run refused by the pre flight check(s) $(@($blocks | ForEach-Object { $_.Check }) -join ', '). Nothing was changed. Skip a check by name with -SkipCheck." 'ERROR'
    return $false
}

function Get-UserMismatch {
    # Per user settings go to the account running the script. When a standard user elevates with another account, that
    # is the admin account, not the person at the desktop. Returns a warning in that case, otherwise $null.
    $me = [Security.Principal.WindowsIdentity]::GetCurrent()
    $owners = @(Get-CimInstance -ClassName Win32_Process -Filter "Name = 'explorer.exe'" -ErrorAction SilentlyContinue | ForEach-Object {
            $r = Invoke-CimMethod -InputObject $_ -MethodName GetOwnerSid -ErrorAction SilentlyContinue
            if ($r -and $r.Sid) { $r.Sid }
        } | Select-Object -Unique)
    if ($owners.Count -eq 0 -or $owners -contains $me.User.Value) { return $null }
    $names = foreach ($sid in $owners) {
        try { ([Security.Principal.SecurityIdentifier]$sid).Translate([Security.Principal.NTAccount]).Value }
        catch { $sid }   # an account that no longer resolves is shown by its SID
    }
    return "Per user settings (mouse, desktop, Start pins, notifications, End task, user Temp) will go to $($me.Name), but the desktop belongs to $($names -join ', '). Sign in as that account and run it elevated there, unless this is what you want."
}

function Get-Windows10Notice {
    # Windows 10 gets security updates only through Extended Security Updates, which Microsoft's end of support page
    # (microsoft.com/windows/end-of-support, checked 9 Nov 2026) says run until 12 October 2027. Returns $null on Windows 11.
    param([int]$Build = [Environment]::OSVersion.Version.Build)
    if ($Build -ge 22000) { return $null }
    return 'Windows 10 detected. It receives security updates only through Extended Security Updates (ESU), until 12 October 2027. The PauseUpdates and SecurityUpdatesOnly options delay those updates too.'
}

function Get-EditionId {
    $p = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name EditionID -ErrorAction SilentlyContinue
    if ($p -and $p.PSObject.Properties['EditionID']) { return [string]$p.EditionID }
    return ''
}

function Get-EditionVerdict {
    # 'applies', 'not applicable' or 'unknown' for one registry value on one edition, plus the editions that honour it.
    param([string]$Edition, [string]$Full, [string]$Name, $Value)
    $result = { param($verdict, $label) [pscustomobject]@{ Verdict = $verdict; Honoured = $label } }
    if ($Full -notlike '*\Policies\*') { return & $result 'applies' '' }
    foreach ($rule in $EditionRules) {
        if ($rule.Names -notcontains $Name) { continue }
        if ($rule.ContainsKey('Value') -and [string]$Value -ne [string]$rule.Value) { continue }
        if (Test-NameMatch $Edition $rule.Honoured) { return & $result 'applies' $rule.Label }
        if (Test-NameMatch $Edition $rule.Ignored) { return & $result 'not applicable' $rule.Label }
        return & $result 'unknown' $rule.Label
    }
    if (Test-NameMatch $Edition $EditionFullPolicy) { return & $result 'applies' '' }
    return & $result 'unknown' ''
}

function Get-PolicyTweaks {
    # Every value under a Policies key that the chosen options write, as full path, name and value.
    $seen = @{}
    $add = {
        param($path, $name, $value)
        $full = ConvertTo-FullRegPath $path
        if ($full -like '*\Policies\*') { $seen["$full|$name"] = [pscustomobject]@{ Path = $full; Name = $name; Value = $value } }
    }
    $ops = ConvertFrom-RegText -Text $UpstreamRegText
    foreach ($op in $ops) {
        if ($op.Action -ne 'Set' -or -not $Opt[(Get-RegOpOption $op)] -or (Test-NameMatch $op.Group $SkipRegGroup)) { continue }
        & $add $op.Path $op.Name $op.Value
    }
    $tables = [ordered]@{
        TelemetryPolicy = $TelemetryRegs; BiometricsPolicy = $BiometricsRegs; DriverExclusion = $DriverExclusionRegs
        SecurityUpdatesOnly = $SecurityUpdatesRegs; PauseUpdates = @($PauseRegs) + @($NoAutoUpdateRegs); DefenderQuiet = $DefenderQuietRegs; LockScreenOff = $LockScreenRegs; ShellComfort = $ShellComfortRegs
        EdgeBackground = $EdgeBackgroundRegs; RemoveOneDrive = $OneDriveRegs; WindowsAIOff = $WindowsAIRegs
        TelemetryExtra = $TelemetryExtraRegs; BrowserPolicies = $BrowserPolicyRegs; NoDeviceEncryption = $NoDeviceEncryptionRegs
        UpdateNoReboot = $UpdateNoRebootRegs; StandbyNetworkOff = $StandbyNetworkRegs
    }
    foreach ($option in $tables.Keys) { if ($Opt[$option]) { foreach ($t in $tables[$option]) { & $add $t.Path $t.Name $t.Value } } }
    if ($Opt['BlockFeatureUpgrades']) { foreach ($t in @(Get-FeatureUpgradeTweaks)) { & $add $t.Path $t.Name $t.Value } }
    return @($seen.Values | Sort-Object Path, Name)
}

function Get-EditionReport {
    # The policy values of this run that the edition ignores ('not applicable') or may ignore ('unknown').
    param([string]$Edition = (Get-EditionId))
    foreach ($t in @(Get-PolicyTweaks)) {
        $v = Get-EditionVerdict -Edition $Edition -Full $t.Path -Name $t.Name -Value $t.Value
        if ($v.Verdict -ne 'applies') { [pscustomobject]@{ Path = $t.Path; Name = $t.Name; Verdict = $v.Verdict; Honoured = $v.Honoured } }
    }
}

function Get-SecurityTradeoffs {
    # docs/AUDIT.md B-02: these stay on by default for speed; the plan says plainly what each one weakens.
    $weakens = [ordered]@{
        SpectreMeltdownOff = 'SpectreMeltdownOff weakens the CPU side channel protection: programs and scripts in web pages can read kernel and other processes'' memory through Spectre variant 2 and Meltdown on CPUs without the hardware fix.'
        CoreIsolation      = 'CoreIsolation weakens kernel protection: without memory integrity (HVCI) and Credential Guard, a malicious or vulnerable driver can change kernel code, and stolen administrator rights reach stored credentials more easily.'
        Uac                = 'Uac weakens the boundary between you and administrator: every program you start runs with full administrator rights, with no prompt, so malware does too.'
    }
    foreach ($k in $weakens.Keys) { if ($Opt[$k]) { $weakens[$k] } }
}

function Show-Plan {
    Write-Log "Mode: $(if ($Ctx.DryRun) { 'DRY RUN (no changes)' } else { 'APPLY' }). State and logs: $StateDir"
    $edition = Get-EditionId
    $editionGaps = @(Get-EditionReport -Edition $edition)
    $notApplicable = @($editionGaps | Where-Object { $_.Verdict -eq 'not applicable' })
    Write-Log "  Edition: $edition. $($notApplicable.Count) policy value(s) not applicable on this edition, $($editionGaps.Count - $notApplicable.Count) with an unconfirmed effect on it."
    foreach ($gap in $notApplicable) { Write-Log "    Not applicable on this edition: $($gap.Path)\$($gap.Name) (honoured on $($gap.Honoured) only). The value is still written." }
    $on = @($OptionInfo.Keys | Where-Object { $Opt[$_] })
    $off = @($OptionInfo.Keys | Where-Object { -not $Opt[$_] })
    Write-Log "  Options on : $($on -join ', ')"
    Write-Log "  Options off: $($off -join ', ')"
    foreach ($line in @(Get-SecurityTradeoffs)) { Write-Log "  Security trade-off: $line" 'WARN' }
    Write-Log "  Tasks: $TaskMode | Services: $ServiceMode | Defender: $Defender | Power profile: $PowerProfile | Power mode: $PowerMode | Pause days: $PauseDays"
    if ($WantNvidia) { Write-Log "  NVIDIA: $(if ($NvidiaInstaller) { $NvidiaInstaller } else { 'download ' + $(if ($NvidiaVersion) { $NvidiaVersion } else { 'latest' }) })" }
    if ($ProfilePath) { Write-Log "  Profile: $ProfilePath (command line parameters win over it)" }
    $script:UserMismatch = Get-UserMismatch
    if ($script:UserMismatch) { Write-Log $script:UserMismatch 'WARN' }
}

function Confirm-Run {
    if ($Force -or $Ctx.DryRun) { return $true }
    Write-Host ''
    $notes = @()
    if ($Opt['Debloat']) { $notes += 'App debloat cannot be undone by -Revert.' }
    if ($Opt['RemoveOneDrive']) { $notes += 'OneDrive will be uninstalled unless an account is signed in (reinstall with winget).' }
    if ($Opt['RemoveEdge']) { $notes += 'The Edge browser will be uninstalled where Windows allows it; WebView2 stays (reinstall Edge with winget).' }
    if ($ServiceMode -eq 'Delete') { $notes += 'Services in the enabled service groups will be deleted (exported first, -Revert brings them back).' }
    if ($TaskMode -eq 'Delete') { $notes += 'Scheduled tasks will be deleted (backups are kept), except time sync, SSD retrim, TPM, BitLocker, Defender, System Restore, certificate and browser update tasks.' }
    if ($Opt['TempCleanup'] -or $Opt['UpdateCacheCleanup']) { $notes += 'Temp and update cache files are deleted for good.' }
    if ($Opt['SpectreMeltdownOff']) { $notes += 'CPU security mitigations will be turned off.' }
    if ($Opt['WriteCacheFlushOff']) { $notes += 'Disk write cache flushing will be turned off (a power cut can lose data).' }
    if ($Opt['FastShutdown']) { $notes += 'Hung apps will be closed at shutdown without asking.' }
    if ($script:UserMismatch) { $notes += 'Per user settings go to another account than the one at the desktop (see the warning above).' }
    $answer = Read-Host "$($notes -join ' ') A snapshot or restore point is recommended. Type YES to continue"
    return ($answer -ceq 'YES')
}

function Invoke-Apply {
    Write-Log "Windows build $([Environment]::OSVersion.Version.Build)."
    # Saved settings accumulate across runs: a later partial run (-Only) must not make the health check forget
    # what an earlier run applied, because those changes are still in place.
    $prev = $script:State.Run
    $merged = [ordered]@{}
    foreach ($k in $Opt.Keys) {
        $before = $prev -and $prev.Options.PSObject.Properties[$k] -and [bool]$prev.Options.$k
        $merged[$k] = [bool]$Opt[$k] -or [bool]$before
    }
    $mTask = if ($TaskMode -ne 'None') { $TaskMode } elseif ($prev -and $prev.TaskMode) { $prev.TaskMode } else { 'None' }
    $mDef = if ($Defender -ne 'Keep') { $Defender } elseif ($prev -and $prev.Defender) { $prev.Defender } else { 'Keep' }
    $mPower = if ($PowerProfile -ne 'Off') { $PowerProfile } elseif ($prev -and $prev.PowerProfile) { $prev.PowerProfile } else { 'Off' }
    $mDays = if ($Opt['PauseUpdates'] -or -not ($prev -and $prev.PauseDays)) { $PauseDays } else { [int]$prev.PauseDays }
    $mSkip = @($SkipRegGroup) + $(if ($prev -and $prev.SkipRegGroup) { @($prev.SkipRegGroup) } else { @() })
    $run = [pscustomobject]@{
        When = (Get-Date).ToString('o'); Options = [pscustomobject]$merged; TaskMode = $mTask; Defender = $mDef
        ServiceMode = $(if ($ServiceMode -eq 'Delete' -or ($prev -and $prev.PSObject.Properties['ServiceMode'] -and $prev.ServiceMode -eq 'Delete')) { 'Delete' } else { 'Disable' })
        PowerProfile = $mPower; PauseDays = $mDays; SkipRegGroup = @($mSkip | Select-Object -Unique)
    }
    if ([Environment]::OSVersion.Version.Build -lt 19041) { Write-Log 'This script targets Windows 10 2004 (19041) or later. Behaviour on older builds is untested.' 'WARN' }
    $windows10 = Get-Windows10Notice
    if ($windows10) { Write-Log $windows10 'WARN' }
    if (-not $SkipRestorePoint -and -not $Ctx.DryRun) {
        $script:RestorePoint = $null
        Invoke-Step 'Restore point' { $script:RestorePoint = New-SafetyRestorePoint }
        $why = 'the restore point step failed'
        if ($script:RestorePoint) { $why = $script:RestorePoint.Reason }
        if (-not ($script:RestorePoint -and $script:RestorePoint.Created) -and -not (Confirm-NoRestorePoint -Reason $why)) {
            Write-Log 'Cancelled before any tweak: no restore point, and continuing without one was not confirmed.' 'WARN'
            Save-State
            Exit-Run 2 'No restore point, and continuing without one was not confirmed.'
        }
    }
    if ($Opt['DefenderQuiet'] -or $Defender -eq 'Disable') { Wait-TamperProtectionOff }
    # Recorded only now that the run goes ahead: a run cancelled at the restore point question changed nothing, and
    # recording it would make -HealthCheck report drift and -Reapply apply a run that never happened.
    Set-StateValue -Name 'Run' -Value $run
    Invoke-ApplySteps
}

function Invoke-ApplySteps {
    # Every change of a run, in order. -Reapply runs the same steps; see Invoke-Reapply.
    if ($Opt['Packages']) { Invoke-Step 'Packages' -Option 'Packages' { Install-RuntimePackages } }
    if ($Opt['ToolPackages']) { Invoke-Step 'Tool packages' -Option 'ToolPackages' { Install-RuntimePackages -Ids $ToolPackageIds -Soft } }
    if ($WantNvidia) { Invoke-Step 'NVIDIA driver' { Install-NvidiaDriver } }
    if ($Opt['NvidiaProfile']) { Invoke-Step 'NVIDIA global profile' -Option 'NvidiaProfile' { Import-NvidiaSettings -Label 'base profile' -Settings $NvidiaBaseSettings } }
    if ($Opt['NvidiaReBar']) { Invoke-Step 'NVIDIA Resizable BAR' -Option 'NvidiaReBar' { Import-NvidiaSettings -Label 'Resizable BAR' -Settings $NvidiaReBarSettings } }
    if ($Opt['Debloat']) { Invoke-Step 'App debloat' -Option 'Debloat' { Remove-BloatApps } }
    if ($Opt['Debloat']) { Invoke-Step 'Block removed apps coming back' -Option 'Debloat' { Set-TweakList $DebloatRegs } }
    if ($Opt['PrivacyDenials']) { Invoke-Step 'Consent database reset' -Option 'PrivacyDenials' { Reset-ConsentDatabase } }
    if ($Opt['RemoveQuickAssist']) { Invoke-Step 'Remove Quick Assist' -Option 'RemoveQuickAssist' { Remove-QuickAssist } }
    if ($Opt['RemoveOneDrive']) { Invoke-Step 'Remove OneDrive' -Option 'RemoveOneDrive' { Remove-OneDrive } }
    if ($Opt['RemoveEdge']) { Invoke-Step 'Remove Edge' -Option 'RemoveEdge' { Remove-Edge } }
    if ($Opt['EdgeBackground']) { Invoke-Step 'Edge in the background' -Option 'EdgeBackground' { Set-TweakList $EdgeBackgroundRegs } }
    if ($Opt['WindowsAIOff']) { Invoke-Step 'Copilot and Windows AI' -Option 'WindowsAIOff' { Set-TweakList $WindowsAIRegs } }
    if ($Opt['TelemetryExtra']) { Invoke-Step 'More telemetry off' -Option 'TelemetryExtra' { Set-TweakList $TelemetryExtraRegs } }
    if ($Opt['BrowserPolicies']) { Invoke-Step 'Browser ads, telemetry and AI' -Option 'BrowserPolicies' { Set-TweakList $BrowserPolicyRegs } }
    if ($Opt['StartupDelayOff']) { Invoke-Step 'Startup delay' -Option 'StartupDelayOff' { Set-TweakList $StartupDelayRegs } }
    if ($Opt['MouseFullRateBackground']) { Invoke-Step 'Mouse rate in the background' -Option 'MouseFullRateBackground' { Set-TweakList $MouseFullRateRegs } }
    if ($Opt['NoDeviceEncryption']) { Invoke-Step 'Automatic device encryption' -Option 'NoDeviceEncryption' { Set-TweakList $NoDeviceEncryptionRegs } }
    if ($Opt['UpdateNoReboot']) { Invoke-Step 'Update restarts and early features' -Option 'UpdateNoReboot' { Set-TweakList $UpdateNoRebootRegs } }
    if ($Opt['StandbyNetworkOff']) { Invoke-Step 'Network in standby' -Option 'StandbyNetworkOff' { Set-TweakList $StandbyNetworkRegs } }
    foreach ($g in $FeatureGroups.Keys) { if ($Opt[$g]) { Invoke-Step "Optional features ($g)" -Option $g { Disable-FeatureGroup -Group $g } } }
    # Runs when any option that owns an upstream registry group is on, taken from the same mapping the import and the
    # health check use, so an option such as -Only NoAutoMaintenance cannot be left out of a hand-kept list.
    $regOps = ConvertFrom-RegText -Text $UpstreamRegText   # returned as one list object, so unroll it from a variable
    $regOwners = @($regOps | ForEach-Object { Get-RegOpOption $_ } | Select-Object -Unique)
    if (@($regOwners | Where-Object { $Opt[$_] }).Count -gt 0) { Invoke-Step 'Registry tweaks' { Import-UpstreamRegistry } }
    if ($Opt['Registry']) { Invoke-Step 'Last access time off (current Windows format)' -Option 'Registry' { Set-TweakList $LastAccessRegs } }
    if ($Opt['Uac']) { Invoke-Step 'LUA file virtualization' -Option 'Uac' { Set-ServiceStart -Name 'luafv' -Mode Disabled } }
    if ($Opt['TelemetryPolicy'] -or $Opt['BiometricsPolicy'] -or $Opt['Cdp'] -or $Opt['TelemetryHosts']) { Invoke-Step 'Telemetry' { Invoke-TelemetryTweaks } }
    if (@($ServiceGroups.Keys | Where-Object { $Opt[$_] }).Count -gt 0) { Invoke-Step 'Service groups' { Disable-ServiceGroups } }
    if ($Opt['VendorServices']) { Invoke-Step 'Vendor services' -Option 'VendorServices' { Set-VendorServices } }
    if ($TaskMode -ne 'None') { Invoke-Step "Scheduled tasks ($TaskMode)" -Option 'TaskMode' { Invoke-TaskMode } }
    if ($Opt['RazerAsusHosts']) { Invoke-Step 'Razer and ASUS hosts block' -Option 'RazerAsusHosts' { Set-RazerAsusBlock } }
    if ($Opt['DriverExclusion'] -or $Opt['SecurityUpdatesOnly'] -or $Opt['PauseUpdates']) { Invoke-Step 'Windows Update policy' { Set-UpdatePolicies } }
    if ($PowerProfile -ne 'Off') { Invoke-Step "Power plan ($PowerProfile)" -Option 'PowerProfile' { Set-PerformancePowerPlan } }
    if ($PowerMode -ne 'Keep') { Invoke-Step "Power mode ($PowerMode)" -Option 'PowerMode' { Set-PowerModeOverlay } }
    if ($Opt['DisableHibernate']) { Invoke-Step 'Disable hibernation' -Option 'DisableHibernate' { Disable-Hibernation } }
    if ($Opt['MouseAccel']) { Invoke-Step 'Mouse acceleration' -Option 'MouseAccel' { Disable-MouseAcceleration } }
    if ($Opt['MsiMode']) { Invoke-Step 'MSI mode' -Option 'MsiMode' { Set-MsiMode } }
    if ($Opt['MemoryCompression']) { Invoke-Step 'Memory compression' -Option 'MemoryCompression' { Disable-MemoryCompression } }
    if ($Opt['SleepStudy']) { Invoke-Step 'Sleep Study logs' -Option 'SleepStudy' { Disable-SleepStudy } }
    if ($Opt['PasswordExpiry']) { Invoke-Step 'Password expiry' -Option 'PasswordExpiry' { Set-PasswordExpiry } }
    if ($Opt['FaultTolerantHeap']) { Invoke-Step 'Fault tolerant heap' -Option 'FaultTolerantHeap' { Reset-FaultTolerantHeap } }
    if ($Opt['NotificationSettings']) { Invoke-Step 'App notification settings' -Option 'NotificationSettings' { Disable-NotificationSettings } }
    if ($Defender -eq 'Keep') { Write-Log 'Microsoft Defender left untouched.' } else { Invoke-Step "Defender ($Defender)" -Option 'Defender' { Set-DefenderState -Mode $Defender } }
    if ($Opt['DefenderQuiet']) { Invoke-Step 'Quiet Defender' -Option 'DefenderQuiet' { Set-DefenderQuiet } }
    if ($Opt['NetAdapterPower']) { Invoke-Step 'Network adapter power saving' -Option 'NetAdapterPower' { Set-NetAdapterOff -Label 'Network adapter power saving' -Keywords $NetPowerKeywords -AllowOff } }
    if ($Opt['NetAdapterEee']) { Invoke-Step 'Energy Efficient Ethernet' -Option 'NetAdapterEee' { Set-NetAdapterOff -Label 'Energy Efficient Ethernet' -Keywords $NetEeeKeywords } }
    if ($Opt['SvcHostGrouping']) { Invoke-Step 'Service process grouping' -Option 'SvcHostGrouping' { Set-TweakList $SvcHostGroupingRegs } }
    if ($Opt['Short8dot3Off']) { Invoke-Step '8.3 short names' -Option 'Short8dot3Off' { Set-TweakList $Short8dot3Regs } }
    if ($Opt['TcpLatency']) { Invoke-Step 'TCP latency' -Option 'TcpLatency' { Set-TcpLatency } }
    if ($Opt['ReservedStorageOff']) { Invoke-Step 'Reserved storage' -Option 'ReservedStorageOff' { Disable-ReservedStorage } }
    if ($Opt['ComponentCleanup']) { Invoke-Step 'Component store cleanup' -Option 'ComponentCleanup' { Clear-ComponentStore } }
    if ($Opt['ReapplyTask']) { Invoke-Step 'Reapply task' -Option 'ReapplyTask' { Register-ReapplyTask } }
    if ($Opt['SpectreMeltdownOff']) { Invoke-Step 'Spectre and Meltdown mitigations' -Option 'SpectreMeltdownOff' { Disable-SpectreMeltdownMitigations } }
    if ($Opt['TimerResolution']) { Invoke-Step 'Timer resolution service' -Option 'TimerResolution' { Install-TimerResolutionService } }
    if ($Opt['DevicePowerSaving']) { Invoke-Step 'Device power saving' -Option 'DevicePowerSaving' { Set-DevicePowerSaving } }
    if ($Opt['DeviceWakeOff']) { Invoke-Step 'Device wake' -Option 'DeviceWakeOff' { Set-TweakListBatched -Label 'Device wake off' -Tweaks @(Get-DeviceTweaks -Wake) } }
    if ($Opt['WriteCacheFlushOff']) { Invoke-Step 'Write cache buffer flushing' -Option 'WriteCacheFlushOff' { Set-TweakListBatched -Label 'Write cache buffer flushing off' -Tweaks @(Get-WriteCacheTweaks) } }
    if ($Opt['MpoOff']) { Invoke-Step 'Multiplane overlay' -Option 'MpoOff' { Set-TweakList $MpoRegs } }
    if ($Opt['FastShutdown']) { Invoke-Step 'Faster shutdown' -Option 'FastShutdown' { Set-TweakList $FastShutdownRegs } }
    if ($Opt['BlockFeatureUpgrades']) { Invoke-Step 'Feature upgrade block' -Option 'BlockFeatureUpgrades' { Set-FeatureUpgradeBlock } }
    if ($Opt['SearchIndexingOff']) { Invoke-Step 'Search indexing' -Option 'SearchIndexingOff' { Set-ServiceStart -Name 'WSearch' -Mode Disabled } }
    if ($Opt['TimeServerPool']) { Invoke-Step 'Time server' -Option 'TimeServerPool' { Set-TimeServer } }
    if ($Opt['MenuKillNotResponding']) { Invoke-Step 'Kill not responding menu' -Option 'MenuKillNotResponding' { Set-TweakList $MenuKillRegs } }
    if ($Opt['MenuRestartExplorer']) { Invoke-Step 'Restart Explorer menu' -Option 'MenuRestartExplorer' { Set-TweakList $MenuRestartExplorerRegs } }
    if ($Opt['MenuTakeOwnership']) { Invoke-Step 'Take ownership menu' -Option 'MenuTakeOwnership' { Set-TweakList $MenuTakeOwnershipRegs } }
    if ($Opt['MenuRunAsAdmin']) { Invoke-Step 'Run as administrator menu' -Option 'MenuRunAsAdmin' { Set-TweakList $MenuRunAsAdminRegs } }
    $menus = @($MenuBlocks.Keys | Where-Object { $Opt[$_] })
    if ($menus.Count -gt 0) { Invoke-Step "Right click menu cleanup ($($menus -join ', '))" { foreach ($m in $menus) { Set-TweakList $MenuBlocks[$m] } } }
    if ($Opt['LockScreenOff']) { Invoke-Step 'Lock screen' -Option 'LockScreenOff' { Set-TweakList $LockScreenRegs } }
    if ($Opt['ShellComfort']) { Invoke-Step 'Shell comforts' -Option 'ShellComfort' { Set-TweakList $ShellComfortRegs } }
    if ($Opt['CrossDeviceResumeOff']) { Invoke-Step 'Cross-device resume' -Option 'CrossDeviceResumeOff' { Set-TweakList $CrossDeviceResumeRegs } }
    if ($Opt['NvmeNativeDriver']) { Invoke-Step 'Native NVMe driver' -Option 'NvmeNativeDriver' { Set-NvmeNativeDriver } }
    if ($Opt['IPv4Only']) { Invoke-Step 'IPv4 only' -Option 'IPv4Only' { Set-IPv4Only } }
    if ($Opt['ClearDesktopIcons']) { Invoke-Step 'Clear desktop icons' -Option 'ClearDesktopIcons' { Clear-DesktopIcons } }
    if ($Opt['ClearStartPins']) { Invoke-Step 'Clear Start menu pins' -Option 'ClearStartPins' { Clear-StartPins } }
    if ($Opt['TempCleanup']) { Invoke-Step 'Temp cleanup' -Option 'TempCleanup' { Clear-TempFiles } }
    if ($Opt['UpdateCacheCleanup']) {
        Invoke-Step 'Update cache cleanup' -Option 'UpdateCacheCleanup' { Clear-UpdateDownloadCache }
        # Starting UsoSvc again registers its Schedule Scan tasks anew, so the pause would show active tasks.
        if ($Opt['PauseUpdates'] -and $Opt['PauseStopsUpdateTasks']) { Invoke-Step 'Disable update tasks re-registered by UsoSvc' -Option 'PauseStopsUpdateTasks' { Disable-UpdateTasks } }
    }
    if ($Opt['RestartExplorer'] -or $Ctx.ShellDirty) { Invoke-Step 'Refresh settings and restart Explorer' { Update-UserVisuals } }
    if ($Opt['HealthCheckAfter'] -and -not $Ctx.DryRun) {
        $Ctx.PostApply = $true
        Invoke-Step 'Health check' { Invoke-HealthCheck }
        # A run whose own health check fails must not end with "Finished without errors" and exit code 0.
        if ($script:Health.FAIL -gt 0) { $Ctx.Failures++; Write-Log "The health check after the run reported $($script:Health.FAIL) failure(s)." 'ERROR' }
    }
}

# Options -Reapply leaves alone: running them again would undo choices made since the run (startup entries, pins,
# desktop shortcuts, app permissions, installed software), or they are one shot actions (cleanup, heap reset, NVIDIA
# profile import). PauseStopsUpdateTasks: Windows turns those tasks back on at every start; NoAutoUpdate covers them.
$ReapplyLeavesAlone = @('Packages', 'ToolPackages', 'ReservedStorageOff', 'ComponentCleanup', 'ReapplyTask', 'RunKeys', 'ClearStartPins', 'ClearDesktopIcons', 'HideAllDesktopIcons', 'PrivacyDenials',
    'TempCleanup', 'UpdateCacheCleanup', 'EnableSystemRestore', 'FaultTolerantHeap', 'NvidiaProfile', 'NvidiaReBar',
    'NvidiaTelemetryStrip', 'PauseStopsUpdateTasks')

function Set-ReapplyOptions {
    # The options of the earlier run, minus those -Reapply leaves alone and those named with -Skip. Options this
    # version has that the run did not know stay off: they are new choices, not drift. Returns what was left out.
    param($Run, [string[]]$SkipNames = @())
    $saved = @($Run.Options.PSObject.Properties | ForEach-Object { $_.Name })
    $newOptions = @($OptionInfo.Keys | Where-Object { $saved -notcontains $_ })
    foreach ($k in @($OptionInfo.Keys)) { $Opt[$k] = $false }
    foreach ($p in $Run.Options.PSObject.Properties) { if ($Opt.ContainsKey($p.Name)) { $Opt[$p.Name] = [bool]$p.Value } }
    $left = @($ReapplyLeavesAlone | Where-Object { $Opt[$_] })
    foreach ($n in $left) { $Opt[$n] = $false }
    foreach ($name in @($SkipNames | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
        $match = $OptionInfo.Keys | Where-Object { $_ -ieq $name } | Select-Object -First 1
        if (-not $match) { throw "Unknown option '$name'. Run with -ListOptions to see the valid names." }
        $Opt[$match] = $false
    }
    return [pscustomobject]@{ LeftAlone = $left; New = $newOptions }
}

function Invoke-Reapply {
    # Big Windows updates set some values back, register removed tasks and services again and reinstall apps. This
    # runs the apply steps again in two passes: the first only lists what drifted (every primitive skips what is
    # still as the run left it), the second puts back just that, through the journal, so -Revert still restores the
    # originals of the first run. No restore point, no power plan, no Defender switch: those are not drift.
    $run = $script:State.Run
    if (-not $run) { Write-Log "No earlier run is recorded in $StateFile, so there is nothing to put back. Run the script normally first." 'WARN'; return }
    $sel = Set-ReapplyOptions -Run $run -SkipNames $Skip
    $script:TaskMode = if ($run.TaskMode) { [string]$run.TaskMode } else { 'None' }
    if ($script:TaskMode -eq 'Delete' -and @($script:State.Tasks).Count -eq 0) { $script:TaskMode = 'None' }
    $script:PowerProfile = 'Off'; $script:PowerMode = 'Keep'; $script:Defender = 'Keep'; $script:WantNvidia = $false
    # Runs from before ServiceMode was recorded: an exported service key means the services were deleted.
    $script:ServiceMode = 'Disable'
    if ($run.PSObject.Properties['ServiceMode'] -and $run.ServiceMode -eq 'Delete') { $script:ServiceMode = 'Delete' }
    elseif (@($script:State.KeyBackups | Where-Object { $_.Path -like "$ServicesRoot\*" }).Count -gt 0) { $script:ServiceMode = 'Delete' }
    if ($run.PauseDays) { $script:PauseDays = [int]$run.PauseDays }
    if ($run.SkipRegGroup) { $script:SkipRegGroup = @($run.SkipRegGroup) }
    Write-Log "Reapply: putting back what changed since the run on $($run.When)."
    if ($sel.LeftAlone.Count -gt 0) { Write-Log "  Left alone (running them again would undo choices made since, or they run once): $($sel.LeftAlone -join ', ')" }
    if ($sel.New.Count -gt 0) { Write-Log "  Options the earlier run did not have, not applied (run normally to add them): $($sel.New -join ', ')" }
    if (-not (Invoke-Preflight -Strict)) { Exit-Run 3 "Refused by the pre flight check(s) $(@($script:PreflightResults | Where-Object { $_.Status -eq 'BLOCK' } | ForEach-Object { $_.Check }) -join ', ')." }

    $realRun = -not $Ctx.DryRun
    $Ctx.Reapply = $true
    $Ctx.DryRun = $true
    $Ctx.DryRunCount = 0
    $healthAfter = $Opt['HealthCheckAfter']
    $Opt['HealthCheckAfter'] = $false
    Write-Log 'Pass 1: looking for settings that drifted. Nothing is changed in this pass; each DRY RUN line below is one drifted item.'
    Invoke-ApplySteps
    $drift = $Ctx.DryRunCount
    $Ctx.DryRun = -not $realRun
    $Opt['HealthCheckAfter'] = $healthAfter
    if ($drift -eq 0) { Write-Log 'Nothing drifted: everything the run set is still in place.' 'OK'; return }
    Write-Log "$drift item(s) drifted, listed above." 'WARN'
    if (-not $realRun) { return }
    if (-not $Force) {
        $answer = Read-Host "Put these $drift item(s) back? Type YES to continue"
        if ($answer -cne 'YES') { Write-Log 'Cancelled, nothing was changed.' 'WARN'; Exit-Run 2 'The reapply was not confirmed.' }
    }
    Write-Log 'Pass 2: putting the drifted items back.'
    Invoke-ApplySteps
    Save-State
}

# Updates that are not Windows itself: Defender definitions (daily) and platform, the malicious software removal tool.
$UpdateKbsNotWindows = @('KB2267602', 'KB4052623', 'KB890830')

function Test-WindowsUpdateMessage {
    # True for the installation event of a Windows update (it names a KB); Store apps and the KBs above do not count.
    param([string]$Message)
    $kbs = @([regex]::Matches($Message, 'KB\d{6,8}') | ForEach-Object { $_.Value.ToUpperInvariant() })
    if ($kbs.Count -eq 0) { return $false }
    return @($kbs | Where-Object { $UpdateKbsNotWindows -notcontains $_ }).Count -gt 0
}

function Get-LastUpdateInstall {
    # When Windows Update last installed a Windows update, from its own event (19, installation successful), or $null.
    $events = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WindowsUpdateClient'; Id = 19 } -MaxEvents 300 -ErrorAction SilentlyContinue)
    foreach ($e in $events) { if (Test-WindowsUpdateMessage $e.Message) { return $e.TimeCreated } }
    return $null
}

function Test-HealthDrift {
    # After a run, updates are what undoes tweaks. Point at -Reapply when one installed since and something drifted.
    if (-not $Ctx.AppliedAt) { return }
    $last = Get-LastUpdateInstall
    if (-not $last -or $last -le $Ctx.AppliedAt) { Write-Health 'PASS' 'Drift' 'No Windows update installed since the run.'; return }
    $msg = "Windows Update installed a Windows update on $($last.ToString('yyyy-MM-dd HH:mm')), after the run on $($Ctx.AppliedAt.ToString('yyyy-MM-dd HH:mm'))."
    if ($script:Health.WARN -gt 0 -or $script:Health.FAIL -gt 0) { Write-Health 'WARN' 'Drift' "$msg Updates can set tweaks back; run -Reapply -DryRun to list what changed, then -Reapply to put it back." }
    else { Write-Health 'INFO' 'Drift' "$msg Nothing above looks changed by it." }
}

# -Revert -Only: what the journal can undo per option. Registry values and keys, service start values and tasks carry
# the option that changed them; these other options keep their own records and are undone here as well.
$RevertOnlyExtra = @{ TelemetryHosts = 'Hosts'; RazerAsusHosts = 'Hosts'; TimerResolution = 'TimerService'; LegacyFeatures = 'Features'; HypervisorFeatures = 'Features'; PauseUpdates = 'PauseEndTask'; ReapplyTask = 'ReapplyTask'
    DisableHibernate = 'Hibernate'; MemoryCompression = 'MemCompress'; SleepStudy = 'SleepStudy'; PasswordExpiry = 'PwAge'
    ClearDesktopIcons = 'DesktopIcons'; ClearStartPins = 'StartPins'; IPv4Only = 'NetBindings'; ReservedStorageOff = 'ReservedStorage'
    PrivacyDenials = 'ConsentDb'; MouseAccel = 'Mouse' }

function Get-OptionChanges {
    # From journal lines: the registry values, key exports and tasks that the named options changed. A value another
    # option changed as well is left out and listed as shared: undoing it would undo that option too.
    param([string[]]$Options, [object[]]$Lines)
    $owners = @{}
    $byTarget = [ordered]@{}
    foreach ($e in @($Lines | Where-Object { $_.Op -eq 'Change' -and $_.PSObject.Properties['Option'] -and $_.Option })) {
        $id = "$($e.Kind)|$($e.Target)"
        if (-not $owners.ContainsKey($id)) { $owners[$id] = @() }
        if ($owners[$id] -notcontains $e.Option) { $owners[$id] += $e.Option }
        if (($Options -contains $e.Option) -and -not $byTarget.Contains($id)) { $byTarget[$id] = $e }
    }
    $result = [pscustomobject]@{ Registry = @(); Keys = @(); Tasks = @(); Shared = @() }
    foreach ($id in $byTarget.Keys) {
        $e = $byTarget[$id]
        $others = @($owners[$id] | Where-Object { $Options -notcontains $_ })
        if ($others.Count -gt 0) { $result.Shared += "$($e.Target) (also set by $($others -join ', '))"; continue }
        switch ($e.Kind) {
            'Registry' { $result.Registry += [pscustomobject]@{ Path = $e.Before.Path; Name = $e.Before.Name } }
            'RegistryKey' { $result.Keys += [string]$e.Before }
            'Task' { $result.Tasks += $e.Before }
        }
    }
    return $result
}

function Invoke-RevertOptions {
    # Undoes only the named options, from the journal of the current cycle, and keeps everything else as it is.
    param([string[]]$Names)
    if (-not (Test-Path -LiteralPath $JournalFile)) { Write-Log "No change journal at $JournalFile, so single options cannot be undone. Use -Revert without -Only." 'WARN'; return }
    $options = @(foreach ($n in @($Names | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })) { Resolve-OptionNames -Name $n })
    $options = @($options | Select-Object -Unique)
    $lines = @(foreach ($text in [IO.File]::ReadAllLines($JournalFile)) { if ($text.Trim()) { try { $text | ConvertFrom-Json } catch { } } })
    $sel = Get-OptionChanges -Options $options -Lines $lines
    Write-Log "Undoing only: $($options -join ', ') ($($sel.Registry.Count) registry value(s), $($sel.Keys.Count) deleted key(s), $($sel.Tasks.Count) task(s))."
    Invoke-Step "Revert options ($($options -join ', '))" {
        foreach ($r in $sel.Registry) {
            $orig = @($script:State.Registry | Where-Object { $_.Path -ieq $r.Path -and $_.Name -eq $r.Name } | Select-Object -First 1)
            if ($orig.Count -gt 0) { Restore-RegValue -Entry $orig[0] }
        }
        foreach ($f in $sel.Keys) {
            if (-not (Test-Path -LiteralPath $f)) { Write-Log "Registry key backup $f is missing." 'WARN'; continue }
            $null = & cmd.exe /d /c "reg.exe import `"$f`" >nul 2>&1"
            if ($LASTEXITCODE -ne 0) { Write-Log "Could not import $f (reg.exe exit $LASTEXITCODE)" 'WARN' }
        }
        if ($sel.Tasks.Count -gt 0) { Restore-Tasks -Tasks $sel.Tasks }
        foreach ($o in $options) {
            switch ($RevertOnlyExtra[$o]) {
                'Hosts' {
                    $name = if ($o -eq 'TelemetryHosts') { 'telemetry' } else { 'razer-asus' }
                    Write-HostsFile -Text (Remove-HostsText -Text ([IO.File]::ReadAllText($HostsPath)) -Name $name)
                    Write-Log "Hosts block removed: $name" 'OK'
                }
                'TimerService' { if ($script:State.TimerService) { Remove-TimerResolutionService } }
                'PauseEndTask' { Remove-PauseEndTask }
                'ReapplyTask' { Remove-ReapplyTask }
                'Hibernate' { if ($script:State.Hibernate -eq $true) { Restore-Hibernation } }
                'MemCompress' { if ($script:State.MemCompress -eq $true) { Restore-MemoryCompression } }
                'SleepStudy' { if ($script:State.SleepStudy -ne $false) { Restore-SleepStudy } }
                'PwAge' { if ($script:State.PwAge -ne $false) { Restore-PasswordExpiry } }
                'DesktopIcons' { if (@($script:State.DesktopMoved).Count -gt 0) { Restore-DesktopIcons } }
                'StartPins' { if ($script:State.StartLayout) { Restore-StartPins } }
                'NetBindings' { if (@($script:State.NetBindings).Count -gt 0) { Restore-NetBindings } }
                'ReservedStorage' { if ($script:State.ReservedStorage -eq $true) { Restore-ReservedStorage } }
                'ConsentDb' { if ($script:State.ConsentDb) { Restore-ConsentDatabase } }
                'Mouse' { Sync-MouseSettings }
                'Features' {
                    $f = @($script:State.Features | Where-Object { $FeatureGroups[$o] -contains $_ })
                    if ($f.Count -gt 0) { Set-FeatureState -Names $f -Enable $true }
                }
            }
        }
    }
    foreach ($s in $sel.Shared) { Write-Log "Kept, because another option you did not name set it too: $s" 'WARN' }
    if ($Ctx.ShellDirty) { Update-UserVisuals }
    $untracked = @($options | Where-Object { -not $RevertOnlyExtra.ContainsKey($_) -and $NotRevertedAlone -contains $_ })
    if ($untracked.Count -gt 0) { Write-Log "Not undone on their own (only the full -Revert, or nothing, undoes them): $($untracked -join ', ')." 'WARN' }
    # The health check must stop expecting what was undone; a later full -Revert still has every original.
    if ($script:State.Run) {
        $run = $script:State.Run
        foreach ($o in $options) { if ($run.Options.PSObject.Properties[$o]) { $run.Options.$o = $false } }
        Set-StateValue -Name 'Run' -Value $run
    }
    Save-State
    Write-Log 'Restart Windows so the restored services and policies take effect.'
}

# Options whose changes are not in the journal per option: power plan, Defender switches, app removal, cleanup and the
# like. -Revert -Only says so instead of pretending.
$NotRevertedAlone = @('Packages', 'ToolPackages', 'ComponentCleanup', 'Debloat', 'RemoveQuickAssist', 'RemoveOneDrive', 'RemoveEdge', 'NvidiaProfile', 'NvidiaReBar', 'NvidiaTelemetryStrip',
    'FaultTolerantHeap', 'TempCleanup', 'UpdateCacheCleanup', 'EnableSystemRestore', 'RestartExplorer', 'HealthCheckAfter')

function Invoke-Revert {
    # A run that stopped before its first save has only the journal; Import-State rebuilt the state from it.
    if (-not (Test-Path -LiteralPath $StateFile) -and -not (Test-Path -LiteralPath $JournalFile)) { Write-Log "No state file at $StateFile and no journal. Nothing to revert." 'WARN'; return }
    Write-Log 'Reverting recorded changes.'
    # Deleted keys first, recorded values after: a key exported by a later run (ServiceMode Delete after a run that
    # disabled the service) holds the changed value, so the original recorded before it must be written last.
    Invoke-Step 'Restore deleted registry keys' { Restore-KeyBackups }
    Invoke-Step 'Restore registry values' {
        # Newest first, so if one value was recorded twice (an older state file used other key spellings) the
        # earliest, original snapshot is written last and wins.
        $entries = @($script:State.Registry)
        [array]::Reverse($entries)
        foreach ($e in $entries) {
            try { Restore-RegValue -Entry $e }
            catch { $Ctx.Failures++; Write-Log "Could not restore $($e.Path)\$(Show-RegName $e.Name). $($_.Exception.Message)" 'ERROR' }
        }
    }
    if ($script:State.CreatedKeys.Count -gt 0) { Invoke-Step 'Remove registry keys created by the run' { Remove-CreatedKeys } }
    # A running Explorer keeps its own copy of these settings and saves it over the restored values (HideIcons came back
    # as 1 a minute after the restore, VM run of 14 Nov 2026). Stop it, write them again, and Windows starts it fresh.
    $explorerValues = @($script:State.Registry | Where-Object { $_.Path -like 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer*' })
    if ($explorerValues.Count -gt 0) { Invoke-Step 'Restart Explorer with the restored settings' { Restore-ExplorerValues -Entries $explorerValues } }
    if (@($script:State.Registry | Where-Object { $_.Path -like '*\Services\W32Time\Parameters' }).Count -gt 0) { Invoke-Step 'Apply the restored time server' { Update-TimeService } }
    Invoke-Step 'Restore hosts file' {
        foreach ($name in $script:State.Hosts) {
            Write-HostsFile -Text (Remove-HostsText -Text ([IO.File]::ReadAllText($HostsPath)) -Name $name)
            Write-Log "Hosts block removed: $name" 'OK'
        }
    }
    if ($script:State.Tasks.Count -gt 0) { Invoke-Step 'Restore scheduled tasks' { Restore-Tasks } }
    if ($script:State.Features.Count -gt 0) { Invoke-Step 'Restore optional features' { Restore-Features } }
    if ($script:State.NvidiaDrs -eq $true) { Invoke-Step 'Restore NVIDIA driver settings' { Restore-NvidiaDrs } }
    Invoke-Step 'Restore power plan' { Restore-PowerPlan }
    if ($script:State.PowerOverlay) { Invoke-Step 'Restore power mode' { Restore-PowerMode } }
    if ($script:State.Hibernate -eq $true) { Invoke-Step 'Restore hibernation' { Restore-Hibernation } }
    if ($script:State.MemCompress -eq $true) { Invoke-Step 'Restore memory compression' { Restore-MemoryCompression } }
    if ($script:State.SleepStudy -ne $false) { Invoke-Step 'Restore Sleep Study logs' { Restore-SleepStudy } }
    if ($script:State.PwAge -ne $false) { Invoke-Step 'Restore password expiry' { Restore-PasswordExpiry } }
    if ($script:State.ConsentDb) { Invoke-Step 'Restore consent database' { Restore-ConsentDatabase } }
    if ($script:State.Defender -eq $true) {
        Invoke-Step 'Restore Defender preferences' { Restore-DefenderPrefs }
    }
    if ($script:State.Dep) { Invoke-Step 'Restore Data Execution Prevention' { Restore-Dep } }
    if ($script:State.TimerService) { Invoke-Step 'Remove timer resolution service' { Remove-TimerResolutionService } }
    if ($script:State.PauseEndTask) { Invoke-Step 'Remove the task that ends the update pause' { Remove-PauseEndTask } }
    if ($script:State.ReapplyTask) { Invoke-Step 'Remove the reapply task' { Remove-ReapplyTask } }
    if ($script:State.ReservedStorage -eq $true) { Invoke-Step 'Restore reserved storage' { Restore-ReservedStorage } }
    if ($script:State.NetBindings.Count -gt 0) { Invoke-Step 'Turn IPv6 back on' { Restore-NetBindings } }
    if ($script:State.StartLayout) { Invoke-Step 'Restore Start menu layout' { Restore-StartPins } }
    if ($script:State.DesktopMoved.Count -gt 0) { Invoke-Step 'Restore desktop shortcuts' { Restore-DesktopIcons } }
    if (@($script:State.Registry | Where-Object { $_.Path -like '*Control Panel\Mouse' }).Count -gt 0) { Invoke-Step 'Refresh mouse settings' { Sync-MouseSettings } }
    if ($script:State.Removed.Count -gt 0) {
        Write-Log ('Apps removed earlier (reinstall from the Store or winget if wanted): ' + (($script:State.Removed | Sort-Object -Unique) -join ', ')) 'WARN'
    }
    if ($Ctx.ShellDirty) { Update-UserVisuals }
    Invoke-Step 'Revert check' { Test-RevertResult }
    # Only a revert without failed steps puts the state away: otherwise a second -Revert must still find it.
    if ($Ctx.Failures -gt 0) {
        Write-Log "$($Ctx.Failures) revert step(s) failed, so the state is kept. Fix the cause listed above (a locked hosts file, for example) and run -Revert again." 'WARN'
        return
    }
    $archive = Join-Path $StateDir ('state.reverted-{0:yyyyMMdd-HHmmss}.json' -f (Get-Date))
    # A state rebuilt from the journal alone was never saved; the journal is archived either way.
    if (Test-Path -LiteralPath $StateFile) { Move-Item -LiteralPath $StateFile -Destination $archive -Force }
    # The journal belongs to the cycle just reverted; the next run starts a new one.
    if (Test-Path -LiteralPath $JournalFile) { Move-Item -LiteralPath $JournalFile -Destination ($archive -replace 'state\.reverted-', 'journal.reverted-' -replace '\.json$', '.jsonl') -Force }
    # The .bak belongs to the cycle just reverted; a later run must never fall back to it.
    Remove-Item -LiteralPath "$StateFile.bak" -Force -ErrorAction SilentlyContinue
    Write-Log "State archived to $archive"
}
#endregion

#region Entry point -----------------------------------------------------------------------
function Get-ModeConflict {
    # The one place that refuses parameter combinations, so a mode is never dropped without a word. Returns the message,
    # or $null when the combination is fine. Pure: it only looks at the flags it is given.
    param([Parameter(Mandatory)][hashtable]$Flags)
    if ($Flags.Benchmark -or $Flags.FrameBenchmark) { return 'The benchmarks moved to their own tool, with the same parameters: .\tools\Measure-Performance.ps1 (system), or .\tools\Measure-Performance.ps1 -FrameProcess game.exe (game frame times).' }
    if ($Flags.Revert -and $Flags.DryRun) { return '-DryRun is not supported together with -Revert.' }
    if ($Flags.RestoreTask -and $Flags.DryRun) { return '-RestoreTask cannot be combined with -DryRun.' }
    if ($Flags.Reapply -and $Flags.Only) { return '-Reapply uses the options of the earlier run. Leave some out with -Skip; -Only does not apply here.' }
    $modes = @('Revert', 'Reapply', 'HealthCheck', 'StartupReview', 'RestoreTask' | Where-Object { $Flags[$_] })
    if ($modes.Count -gt 1) { return "-$($modes -join ', -') are separate modes; run them one at a time." }
    return $null
}

function Assert-CanAsk {
    # A run that may ask a question cannot be unattended without -Force: with -Json nobody sees the question.
    if ($Json -and -not $Force -and -not $Ctx.DryRun) { Exit-Run 2 'A -Json run cannot answer questions. Add -Force for an unattended run.' }
}

function Invoke-ApplyMode {
    Assert-CanAsk
    # Only a hint: the defaults trade battery and security for speed, and laptops usually want the laptop profile.
    if (-not $ProfilePath -and (Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue)) {
        Write-Log "Battery detected and no profile given. The defaults favour speed over battery life and security; on a laptop consider -ProfilePath $(Join-Path $PSScriptRoot 'profiles\laptop.json')." 'WARN'
    }
    Invoke-Timed -Name 'Plan' -Block { Show-Plan }
    if (-not (Invoke-Timed -Name 'Pre flight checks' -Block { Invoke-Preflight })) { Exit-Run 3 "Refused by the pre flight check(s) $(@($script:PreflightResults | Where-Object { $_.Status -eq 'BLOCK' } | ForEach-Object { $_.Check }) -join ', ')." }
    if (-not (Confirm-Run)) { Write-Log 'Cancelled, nothing was changed.' 'WARN'; Exit-Run 2 'The run was not confirmed.' }
    Invoke-Apply
    Save-State
}

# What each mode does, keyed by Get-RunMode. Modes that end on their own call Exit-Run; the others fall through to the
# common summary below.
$ModeActions = [ordered]@{
    startupreview = { Show-StartupReview; Exit-Run 0 }
    healthcheck   = { Restore-SavedRunSettings; Invoke-HealthCheck; Exit-Run ([int]($script:Health.FAIL -gt 0)) }
    restoretask   = { Invoke-Step 'Restore selected tasks' { Restore-SelectedTasks }; Exit-Run ([int]($Ctx.Failures -gt 0)) }
    revertonly    = { Invoke-RevertOptions -Names $Only }   # -Only with -Revert names what to undo
    revert        = { Invoke-Revert }
    reapply       = { Assert-CanAsk; Invoke-Reapply }
    dryrun        = { Invoke-ApplyMode }
    apply         = { Invoke-ApplyMode }
}

$conflict = Get-ModeConflict -Flags @{
    Revert = [bool]$Revert; DryRun = [bool]$DryRun; Reapply = [bool]$Reapply; HealthCheck = [bool]$HealthCheck
    StartupReview = [bool]$StartupReview; RestoreTask = ($RestoreTask.Count -gt 0); Only = ($Only.Count -gt 0)
    Benchmark = [bool]$Benchmark; FrameBenchmark = [bool]$FrameBenchmark
}
if ($conflict) { Exit-OptionError $conflict }
Enable-StayAwake
Initialize-StateDir
# An unreadable state file ends every mode here with one clear line, before anything is changed.
try { Invoke-Timed -Name 'Load state' -Block { Import-State } }
catch { Write-Log $_.Exception.Message 'ERROR'; Exit-Run 4 $_.Exception.Message }
try { Repair-TrustedInstallerPath }
catch { $Ctx.Failures++; Write-Log $_.Exception.Message 'ERROR' }
& $ModeActions[(Get-RunMode)]

if ($Ctx.DryRun) { Write-Log 'Dry run complete. Nothing was changed.' 'OK'; Exit-Run 0 'Dry run, nothing was changed.' }
if ($Ctx.Failures -gt 0) { Write-Log "Finished with $($Ctx.Failures) failure(s) and $($Ctx.Warnings) warning(s). Review the log: $LogFile" 'WARN' }
else { Write-Log "Finished without errors ($($Ctx.Warnings) warning(s)). Log: $LogFile" 'OK' }
if (-not $Revert -and (Test-Path -LiteralPath $JournalFile)) { Write-Log "Every change with its option, value before, value after and result (OK, MISMATCH, FAILED): $JournalFile" }
Write-Log 'Restart Windows so service, policy and power changes take full effect.'
Exit-Run ([int]($Ctx.Failures -gt 0))
#endregion
