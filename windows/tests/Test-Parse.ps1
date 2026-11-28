<#
Static checks for FocusedTweaks.ps1. No admin rights needed and nothing is left changed on the machine: the tests
work in temp folders and in a scratch key under HKCU\Software\FocusedTweaksTest-<id>, and remove both again.
Run:  powershell -ExecutionPolicy Bypass -File tests\Test-Parse.ps1
Exit code 1 if any check fails.
#>
$ErrorActionPreference = 'Stop'
$script:fail = 0
function Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { Write-Host "[PASS] $Name" -ForegroundColor Green }
    else { $script:fail++; Write-Host "[FAIL] $Name $Detail" -ForegroundColor Red }
}

$path = Join-Path (Split-Path $PSScriptRoot -Parent) 'FocusedTweaks.ps1'
$errs = $null; $tokens = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errs)
Check 'Script parses without errors' ($errs.Count -eq 0) ($errs | ForEach-Object { "$($_.Extent.StartLineNumber): $($_.Message)" } | Out-String)
if ($errs.Count -gt 0) { exit 1 }

$fns = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
Check 'Functions found' ($fns.Count -gt 50) "found $($fns.Count)"

$badVars = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $args[0].Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $args[0].Left.VariablePath.UserPath -in @('profile', 'args', 'input', 'matches', 'error', 'host', 'home', 'pid', 'pwd') }, $true))
Check 'No assignments to automatic variables' ($badVars.Count -eq 0)

$bytes = [IO.File]::ReadAllBytes($path)
Check 'UTF-8 BOM present' ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
$nonAscii = 0; for ($i = 3; $i -lt $bytes.Length; $i++) { if ($bytes[$i] -gt 127) { $nonAscii++ } }
Check 'ASCII only after the BOM' ($nonAscii -eq 0) "$nonAscii non ASCII bytes"
$text = [Text.Encoding]::UTF8.GetString($bytes)
Check 'CRLF line endings only' (($text -replace "`r`n", '') -notmatch "`n")
Check 'No state entry named Keys (shadows the hashtable property)' ($text -notmatch '\$script:State\.Keys\b')

# Load the data blocks and the pure helper functions, then test them
$wantedFns = 'Restore-Hibernation', 'Restore-MemoryCompression', 'Restore-SleepStudy', 'Restore-PasswordExpiry', 'Restore-ConsentDatabase', 'Resolve-OptionNames', 'Get-TcpLatencyTweaks', 'Set-TcpLatency', 'Get-ReservedStorageState', 'Disable-ReservedStorage', 'Restore-ReservedStorage', 'Clear-ComponentStore', 'Register-ReapplyTask', 'Remove-ReapplyTask', 'Test-DisabledServiceEvent', 'Initialize-StateDir', 'Restore-ExplorerValues', 'Invoke-Timed', 'Get-FeaturesNotBackOn', 'Get-EnabledFeatureNames', 'Get-TaskIndex', 'Get-TaskSchedulerService', 'Get-TaskFolderDirect', 'Export-TaskXmlDirect', 'Set-FeatureState', 'Get-TaskMissingAccount', 'Split-RegPath', 'Open-RegKey', 'Get-RegSnapshot', 'Write-RegRaw', 'Remove-RegKey', 'ConvertTo-StoredRecord', 'ConvertFrom-StoredRecord', 'Add-StateItem', 'Invoke-JournalEvent', 'Add-JournalEvents', 'Set-StateValue', 'Add-StateRecord', 'New-ChangeResult', 'Import-Journal', 'Undo-CreatedKey', 'Test-RollbackSafe', 'Undo-FailedStep', 'Invoke-Step', 'Get-MissingKeyEvents', 'New-RegChangeEvents', 'Format-RegIntent', 'Complete-RegChange', 'Remove-CreatedKeys', 'Set-RegValue', 'Remove-RegValueRaw', 'Remove-RegValue', 'Invoke-AsTI', 'Install-RuntimePackages', 'Restore-RegValue', 'Restore-KeyBackups', 'Test-RegValueNow', 'Format-RegValueShort', 'Show-RegName', 'Get-TaskRecord', 'Save-DefenderPrefs', 'Restore-DefenderPrefs', 'ConvertFrom-DmtfDate', 'Test-RestorePointSince', 'Invoke-Checkpoint', 'New-SafetyRestorePoint', 'Confirm-NoRestorePoint', 'Get-ManagedReasons', 'Get-PreflightResults', 'Test-MdmProvider', 'Get-RunMode', 'Get-RunResult', 'Get-OptionErrorResult', 'Get-SecurityTradeoffs', 'Get-TimerSkipReason', 'Test-HagsDriverSupport', 'Test-MemoryCompressionTarget', 'Test-WindowsRewritten', 'Remove-ServiceKey', 'Test-ServiceKeyDeletedByRun', 'Get-OneDriveState', 'Remove-OneDrive', 'Set-TweakList', 'Test-RegValueIs', 'Set-ReapplyOptions', 'Get-EdgeState', 'Get-EdgeRemovalBlock', 'Test-StartupKept', 'Remove-StartupEntries', 'Get-OptionChanges', 'Test-WindowsUpdateMessage', 'Get-PauseExpiry', 'Get-ModeConflict', 'Test-AccessDenied', 'Save-State', 'Read-StateFile', 'Import-State', 'Import-RunProfile', 'Resolve-Options', 'Get-Windows10Notice', 'Get-EditionVerdict', 'Get-PolicyTweaks', 'Get-EditionReport', 'Test-ServiceStartChanged', 'Test-RecordedFirst', 'ConvertTo-PsLiteral','Test-ProtectedPath','Test-ReparsePoint', 'Get-CleanupTree', 'Remove-CleanupEntry', 'Clear-FolderContents', 'Test-DryRun','New-Tweak','ConvertFrom-RegHex', 'ConvertFrom-RegText', 'Get-RegGroupOption', 'Get-RegOpOption', 'Test-NameMatch', 'ConvertTo-FullRegPath', 'ConvertTo-StoredValue', 'ConvertFrom-StoredValue', 'Format-TiRegAdd', 'Get-GuidFromText', 'Remove-HostsText', 'Remove-QuickAssist', 'Remove-AllScheduledTasks', 'Set-UpdatePolicies', 'Register-PauseEndTask', 'Invoke-Preflight'
foreach ($n in $wantedFns) { $f = $fns | Where-Object { $_.Name -eq $n } | Select-Object -First 1; . ([scriptblock]::Create($f.Extent.Text)) }
$wantedVars = '$CrossDeviceResumeRegs', '$SvcHostGroupingRegs', '$Short8dot3Regs', '$TcpInterfacesKey', '$ReapplyTaskPath', '$ReapplyTaskName', '$PackageIds', '$ToolPackageIds', '$NvidiaOnlyPackages', '$ShellComfortRegs', '$PauseEndTaskPath', '$PauseEndTaskName', '$UpdateKbsNotWindows', '$NotRevertedAlone', '$RevertOnlyExtra', '$WindowsAIRegs', '$VendorServicesDisable', '$VendorServicesManual', '$StartupKeepBuiltIn', '$ReapplyLeavesAlone', '$NoAutoUpdateRegs', '$ServicesRoot', '$EdgeBackgroundRegs', '$OneDriveRegs', '$WindowsRewrittenValues', '$WindowsManagedTasks', '$BuiltInMdmProviders', '$MemoryCompressionMinGB', '$EvidenceTiers', '$ExitCodes', '$PreflightChecks', '$StateVersion', '$script:Hives', '$UpstreamRegText', '$EditionRules', '$EditionFullPolicy', '$BiometricsRegs', '$TelemetryRegs', '$ServiceGroups', '$TelemetryDomains', '$RazerDomains', '$AsusDomains', '$MouseProfiles', '$DriverExclusionRegs', '$SecurityUpdatesRegs', '$PauseRegs', '$UpdateClassifications', '$OptionInfo', '$AppsToRemove', '$KeepApps', '$EmptyStartLayout', '$PowerProfiles', '$UsbSuspendGuid', '$DefenderQuietRegs', '$MitigationRegs', '$TimerGlobalRegs', '$TimerServiceSource', '$NetPowerKeywords', '$NetEeeKeywords', '$DeviceEnumRoots', '$DevicePowerValues', '$MpoRegs', '$FastShutdownRegs', '$TimeServerRegs', '$MenuKillRegs', '$MenuRestartExplorerRegs', '$TakeOwnFile', '$TakeOwnDir', '$MenuTakeOwnershipRegs', '$PowerOverlayNames', '$KnownStuckValues', '$LockScreenRegs', '$BlockedExt', '$MenuBlocks', '$MenuRunAsAdminRegs', '$NvmeRegs', '$TaskKeepBuiltIn', '$FeatureGroups'
$assigns = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $args[0].Left.Extent.Text -in $wantedVars }, $true)
foreach ($a in $assigns) { Invoke-Expression $a.Extent.Text }
# The run context the functions read, built from the script's own definition (a dry run is off in the tests).
$DryRun = $false
Invoke-Expression ($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $args[0].Left.Extent.Text -eq '$Ctx' }, $true) | Select-Object -First 1).Extent.Text

# The benchmarks live in tools/Measure-Performance.ps1: load their functions and data from there.
$perfPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\Measure-Performance.ps1'
$perfErrs = $null; $perfTokens = $null
$perfAst = [System.Management.Automation.Language.Parser]::ParseFile($perfPath, [ref]$perfTokens, [ref]$perfErrs)
Check 'tools\Measure-Performance.ps1 parses without errors' ($perfErrs.Count -eq 0) ($perfErrs | ForEach-Object { "$($_.Extent.StartLineNumber): $($_.Message)" } | Out-String)
$perfText = [IO.File]::ReadAllText($perfPath)
$perfFns = $perfAst.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
foreach ($n in 'Get-Stats', 'Test-VirtualMachine', 'Get-BenchmarkComparison', 'Get-ActivePlanName', 'Test-BenchmarkBusy', 'Get-BootTimesSinceBoot', 'Get-Percentile', 'Read-PresentMonCsv', 'Get-FrameStats') { $f = $perfFns | Where-Object { $_.Name -eq $n } | Select-Object -First 1; . ([scriptblock]::Create($f.Extent.Text)) }
$perfVars = '$BenchmarkBusyPercent', '$PresentMonVersion', '$PresentMonSha256', '$PresentMonUrl', '$FramePauseMs', '$FrameTrimSeconds'
foreach ($a in $perfAst.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $args[0].Left.Extent.Text -in $perfVars }, $true)) { Invoke-Expression $a.Extent.Text }
Check 'Benchmarks: FocusedTweaks no longer holds them and points at the tool; the tool keeps the same parameters' ($text -notmatch 'function Invoke-Benchmark' -and $text -notmatch 'function Invoke-FrameBenchmark' -and $text -match 'The benchmarks moved to their own tool' -and $perfText -match '\[int\]\$FrameRuns = 3' -and $perfText -match '\[string\]\$BenchmarkBaseline' -and $perfText -match 'Initialize-StateDir')

$ops = ConvertFrom-RegText -Text $UpstreamRegText
$src = ($UpstreamRegText -replace "`r", '') -split "`n"
$valueLines = @($src | Where-Object { $_ -match '^(?:"(?:[^"\\]|\\.)*"|@)=' }).Count
Check 'Registry parser: every value line becomes an operation' (@($ops | Where-Object { $_.Action -ne 'DeleteKey' }).Count -eq $valueLines)
Check 'Registry parser: every key deletion is kept' (@($ops | Where-Object { $_.Action -eq 'DeleteKey' }).Count -eq @($src | Where-Object { $_ -match '^\[-' }).Count)
Check 'Registry parser: no Set operation without a type' (@($ops | Where-Object { $_.Action -eq 'Set' -and -not $_.Type }).Count -eq 0)
Check 'Excluded by default: core isolation, lock, sleep, hibernate groups map to their own options' ((Get-RegGroupOption 'Disable core isolation (VBS)') -eq 'CoreIsolation' -and (Get-RegGroupOption 'Disable lock') -eq 'HideLockOption' -and (Get-RegGroupOption 'Disable sleep') -eq 'HideSleepOption' -and (Get-RegGroupOption 'Disable hibernate') -eq 'RegHibernateOff')

$conflicts = @(); foreach ($g in $ServiceGroups.Keys) { if (-not $OptionInfo.Contains($g)) { $conflicts += $g } }
Check 'Every service group has an option' ($conflicts.Count -eq 0) ($conflicts -join ', ')
# Hard rule 3c: every option has a line in the health check, or is named here as having nothing to verify afterwards.
$healthText = [IO.File]::ReadAllText((Join-Path $PSScriptRoot '../src/17-health-check.ps1'))
$noHealthLine = @(
    'ComponentCleanup'   # one-shot DISM component store cleanup: nothing left to verify
    'TempCleanup'        # one-shot deletion of temp files
    'UpdateCacheCleanup' # one-shot deletion of the Windows Update download cache
    'RestartExplorer'    # one-shot action: restarts Explorer, changes no state
    'HealthCheckAfter'   # runs the health check itself
    # Known gaps: these two change the system and have no line yet (reported 28 Nov 2026). Do not add to this list;
    # add the health line and remove the entry.
    'HideAllDesktopIcons' # HideIcons value is not read back
    'EnableSystemRestore' # System Protection state is not read back
)
# Options the health check covers through a table it loops over: service groups, feature groups, right click menu blocks, upstream registry groups.
$healthTables = @($ServiceGroups.Keys) + @($FeatureGroups.Keys) + @($MenuBlocks.Keys) + @($ops | ForEach-Object { Get-RegOpOption $_ })
$noHealth = @($OptionInfo.Keys | Where-Object { $noHealthLine -notcontains $_ -and $healthTables -notcontains $_ -and $healthText -cnotmatch ('\$Opt\[\s*''' + [regex]::Escape($_) + '''\s*\]') })
Check 'Every option has a health check line or is listed as a one-shot action' ($noHealth.Count -eq 0) ($noHealth -join ', ')
$updFn = ($fns | Where-Object { $_.Name -eq 'Set-UpdatePolicies' } | Select-Object -First 1).Extent.Text
Check 'PauseUpdates: automatic update checks go off by policy (NoAutoUpdate 1), so update tasks Windows turns back on are a note, not a warning' ((@($NoAutoUpdateRegs).Count -eq 1 -and $NoAutoUpdateRegs[0].Name -eq 'NoAutoUpdate' -and [int]$NoAutoUpdateRegs[0].Value -eq 1 -and $NoAutoUpdateRegs[0].Path -like '*\Policies\Microsoft\Windows\WindowsUpdate\AU') -and $updFn -match 'Set-TweakList \$NoAutoUpdateRegs' -and $text -match "Test-HealthTweakTable -Label 'Automatic update checks off' -Tweaks \`$NoAutoUpdateRegs" -and $text -match "Write-Health 'INFO' 'Tasks' .+With automatic updates off \(NoAutoUpdate\)")
$neverVendor = 'LITSSVC', 'IBMPMSVC', 'LPlatSvc', 'TPHKLOAD', 'LenovoAICCLoader', 'LenovoBrightCtrl', 'ipfsvc', 'IntelAudioService', 'cplspcon', 'jhi_service'
Check 'VendorServices: off by default, on in laptop.json, and never touches thermal, power, Fn key, audio or display services' (-not $OptionInfo['VendorServices'][0] -and @($VendorServicesDisable + $VendorServicesManual | Where-Object { $neverVendor -contains $_ }).Count -eq 0 -and (Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'profiles\laptop.json') -Raw | ConvertFrom-Json).Enable -contains 'VendorServices')
$aiNames = @($WindowsAIRegs | ForEach-Object { "$($_.Path)|$($_.Name)=$($_.Value)" })
Check 'WindowsAIOff: Copilot, Recall snapshots and Click to Do also off per user (as Microsoft documents them), the Edge sidebar hidden' ($OptionInfo['WindowsAIOff'][0] -and $aiNames -contains 'HKCU\Software\Policies\Microsoft\Windows\WindowsCopilot|TurnOffWindowsCopilot=1' -and $aiNames -contains 'HKCU\Software\Policies\Microsoft\Windows\WindowsAI|DisableAIDataAnalysis=1' -and $aiNames -contains 'HKCU\Software\Policies\Microsoft\Windows\WindowsAI|DisableClickToDo=1' -and $aiNames -contains 'HKLM\SOFTWARE\Policies\Microsoft\Edge|HubsSidebarEnabled=0')
Check 'SvcAggressive is off by default and holds notifications, data usage and AutoPlay' (-not $OptionInfo['SvcAggressive'][0] -and ((@($ServiceGroups['SvcAggressive']) | Sort-Object) -join ',') -eq 'DusmSvc,ShellHWDetection,WpnService,WpnUserService')
Check 'SvcBackground is on by default and holds the seven background helpers the owner chose' ($OptionInfo['SvcBackground'][0] -and ((@($ServiceGroups['SvcBackground']) | Sort-Object) -join ',') -eq 'cbdhsvc,InventorySvc,iphlpsvc,LanmanServer,OneSyncSvc,PcaSvc,TrkWks')
Check 'Bluetooth, printing and radio services are kept by default' (-not $OptionInfo['SvcBluetooth'][0] -and -not $OptionInfo['SvcPrinting'][0] -and -not $OptionInfo['SvcRadio'][0])
Check 'Delivery Optimization and core isolation are disabled by default (maximum performance)' ($OptionInfo['SvcDeliveryOpt'][0] -and $OptionInfo['CoreIsolation'][0])
Check 'Hard floor: SSD retrim, automatic maintenance and display scaling are left alone by default' (-not $OptionInfo['SvcDefrag'][0] -and -not $OptionInfo['NoAutoMaintenance'][0] -and -not $OptionInfo['ForceDpi100'][0])
Check 'Hard floor: DPI and maintenance groups map to their own options' ((Get-RegGroupOption '100% DPI scaling') -eq 'ForceDpi100' -and (Get-RegGroupOption 'Disable fix scaling for apps') -eq 'ForceDpi100' -and (Get-RegGroupOption 'Disable automatic maintenance') -eq 'NoAutoMaintenance')
$owned = @{ 'Turn off enhance pointer precision' = 'MouseAccel'; 'Disable notifications' = 'NotificationSettings'; 'Disable sleep study' = 'SleepStudy'; 'Disable background apps global' = 'PrivacyDenials'; 'Disable fault tolerant heap' = 'FaultTolerantHeap'; 'Disable delivery optimization' = 'SvcDeliveryOpt' }
$wrong = @($owned.Keys | Where-Object { (Get-RegGroupOption $_) -ne $owned[$_] })
$missingGroups = @($owned.Keys | Where-Object { $UpstreamRegText -notmatch ('(?m)^; ' + [regex]::Escape($_) + '\s*$') })
Check 'Upstream groups that duplicate an option belong to that option' ($wrong.Count -eq 0 -and $missingGroups.Count -eq 0) (@($wrong) + @($missingGroups) -join ', ')
$featureConflicts = @($FeatureGroups.Keys | Where-Object { -not $OptionInfo.Contains($_) })
Check 'Feature groups have options; hypervisor features are kept by default, legacy ones removed' ($featureConflicts.Count -eq 0 -and $OptionInfo['LegacyFeatures'][0] -and -not $OptionInfo['HypervisorFeatures'][0]) ($featureConflicts -join ', ')
Check 'Hard floor: time sync, Defrag, TPM and BitLocker tasks are never deleted' ((Test-NameMatch '\Microsoft\Windows\Time Synchronization\SynchronizeTime' $TaskKeepBuiltIn) -and (Test-NameMatch '\Microsoft\Windows\Defrag\ScheduledDefrag' $TaskKeepBuiltIn) -and (Test-NameMatch '\Microsoft\Windows\TPM\Tpm-Maintenance' $TaskKeepBuiltIn) -and (Test-NameMatch '\Microsoft\Windows\BitLocker\BitLocker MDM policy Refresh' $TaskKeepBuiltIn))
# A-03: TaskMode Delete stays the default, so protection and updaters are on the built-in keep list instead.
$keptTasks = '\Microsoft\Windows\Windows Defender\Windows Defender Scheduled Scan', '\Microsoft\Windows\Windows Defender\Windows Defender Cache Maintenance',
'\Microsoft\Windows\SystemRestore\SR', '\Microsoft\Windows\CertificateServicesClient\UserTask', '\MicrosoftEdgeUpdateTaskMachineCore{0A1B2C3D-0000-0000-0000-000000000000}',
'\MicrosoftEdgeUpdateTaskMachineUA{0A1B2C3D-0000-0000-0000-000000000000}', '\GoogleUpdateTaskMachineCore{0A1B2C3D-0000-0000-0000-000000000000}',
'\GoogleSystem\GoogleUpdater\GoogleUpdaterTaskSystem140.0.7339.0{0A1B2C3D-0000-0000-0000-000000000000}', '\Mozilla\Firefox Background Update 308046B0AF4A39CB'
$notKept = @($keptTasks | Where-Object { -not (Test-NameMatch $_ $TaskKeepBuiltIn) })
Check 'Task keeps: Defender, System Restore, certificate services and the Edge, Google and Firefox updaters are never deleted' ($notKept.Count -eq 0) ($notKept -join ', ')
$stillDeleted = '\Mozilla\Firefox Default Browser Agent 308046B0AF4A39CB', '\Microsoft\Windows\Application Experience\ProgramDataUpdater', '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator', '\Microsoft\Windows\SystemRestore\Other'
$wronglyKept = @($stillDeleted | Where-Object { Test-NameMatch $_ $TaskKeepBuiltIn })
Check 'Task keeps: telemetry tasks next to them (Firefox Default Browser Agent, CEIP, compatibility) are still deleted' ($wronglyKept.Count -eq 0 -and $OptionInfo -and (Get-Content -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\Explain-Processes.ps1') -Raw) -notmatch 'runs from its scheduled task anyway') ($wronglyKept -join ', ')
# A-14: the -RestoreTask examples must name tasks a run can delete or disable, never a path on the keep list.
$readmeText = [IO.File]::ReadAllText((Join-Path (Split-Path $PSScriptRoot -Parent) 'README.md'))
$restoreExamples = @([regex]::Matches($text + $readmeText, "-RestoreTask '+(\\[^'\r\n]+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
$keptExamples = @($restoreExamples | Where-Object { Test-NameMatch ($_ -replace '\*', 'AnyTask') $TaskKeepBuiltIn })
Check 'The -RestoreTask examples (help, -ListOptions hint, README) are not on the built-in keep list' ($restoreExamples.Count -ge 1 -and $keptExamples.Count -eq 0) ("found $($restoreExamples.Count); kept: $($keptExamples -join ', ')")
$mustKeep = 'Microsoft.WindowsStore', 'Microsoft.XboxGamingOverlay', 'Microsoft.GamingApp', 'Microsoft.MicrosoftEdge.Stable', 'Microsoft.Paint', 'Microsoft.Windows.Photos', 'Microsoft.WindowsCalculator', 'Microsoft.DesktopAppInstaller'
$unprotected = @($mustKeep | Where-Object { -not (Test-NameMatch $_ $KeepApps) })
Check 'Apps you wanted kept are on the keep list' ($unprotected.Count -eq 0) ($unprotected -join ', ')
$wouldRemove = @($mustKeep | Where-Object { (Test-NameMatch $_ $AppsToRemove) -and -not (Test-NameMatch $_ $KeepApps) })
Check 'None of those apps can be removed' ($wouldRemove.Count -eq 0)
Check 'USB selective suspend uses the corrected GUID' ($UsbSuspendGuid -eq '48e6b7a6-50f5-4782-a5d4-53bb8f07e226')
Check 'Mouse profiles cover 100 to 225 percent scaling' (@($MouseProfiles.Keys).Count -eq 6)
Check 'Start layout blob decodes' (([Convert]::FromBase64String(($EmptyStartLayout -join ''))).Length -gt 1000)
Check 'Binary registry values survive a round trip' ((ConvertFrom-StoredValue -Value (ConvertTo-StoredValue -Value ([byte[]](1, 171, 255)) -Kind Binary) -Kind Binary) -join ',' -eq '1,171,255')
$endTask = @($ops | Where-Object { $_.Name -eq 'TaskbarEndTask' })
Check 'End task registry value maps to its own option, on by default' ($endTask.Count -eq 1 -and (Get-RegGroupOption $endTask[0].Group) -eq 'TaskbarEndTask' -and $OptionInfo['TaskbarEndTask'][0])
foreach ($o in 'SpectreMeltdownOff', 'TimerResolution', 'FastShutdown', 'SearchIndexingOff') { Check "$o is on by default (maximum performance)" ($OptionInfo.Contains($o) -and $OptionInfo[$o][0]) }
Check 'DepOff is removed, and -Revert still restores DEP for state from runs that used it' (-not $OptionInfo.Contains('DepOff') -and $text -notmatch 'function Disable-Dep' -and $text -match "if \(\`$script:State\.Dep\) \{ Invoke-Step 'Restore Data Execution Prevention' \{ Restore-Dep \} \}")
Check 'KeepDefinitionUpdates is on by default, so Defender, which stays on, keeps current signatures (A-13)' ($OptionInfo['KeepDefinitionUpdates'][0])
foreach ($o in 'DefenderQuiet', 'NetAdapterPower', 'NetAdapterEee', 'TempCleanup', 'UpdateCacheCleanup') { Check "$o exists and is on by default" ($OptionInfo.Contains($o) -and $OptionInfo[$o][0]) }
Check 'Quiet Defender sets 8 policy values (reporting, notifications, its telemetry) and never turns protection off' (@($DefenderQuietRegs).Count -eq 8 -and @($DefenderQuietRegs | Where-Object { $_.Name -like 'DisableCoreService*' }).Count -eq 2 -and @($DefenderQuietRegs | Where-Object { $_.Name -like 'Disable*Protection*' -or $_.Name -like 'DisableRealtime*' -or $_.Name -eq 'DisableAntiSpyware' }).Count -eq 0)
Check 'Mitigation values are 3 and 3' (@($MitigationRegs | Where-Object { $_.Value -ne 3 }).Count -eq 0 -and @($MitigationRegs).Count -eq 2)
Check 'Timer service source is ASCII and names the service' (($TimerServiceSource -cmatch '^[\x00-\x7F]*$') -and $TimerServiceSource.Contains('"FocusedTimerResolution"'))
Check 'EEE and power keyword lists do not overlap' (@($NetEeeKeywords | Where-Object { $NetPowerKeywords -contains $_ }).Count -eq 0)
foreach ($o in 'DevicePowerSaving', 'TimeServerPool', 'MenuKillNotResponding', 'MenuRestartExplorer') { Check "$o exists and is on by default" ($OptionInfo.Contains($o) -and $OptionInfo[$o][0]) }
foreach ($o in 'DeviceWakeOff', 'MpoOff', 'WriteCacheFlushOff', 'BlockFeatureUpgrades', 'MenuTakeOwnership') { Check "$o exists and is off by default" ($OptionInfo.Contains($o) -and -not $OptionInfo[$o][0]) }

# Every option the code reads exists, and every option exists for a reason.
$used = @([regex]::Matches($text, "\`$Opt\['([A-Za-z0-9]+)'\]") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
$unknown = @($used | Where-Object { -not $OptionInfo.Contains($_) })
Check 'Every option the code reads is defined' ($unknown.Count -eq 0) ($unknown -join ', ')
# Options that own an upstream registry group are used through the mapping, not through a literal $Opt['Name'].
$regOps = ConvertFrom-RegText -Text $UpstreamRegText
$regOwners = @($regOps | ForEach-Object { Get-RegOpOption $_ } | Select-Object -Unique)
$unused = @($OptionInfo.Keys | Where-Object { $used -notcontains $_ -and -not $ServiceGroups.Contains($_) -and -not $FeatureGroups.Contains($_) -and -not $MenuBlocks.Contains($_) -and $regOwners -notcontains $_ })
Check 'The registry import is started from the option mapping' ($text -match '\$regOwners = @\(\$regOps \| ForEach-Object \{ Get-RegOpOption') ''
Check 'The mapping finds the owners it should (NoAutoMaintenance, ForceDpi100, CoreIsolation, TaskbarEndTask)' (@('NoAutoMaintenance', 'ForceDpi100', 'CoreIsolation', 'TaskbarEndTask' | Where-Object { $regOwners -notcontains $_ }).Count -eq 0) ($regOwners -join ', ')
Check 'Every defined option is used' ($unused.Count -eq 0) ($unused -join ', ')

Check 'Registry paths in ControlSet001 are written to CurrentControlSet' ((ConvertTo-FullRegPath 'HKLM\SYSTEM\ControlSet001\Services\X') -eq 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\X')
$diag = @($TelemetryRegs | Where-Object { $_.Path -like '*Diagtrack-Listener' -and $_.Name -eq 'Start' })
Check 'The protected Diagtrack value is recognised after path normalisation' ($diag.Count -eq 1 -and $KnownStuckValues -contains ((ConvertTo-FullRegPath $diag[0].Path) + '|Start'))
Check 'Device power values are DWord 0 or a single zero byte' (@($DevicePowerValues | Where-Object { -not (($_.Type -eq 'DWord' -and $_.Value -eq 0) -or ($_.Type -eq 'Binary' -and (@($_.Value) -join ',') -eq '0')) }).Count -eq 0)
Check 'Right click menu entries have a command' ((@($MenuKillRegs | Where-Object { $_.Path -like '*\command' -and $_.Name -eq '' }).Count -eq 1) -and (@($MenuRestartExplorerRegs | Where-Object { $_.Path -like '*\command' -and $_.Name -eq '' }).Count -eq 1))
$menuBad = @($MenuBlocks.Keys | Where-Object { -not $OptionInfo.Contains($_) -or $OptionInfo[$_][0] })
Check 'Every right click menu cleanup is an option, off by default' ($menuBad.Count -eq 0) ($menuBad -join ', ')
$blocked = @($MenuBlocks.Values | ForEach-Object { $_ } | Where-Object { $_.Path -like '*Shell Extensions\Blocked' })
Check 'Blocked shell extensions are named by a CLSID' (@($blocked | Where-Object { $_.Name -notmatch '^\{[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}\}$' }).Count -eq 0)
foreach ($o in 'MenuRunAsAdmin', 'LockScreenOff', 'IPv4Only', 'NvmeNativeDriver') { Check "$o exists and is off by default" ($OptionInfo.Contains($o) -and -not $OptionInfo[$o][0]) }
foreach ($o in 'ShellComfort', 'ToolPackages') { Check "$o exists and is on by default" ($OptionInfo.Contains($o) -and $OptionInfo[$o][0]) }
Check 'ShellComfort: every value is a DWord set to 1 under a path the script already writes elsewhere (HKCU Explorer, or HKLM and HKCU Policies)' (@($ShellComfortRegs).Count -eq 7 -and @($ShellComfortRegs | Where-Object { $_.Type -ne 'DWord' -or $_.Value -ne 1 }).Count -eq 0)
Check 'Run as administrator commands keep the file argument' (@($MenuRunAsAdminRegs | Where-Object { $_.Path -like '*\command' -and $_.Value -notmatch '%1' }).Count -eq 0)
Check 'Native NVMe driver sets 4 overrides and both Safe Mode entries' (@($NvmeRegs | Where-Object { $_.Path -like '*Overrides' }).Count -eq 4 -and @($NvmeRegs | Where-Object { $_.Path -like '*SafeBoot*' }).Count -eq 2)
Check 'Power mode names cover the default overlay' ($PowerOverlayNames['00000000-0000-0000-0000-000000000000'] -eq 'OVERLAY_SCHEME_NONE')

# Profiles: values are applied, the command line wins, unknown or invalid settings are refused.
$profileFile = Join-Path ([IO.Path]::GetTempPath()) ('ft-profile-' + [guid]::NewGuid().ToString('N') + '.json')
Set-Content -LiteralPath $profileFile -Value '{ "Enable": ["MpoOff","TimerResolution"], "TaskMode": "Disable", "PauseDays": 30 }'
$ProfilePath = $profileFile; $BoundNames = @('PauseDays'); $Enable = @(); $TaskMode = 'Delete'; $PauseDays = 365
Import-RunProfile
Check 'Profile sets lists and choices' ((@($Enable) -join ',') -eq 'MpoOff,TimerResolution' -and $TaskMode -eq 'Disable')
Check 'Command line wins over the profile' ($PauseDays -eq 365)
Set-Content -LiteralPath $profileFile -Value '{ "Bogus": 1 }'
$threw = $false; try { Import-RunProfile } catch { $threw = $true }
Check 'Profile refuses unknown settings' $threw
Set-Content -LiteralPath $profileFile -Value '{ "TaskMode": "Nuke" }'
$BoundNames = @(); $threw = $false; try { Import-RunProfile } catch { $threw = $true }
Check 'Profile refuses invalid choices' $threw
Remove-Item -LiteralPath $profileFile -Force
foreach ($file in @(Get-ChildItem -Path (Join-Path (Split-Path $PSScriptRoot -Parent) 'profiles\*.json'))) {
    $ProfilePath = $file.FullName; $BoundNames = @(); $Enable = @(); $Skip = @(); $Only = @(); $threw = ''
    try { Import-RunProfile } catch { $threw = $_.Exception.Message }
    $badNames = @(@($Enable) + @($Skip) + @($Only) | Where-Object { $_ -and -not $OptionInfo.Contains($_) })
    Check "Profile $($file.Name) loads and names real options" (-not $threw -and $badNames.Count -eq 0) "$threw $($badNames -join ', ')"
}

# What a run would really use: the option defaults, then the profile, then Resolve-Options, plus the other settings
# with the defaults of the param block for anything the profile leaves out. No profile means the plain defaults.
$paramDefaults = @{}
foreach ($p in $ast.ParamBlock.Parameters) { if ($p.DefaultValue) { $paramDefaults[$p.Name.VariablePath.UserPath] = Invoke-Expression $p.DefaultValue.Extent.Text } }
$settingNames = 'TaskMode', 'ServiceMode', 'Defender', 'PowerProfile', 'PowerMode', 'PauseDays', 'SkipRegGroup', 'TaskKeep', 'StartupKeep'
function Get-EffectiveSettings([string]$Path) {
    foreach ($n in @('Enable', 'Skip', 'Only') + $settingNames) { Set-Variable -Scope Script -Name $n -Value $paramDefaults[$n] }
    $script:BoundNames = @(); $script:CommandLineNames = @(); $script:ProfileNames = @(); $script:ProfilePath = $Path
    Import-RunProfile
    $script:Opt = @{}; foreach ($k in $OptionInfo.Keys) { $script:Opt[$k] = [bool]$OptionInfo[$k][0] }
    Resolve-Options
    $e = [ordered]@{}
    foreach ($k in $OptionInfo.Keys) { $e[$k] = [string]$script:Opt[$k] }
    foreach ($n in $settingNames) { $v = Get-Variable -Scope Script -Name $n -ValueOnly; $e[$n] = @($v) -join ',' }
    return $e
}
$profilesDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'profiles'
# A-12: the laptop profile keeps battery life and updates; tasks are deleted as on a desktop (the A-03 keeps make it safe).
$laptop = Get-EffectiveSettings (Join-Path $profilesDir 'laptop.json')
# The defaults are the maximum performance set, so desktop-max.json must give the same options. The one setting it
# may add is the power mode overlay (Best), which the defaults leave alone because they also run on laptops.
$defaults = Get-EffectiveSettings ''
$desktop = Get-EffectiveSettings (Join-Path $profilesDir 'desktop-max.json')
$diverge = @($defaults.Keys | Where-Object { $defaults[$_] -ne $desktop[$_] })
Check 'desktop-max.json equals the no-profile defaults in every option; only PowerMode (Best) may differ' (($diverge -join ',') -eq 'PowerMode' -and $desktop['PowerMode'] -eq 'Best') ("differ: $(@($diverge | ForEach-Object { '{0}: default {1}, desktop-max {2}' -f $_, $defaults[$_], $desktop[$_] }) -join '; ')")
Check 'laptop.json: power mode left alone, updates neither paused nor restricted, tasks deleted, security kept' ($laptop['PowerMode'] -eq 'Keep' -and $laptop['PauseUpdates'] -eq 'False' -and $laptop['SecurityUpdatesOnly'] -eq 'False' -and $laptop['TaskMode'] -eq 'Delete' -and $laptop['Uac'] -eq 'False' -and $laptop['SpectreMeltdownOff'] -eq 'False' -and $laptop['CoreIsolation'] -eq 'False' -and $laptop['TimerResolution'] -eq 'False')

# A-15: option lists work as an array (typed at the prompt) and as one comma separated string (powershell -File).
function Get-ResolvedOptions([string[]]$EnableList, [string[]]$SkipList, [string[]]$OnlyList = @()) {
    $script:Opt = @{}; foreach ($k in $OptionInfo.Keys) { $script:Opt[$k] = [bool]$OptionInfo[$k][0] }
    $script:Enable = $EnableList; $script:Skip = $SkipList; $script:Only = $OnlyList
    $script:CommandLineNames = @('Enable', 'Skip', 'Only'); $script:ProfileNames = @()
    Resolve-Options
    return (@($OptionInfo.Keys | Where-Object { $script:Opt[$_] } | Sort-Object) -join ',')
}
$asArray = Get-ResolvedOptions @('MpoOff', 'NvmeNativeDriver') @('Packages', 'Debloat')
$asString = Get-ResolvedOptions @('MpoOff, NvmeNativeDriver') @('Packages,Debloat')
Check 'Option lists: an array and a comma separated string give the same options' ($asArray -eq $asString -and $asArray -match '\bMpoOff\b' -and $asArray -match '\bNvmeNativeDriver\b' -and $asArray -notmatch '\bPackages\b' -and $asArray -notmatch '\bDebloat\b')
Check 'Option lists: -Only accepts a comma separated string' ((Get-ResolvedOptions @() @() @('MpoOff,NvmeNativeDriver')) -eq 'MpoOff,NvmeNativeDriver')
$threw = $false; try { [void](Get-ResolvedOptions @('MpoOff,NoSuchOption') @()) } catch { $threw = $true }
Check 'Option lists: an unknown name inside a comma list is refused' $threw

# A-16: Windows 10 gets the ESU notice, Windows 11 does not, and the run logs it.
$w10 = Get-Windows10Notice -Build 19045
Check 'Windows 10 notice names ESU, 12 October 2027 and the two update options' ($w10 -match 'ESU' -and $w10 -match '12 October 2027' -and $w10 -match 'PauseUpdates' -and $w10 -match 'SecurityUpdatesOnly')
Check 'Windows 11 gets no Windows 10 notice' ($null -eq (Get-Windows10Notice -Build 22000) -and $null -eq (Get-Windows10Notice -Build 26200))
Check 'The run logs the Windows 10 notice' ($text -match '\$windows10 = Get-Windows10Notice\r\n\s+if \(\$windows10\) \{ Write-Log \$windows10 ''WARN'' \}')

# A-09: edition awareness. Home is every Core* edition; values without a documented rule are 'unknown', never guessed.
$dc = 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\DataCollection'
$wu = 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
$verdict = { param($e, $p, $n, $v) (Get-EditionVerdict -Edition $e -Full $p -Name $n -Value $v).Verdict }
Check 'Edition: telemetry level 0 is not applicable on Home and Pro, applies on Enterprise' ((& $verdict 'Core' $dc 'AllowTelemetry' 0) -eq 'not applicable' -and (& $verdict 'Professional' $dc 'AllowTelemetry' 0) -eq 'not applicable' -and (& $verdict 'Enterprise' $dc 'AllowTelemetry' 0) -eq 'applies')
Check 'Edition: every Home edition ID is matched (Core*)' (@('Core', 'CoreN', 'CoreSingleLanguage', 'CoreCountrySpecific' | Where-Object { (& $verdict $_ $wu 'DeferQualityUpdates' 1) -ne 'not applicable' }).Count -eq 0)
Check 'Edition: update deferral applies on Pro' ((& $verdict 'Professional' $wu 'DeferQualityUpdates' 1) -eq 'applies')
Check 'Edition: a policy value without a rule is unknown on Home and Pro, never guessed' ((& $verdict 'Core' $wu 'SetAllowOptionalContent' 0) -eq 'unknown' -and (& $verdict 'Professional' $wu 'SetAllowOptionalContent' 0) -eq 'unknown' -and (& $verdict 'ProfessionalEducation' $dc 'AllowTelemetry' 0) -eq 'unknown')
Check 'Edition: values outside a Policies key are not judged' ((& $verdict 'Core' 'HKEY_CURRENT_USER\Control Panel\Mouse' 'MouseSpeed' '0') -eq 'applies')
$script:Opt = @{}; foreach ($k in $OptionInfo.Keys) { $script:Opt[$k] = $true }
$SkipRegGroup = @(); $script:Opt['BlockFeatureUpgrades'] = $false   # that option reads the live Windows version
$homeGaps = @(Get-EditionReport -Edition 'CoreSingleLanguage')
$homeIgnored = @($homeGaps | Where-Object { $_.Verdict -eq 'not applicable' } | ForEach-Object { $_.Name } | Sort-Object -Unique)
Check 'Edition report on Home lists the telemetry level and the update deferrals as not applicable' ($homeIgnored -contains 'AllowTelemetry' -and $homeIgnored -contains 'DeferFeatureUpdatesPeriodInDays' -and $homeIgnored -contains 'DeferQualityUpdates' -and @($homeGaps | Where-Object { -not $_.Honoured -and $_.Verdict -eq 'not applicable' }).Count -eq 0) ($homeIgnored -join ', ')
Check 'Edition report on Enterprise is empty' (@(Get-EditionReport -Edition 'Enterprise').Count -eq 0)
foreach ($k in $OptionInfo.Keys) { $script:Opt[$k] = $false }
Check 'Edition report is empty when no option writes a policy value' (@(Get-EditionReport -Edition 'Core').Count -eq 0)
Check 'Edition gaps are reported in the plan, the run log and the health check' ($text -match 'Not applicable on this edition: ' -and $text -match 'are not applicable on this edition, so Windows ignores them' -and $text -match "Invoke-HealthArea 'Edition' \{ Test-HealthEdition \}" -and $text -notmatch "EditionID -eq 'Core'")

# A-05: the state file is replaced atomically, the version before it is kept, and an unreadable file is handled.
$stateInit = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $args[0].Left.Extent.Text -eq '$script:State' }, $true))[0].Extent.Text
function Reset-TestState {
    Invoke-Expression $stateInit
    $script:RecordedReg = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $script:LogLines = [System.Collections.Generic.List[string]]::new()
    $script:JournalSeq = 0; $Ctx.StepId = 0; $Ctx.StepName = ''; $Ctx.JournalOption = ''; $Ctx.StopRun = $false
    $Ctx.StepEvents = [System.Collections.Generic.List[object]]::new()
    $Ctx.Failures = 0
}
function Get-JournalLines { @(Get-Content -LiteralPath $JournalFile -ErrorAction SilentlyContinue | Where-Object { $_ } | ForEach-Object { $_ | ConvertFrom-Json }) }
function Write-Log { param([string]$Message, [string]$Level = 'INFO') $script:LogLines.Add("[$Level] $Message") }
$Ctx.DryRun = $false
$StateDir = Join-Path ([IO.Path]::GetTempPath()) ('ft-state-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $StateDir -Force | Out-Null
$StateFile = Join-Path $StateDir 'state.json'
$JournalFile = Join-Path $StateDir 'journal.jsonl'
$record = { param($n) [pscustomobject]@{ Path = 'HKEY_CURRENT_USER\Software\X'; Name = $n; Existed = $true; Kind = 'DWord'; Value = 1 } }
Reset-TestState
$script:State.Registry.Add((& $record 'One')); Save-State
Check 'State: the first save writes state.json and leaves no temporary or backup file' ((Test-Path -LiteralPath $StateFile) -and -not (Test-Path -LiteralPath "$StateFile.tmp") -and -not (Test-Path -LiteralPath "$StateFile.bak"))
$script:State.Registry.Add((& $record 'Two')); Save-State
$bakCount = @((Get-Content -LiteralPath "$StateFile.bak" -Raw | ConvertFrom-Json).Registry).Count
Check 'State: a later save keeps the version before it as state.json.bak' ($bakCount -eq 1 -and @((Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json).Registry).Count -eq 2 -and -not (Test-Path -LiteralPath "$StateFile.tmp"))
$full = [IO.File]::ReadAllText($StateFile)
[IO.File]::WriteAllText($StateFile, $full.Substring(0, [int]($full.Length / 2)))   # what a crash during an in-place write left behind
Reset-TestState; Import-State
Check 'State: a truncated state.json falls back to state.json.bak and says so' ($script:State.Registry.Count -eq 1 -and $script:State.Registry[0].Name -eq 'One' -and @($script:LogLines | Where-Object { $_ -like '`[WARN`]*previous version*' }).Count -eq 1)
[IO.File]::WriteAllText("$StateFile.bak", '{ "Registry": [')
Reset-TestState; $message = ''
try { Import-State } catch { $message = $_.Exception.Message }
Check 'State: when neither file can be read the error is one clear sentence' ($message -like 'The saved state in * cannot be read*' -and $message -match 'state\.json:' -and $message -match 'state\.json\.bak:' -and $script:State.Registry.Count -eq 0)
Check 'State: an unreadable state stops every mode with exit code 4 before anything changes' ($text -match "try \{ Invoke-Timed -Name 'Load state' -Block \{ Import-State \} \}\r\ncatch \{ Write-Log \`$_\.Exception\.Message 'ERROR'; Exit-Run 4 \`$_\.Exception\.Message \}")
Check 'State: -Revert removes the backup of the cycle it reverted' ($text -match 'Remove-Item -LiteralPath "\$StateFile\.bak" -Force')
Remove-Item -LiteralPath $StateDir -Recurse -Force

# A-19 and the journal (A-01, A-02, A-04, A-06, A-11, A-17), against a scratch key under HKCU that is removed at the end.
$scratch = 'HKEY_CURRENT_USER\Software\FocusedTweaksTest-' + [guid]::NewGuid().ToString('N')
$StateDir = Join-Path ([IO.Path]::GetTempPath()) ('ft-state-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $StateDir -Force | Out-Null
$StateFile = Join-Path $StateDir 'state.json'
$JournalFile = Join-Path $StateDir 'journal.jsonl'
$realWriteRegRaw = ($fns | Where-Object { $_.Name -eq 'Write-RegRaw' } | Select-Object -First 1).Extent.Text
Reset-TestState
try {
    # First original kept: the value was 1 before the run, two writes later the record still says 1.
    Write-RegRaw -Full $scratch -Name 'V' -Value 1 -Kind 'DWord'
    Set-RegValue -Path $scratch -Name 'V' -Value 2
    Set-RegValue -Path $scratch -Name 'V' -Value 3
    Check 'Journal: a second write of a value keeps the first original' (@($script:State.Registry | Where-Object { $_.Name -eq 'V' }).Count -eq 1 -and [int]@($script:State.Registry | Where-Object { $_.Name -eq 'V' })[0].Value -eq 1 -and $Ctx.Failures -eq 0)
    $lines = Get-JournalLines
    $changes = @($lines | Where-Object { $_.Op -eq 'Change' -and $_.Target -eq "$scratch\V" })
    $results = @($lines | Where-Object { $_.Op -eq 'Result' -and $_.Target -eq "$scratch\V" })
    Check 'Journal: each write has a change line (before, after) and a result line, in that order' ($changes.Count -eq 2 -and $results.Count -eq 2 -and [int]$changes[0].Before.Value -eq 1 -and $changes[0].After -eq '2 (DWord)' -and [int]$changes[1].Before.Value -eq 2 -and $results[0].Ref -eq $changes[0].Seq -and $results[0].Seq -gt $changes[0].Seq -and $results[0].Result -eq 'OK')
    Check 'Journal: lines carry time, step and option' (@($lines | Where-Object { -not $_.T -or $null -eq $_.Step -or $null -eq $_.PSObject.Properties['Option'] }).Count -eq 0)

    # A-06 and "before the change": a write that fails still leaves its original and its announcement in the journal.
    . ([scriptblock]::Create('function Write-RegRaw { param($Full, $Name, $Value, $Kind) throw "disk on fire" }'))
    Set-RegValue -Path $scratch -Name 'W' -Value 5
    $wLines = @(Get-JournalLines | Where-Object { $_.Target -eq "$scratch\W" })
    Check 'Journal: the change line is written before the write, and a failed write is recorded as FAILED' ($Ctx.Failures -eq 1 -and $wLines.Count -eq 2 -and $wLines[0].Op -eq 'Change' -and $wLines[1].Result -eq 'FAILED' -and $script:RecordedReg.Contains("$scratch|W"))
    . ([scriptblock]::Create('function Write-RegRaw { param($Full, $Name, $Value, $Kind) }'))
    Set-RegValue -Path $scratch -Name 'X' -Value 9
    $xResult = @(Get-JournalLines | Where-Object { $_.Op -eq 'Result' -and $_.Target -eq "$scratch\X" })
    Check 'Read back: a write that does not take is a MISMATCH in the journal and a warning in the log' ($xResult.Count -eq 1 -and $xResult[0].Result -eq 'MISMATCH' -and $xResult[0].Now -eq '<missing>' -and @($script:LogLines | Where-Object { $_ -like "``[WARN``] MISMATCH: $scratch\X*" }).Count -eq 1)
    . ([scriptblock]::Create($realWriteRegRaw))
    $Ctx.Failures = 0

    # A-01: a run that stops before the state file is saved loses nothing: the journal is replayed at the next start.
    Reset-TestState
    Remove-Item -LiteralPath $StateFile, "$StateFile.bak", $JournalFile -Force -ErrorAction SilentlyContinue
    Set-RegValue -Path "$scratch\Crash" -Name 'A' -Value 1
    Set-RegValue -Path "$scratch\Crash" -Name 'B' -Value 'x' -Type String
    $seqBefore = $script:JournalSeq
    Reset-TestState; Import-State
    Check 'Journal: originals and created keys are recovered when the run stopped before saving the state' ($script:RecordedReg.Contains("$scratch\Crash|A") -and $script:RecordedReg.Contains("$scratch\Crash|B") -and @($script:State.CreatedKeys) -contains "$scratch\Crash" -and $script:JournalSeq -eq $seqBefore -and @($script:LogLines | Where-Object { $_ -like '`[WARN`] Recovered *' }).Count -eq 1)
    Save-State
    Set-RegValue -Path "$scratch\Crash" -Name 'C' -Value 3
    Reset-TestState; Import-State
    Check 'Journal: only lines newer than the state file are replayed, with no duplicates' ($script:State.Registry.Count -eq 3 -and $script:RecordedReg.Contains("$scratch\Crash|C") -and @($script:LogLines | Where-Object { $_ -like '`[WARN`] Recovered 1 record*' }).Count -eq 1)
    [IO.File]::AppendAllText($JournalFile, '{"Seq":99,"Op":"Add","Sec')
    Reset-TestState; Import-State
    Check 'Journal: a line cut off by a crash is skipped with a warning' ($script:State.Registry.Count -eq 3 -and @($script:LogLines | Where-Object { $_ -like '`[WARN`] 1 journal line(s) could not be read*' }).Count -eq 1)
    Remove-Item -LiteralPath $StateFile, "$StateFile.bak", $JournalFile -Force -ErrorAction SilentlyContinue

    # State save and load: values that JSON could change on the way survive (date-like string, expandable string, binary).
    Reset-TestState
    Write-RegRaw -Full $scratch -Name 'When' -Value '2026-11-08T10:00:00Z' -Kind 'String'
    Write-RegRaw -Full $scratch -Name 'Dir' -Value '%SystemRoot%\x' -Kind 'ExpandString'
    Write-RegRaw -Full $scratch -Name 'Bin' -Value ([byte[]](0, 171, 255)) -Kind 'Binary'
    Set-RegValue -Path $scratch -Name 'V' -Value 4
    Set-RegValue -Path $scratch -Name 'When' -Value 'later' -Type String
    Set-RegValue -Path $scratch -Name 'Dir' -Value 'y' -Type String
    Set-RegValue -Path $scratch -Name 'Bin' -Value ([byte[]](1)) -Type Binary
    Remove-RegValue -Path $scratch -Name 'Missing'
    Set-StateValue -Name 'Hibernate' -Value $true; Set-StateValue -Name 'PwAge' -Value '42'; Add-StateRecord -Section 'Hosts' -Item 'telemetry'
    Save-State
    foreach ($round in 'state file', 'journal') {
        if ($round -eq 'journal') { Remove-Item -LiteralPath $StateFile, "$StateFile.bak" -Force -ErrorAction SilentlyContinue }   # the journal alone holds it all
        Reset-TestState; Import-State
        $byName = @{}; foreach ($e in $script:State.Registry) { $byName[$e.Name] = $e }
        Check "State save and load ($round): registry records come back unchanged" ($script:State.Registry.Count -eq 5 -and [int]$byName['V'].Value -eq 3 -and -not $byName['Missing'].Existed -and $byName['When'].Value -is [string] -and $byName['When'].Value -ceq '2026-11-08T10:00:00Z' -and $byName['Dir'].Value -ceq '%SystemRoot%\x' -and $byName['Dir'].Kind -eq 'ExpandString' -and ((ConvertFrom-StoredValue -Value $byName['Bin'].Value -Kind Binary) -join ',') -eq '0,171,255')
        Check "State save and load ($round): lists and single values come back" ($script:State.Hibernate -eq $true -and [string]$script:State.PwAge -eq '42' -and @($script:State.Hosts) -contains 'telemetry')
    }
    Remove-Item -LiteralPath $JournalFile -Force

    # A-04: a failed step is rolled back from its journal lines; a step it cannot roll back stops the run.
    Reset-TestState
    Write-RegRaw -Full $scratch -Name 'V' -Value 10 -Kind 'DWord'
    Invoke-Step 'Rollback test' -Option 'MpoOff' { Set-RegValue -Path "$scratch\New\Deep" -Name 'A' -Value 1; Set-RegValue -Path $scratch -Name 'V' -Value 11; throw 'boom' }
    $now = Get-RegSnapshot -Full $scratch -Name 'V'
    $stepLines = @(Get-JournalLines | Where-Object { $_.StepName -eq 'Rollback test' })
    Check 'Rollback: a failed step puts back its values and removes the keys it created' ([int]$now.Value -eq 10 -and $null -eq (Open-RegKey -Full "$scratch\New") -and -not $Ctx.StopRun -and $Ctx.Failures -eq 1 -and @($script:LogLines | Where-Object { $_ -like "``[WARN``] Rolled back 'Rollback test': 2 change(s)*" }).Count -eq 1)
    Check 'Journal: lines name the step and its option, and the rollback is recorded' ($stepLines.Count -gt 0 -and @($stepLines | Where-Object { $_.Option -ne 'MpoOff' -or $_.Step -ne 1 }).Count -eq 0 -and @($stepLines | Where-Object { $_.Op -eq 'Rollback' -and $_.Result -eq 'OK' }).Count -eq 1)
    Invoke-Step 'Clean step' { Set-RegValue -Path $scratch -Name 'V' -Value 12 }
    Check 'Rollback: a step without failures is left as it is' ([int](Get-RegSnapshot -Full $scratch -Name 'V').Value -eq 12 -and $Ctx.Failures -eq 1)
    Invoke-Step 'Unsafe step' { Set-RegValue -Path $scratch -Name 'V' -Value 13; Set-StateValue -Name 'Hibernate' -Value $true; throw 'boom' }
    $script:ranAfter = $false
    Invoke-Step 'After the stop' { $script:ranAfter = $true }
    Check 'Rollback: a step that changed something the journal cannot put back stops the run' ($Ctx.StopRun -and -not $script:ranAfter -and [int](Get-RegSnapshot -Full $scratch -Name 'V').Value -eq 13 -and @($script:LogLines | Where-Object { $_ -like "``[ERROR``] Rollback of 'Unsafe step' is not safe: the step also changed Hibernate*" }).Count -eq 1 -and @($script:LogLines | Where-Object { $_ -like "``[WARN``] Skipped: After the stop*" }).Count -eq 1)
    Reset-TestState

    # A-02: every run exports the key again; revert imports all exports, newest first, so the original wins.
    $runKey = "$scratch\Run"
    Write-RegRaw -Full $runKey -Name 'First' -Value 'first.exe' -Kind 'String'
    Write-RegRaw -Full $runKey -Name 'Shared' -Value 'original' -Kind 'String'
    Remove-RegKey -Path $runKey
    Check 'Remove-RegKey: the key is exported, recorded and deleted' ($null -eq (Open-RegKey -Full $runKey) -and $script:State.KeyBackups.Count -eq 1 -and [IO.File]::ReadAllText($script:State.KeyBackups[0].File) -match '"First"="first\.exe"')
    Start-Sleep -Milliseconds 20
    Write-RegRaw -Full $runKey -Name 'Second' -Value 'second.exe' -Kind 'String'
    Write-RegRaw -Full $runKey -Name 'Shared' -Value 'changed' -Kind 'String'
    Remove-RegKey -Path $runKey
    $files = @($script:State.KeyBackups | ForEach-Object { $_.File })
    Check 'Remove-RegKey on repeat: a second export with its own name holds the entries added since' ($null -eq (Open-RegKey -Full $runKey) -and $files.Count -eq 2 -and $files[0] -ne $files[1] -and [IO.File]::ReadAllText($files[1]) -match '"Second"="second\.exe"' -and $Ctx.Failures -eq 0)
    Remove-RegKey -Path $runKey
    Check 'Remove-RegKey: a key that is already gone is not an error and adds no export' ($Ctx.Failures -eq 0 -and $script:State.KeyBackups.Count -eq 2)
    Restore-KeyBackups
    $back = { param($n) (Get-RegSnapshot -Full $runKey -Name $n).Value }
    Check 'Revert: every export is imported and the oldest wins where they overlap' ((& $back 'First') -eq 'first.exe' -and (& $back 'Second') -eq 'second.exe' -and (& $back 'Shared') -eq 'original')
    $deleteLines = @(Get-JournalLines | Where-Object { $_.Op -eq 'Change' -and $_.Kind -eq 'RegistryKey' })
    Check 'Journal: each key deletion names its export as the value before' ($deleteLines.Count -eq 2 -and $deleteLines[0].Before -eq $files[0] -and $deleteLines[1].Before -eq $files[1])

    # -ServiceMode Delete, against a scratch services root: the service and its per user copies go, a service whose
    # name only starts the same stays, and only the deleted one counts as deleted by the run.
    Reset-TestState
    $realServicesRoot = $ServicesRoot
    $ServicesRoot = "$scratch\Services"
    foreach ($k in 'FakeSvc', 'FakeSvc_1a2b3c', 'FakeSvcOther') { Write-RegRaw -Full "$ServicesRoot\$k" -Name 'Start' -Value 3 -Kind 'DWord' }
    Remove-ServiceKey -Name 'FakeSvc'
    Remove-ServiceKey -Name 'NoSuchSvc'
    Check 'ServiceMode Delete: the service and its per user copies are exported and deleted, a similar name stays' ($null -eq (Open-RegKey -Full "$ServicesRoot\FakeSvc") -and $null -eq (Open-RegKey -Full "$ServicesRoot\FakeSvc_1a2b3c") -and $null -ne (Open-RegKey -Full "$ServicesRoot\FakeSvcOther") -and $script:State.KeyBackups.Count -eq 2 -and $Ctx.Failures -eq 0 -and @($script:LogLines | Where-Object { $_ -eq '[INFO] Service not present: NoSuchSvc' }).Count -eq 1)
    Check 'ServiceMode Delete: the health check counts only services this run deleted' ((Test-ServiceKeyDeletedByRun 'FakeSvc') -and -not (Test-ServiceKeyDeletedByRun 'FakeSvcOther') -and -not (Test-ServiceKeyDeletedByRun 'NoSuchSvc'))
    Restore-KeyBackups
    Check 'ServiceMode Delete: -Revert brings the deleted service keys back' ([int](Get-RegSnapshot -Full "$ServicesRoot\FakeSvc" -Name 'Start').Value -eq 3 -and $null -ne (Open-RegKey -Full "$ServicesRoot\FakeSvc_1a2b3c"))

    # A service disabled by one run (original Start 3 recorded) and deleted by a later one (its export holds Start 4):
    # -Revert's two restore steps, in the order Invoke-Revert runs them, must end with the original.
    Reset-TestState
    Write-RegRaw -Full "$ServicesRoot\TwoRuns" -Name 'Start' -Value 3 -Kind 'DWord'
    Set-RegValue -Path "$ServicesRoot\TwoRuns" -Name 'Start' -Value 4
    Remove-ServiceKey -Name 'TwoRuns'
    $revertText = ($fns | Where-Object { $_.Name -eq 'Invoke-Revert' } | Select-Object -First 1).Extent.Text
    $keysFirst = $revertText.IndexOf("Invoke-Step 'Restore deleted registry keys'") -ge 0 -and $revertText.IndexOf("Invoke-Step 'Restore deleted registry keys'") -lt $revertText.IndexOf("Invoke-Step 'Restore registry values'")
    $steps = if ($keysFirst) { @('keys', 'values') } else { @('values', 'keys') }
    foreach ($s in $steps) {
        if ($s -eq 'keys') { Restore-KeyBackups }
        else { $entries = @($script:State.Registry); [array]::Reverse($entries); foreach ($e in $entries) { Restore-RegValue -Entry $e } }
    }
    Check 'Revert order: a service disabled, then deleted by a later run, comes back with its original start value' ($keysFirst -and [int](Get-RegSnapshot -Full "$ServicesRoot\TwoRuns" -Name 'Start').Value -eq 3) "order: $($steps -join ' then '); Start now $((Get-RegSnapshot -Full "$ServicesRoot\TwoRuns" -Name 'Start').Value)"
    Check 'Revert: the state is put away only when no revert step failed, so a failed revert can run again' ($revertText -match '(?s)if \(\$Ctx\.Failures -gt 0\) \{.*?return\s*\}.*Move-Item -LiteralPath \$StateFile')
    Check 'Revert: a state that only the journal holds (the run stopped before its first save) can still be reverted' ($revertText -match 'if \(-not \(Test-Path -LiteralPath \$StateFile\) -and -not \(Test-Path -LiteralPath \$JournalFile\)\)')
    $applyText = ($fns | Where-Object { $_.Name -eq 'Invoke-Apply' } | Select-Object -First 1).Extent.Text
    Check 'Apply: the run is recorded only after the restore point question, so a cancelled run leaves no record' ($applyText.IndexOf("Set-StateValue -Name 'Run'") -gt $applyText.IndexOf('Confirm-NoRestorePoint') -and $applyText.IndexOf("Set-StateValue -Name 'Run'") -gt $applyText.IndexOf('Wait-TamperProtectionOff'))
    $ServicesRoot = $realServicesRoot

    # RunKeys: entries go one by one and -Revert restores each; -StartupKeep and the built-in keeps stay.
    Reset-TestState
    $runTest = "$scratch\RunTest"
    foreach ($v in 'Spotify', 'SecurityHealth', 'KeepMeAround', 'Discord') { Write-RegRaw -Full $runTest -Name $v -Value "$v.exe" -Kind 'String' }
    $StartupKeep = @('KeepMe*')
    Remove-StartupEntries -Path $runTest
    $left = @((Open-RegKey -Full $runTest).GetValueNames() | Sort-Object)
    Check 'RunKeys: startup entries are removed one by one, except -StartupKeep matches and Windows Security' (($left -join ',') -eq 'KeepMeAround,SecurityHealth' -and $script:State.Registry.Count -eq 2 -and $Ctx.Failures -eq 0)
    foreach ($e in @($script:State.Registry)) { Restore-RegValue -Entry $e }
    Check 'RunKeys: -Revert puts each removed entry back with its value' ((Get-RegSnapshot -Full $runTest -Name 'Spotify').Value -eq 'Spotify.exe' -and (Get-RegSnapshot -Full $runTest -Name 'Discord').Value -eq 'Discord.exe')
    $StartupKeep = @()

    # -Reapply: primitives skip what is already as the run set it, so the first pass counts only drifted items.
    Reset-TestState
    Write-RegRaw -Full $scratch -Name 'R' -Value 3 -Kind 'DWord'
    $Ctx.Reapply = $true; $Ctx.DryRun = $true; $Ctx.DryRunCount = 0
    Set-RegValue -Path $scratch -Name 'R' -Value 3
    Remove-RegValue -Path $scratch -Name 'NotThere'
    Remove-RegKey -Path "$scratch\NoSuchKey"
    $sameCount = $Ctx.DryRunCount
    Set-RegValue -Path $scratch -Name 'R' -Value 4
    Set-RegValue -Path $scratch -Name 'R' -Value '3' -Type String
    $Ctx.Reapply = $false; $Ctx.DryRun = $false
    Check 'Reapply: values already as the run set them, and values or keys already gone, are not drift; a changed value or type is' ($sameCount -eq 0 -and $Ctx.DryRunCount -eq 2 -and [int](Get-RegSnapshot -Full $scratch -Name 'R').Value -eq 3)
    $savedRun = [pscustomobject]@{ Options = [pscustomobject]@{ RunKeys = $true; SvcOther = $true; SvcExtra = $true; Debloat = $false; ClearStartPins = $true } }
    $sel = Set-ReapplyOptions -Run $savedRun -SkipNames @('SvcExtra')
    Check 'Reapply: only options of the earlier run, minus the ones it leaves alone and -Skip; options it did not have stay off and are listed' ($Opt['SvcOther'] -and -not $Opt['SvcExtra'] -and -not $Opt['RunKeys'] -and -not $Opt['ClearStartPins'] -and -not $Opt['Debloat'] -and -not $Opt['TimerResolution'] -and (@($sel.LeftAlone) -join ',') -eq 'RunKeys,ClearStartPins' -and @($sel.New) -contains 'TimerResolution' -and @($sel.New) -notcontains 'SvcOther')
    foreach ($k in @($OptionInfo.Keys)) { $Opt[$k] = [bool]$OptionInfo[$k][0] }

    # RemoveOneDrive: installs and uninstallers are found per user and per machine; with an account signed in it is
    # gone or kept, never half: nothing changes, not even the policy, and the log says why.
    $odTemp = Join-Path ([IO.Path]::GetTempPath()) ('ft-od-' + [guid]::NewGuid().ToString('N'))
    $lad = Join-Path $odTemp 'Local'; $pf = Join-Path $odTemp 'PF'
    New-Item -ItemType Directory -Force -Path (Join-Path $lad 'Microsoft\OneDrive\25.1.0'), (Join-Path $pf 'Microsoft OneDrive\25.2.0') | Out-Null
    foreach ($f in (Join-Path $lad 'Microsoft\OneDrive\OneDrive.exe'), (Join-Path $lad 'Microsoft\OneDrive\25.1.0\OneDriveSetup.exe'), (Join-Path $pf 'Microsoft OneDrive\25.2.0\OneDriveSetup.exe')) { Set-Content -LiteralPath $f -Value '' }
    $od = Get-OneDriveState -LocalAppData $lad -ProgramDirs @($pf, '')
    $mine = @($od.Uninstallers | Where-Object { $_.Path -like "$odTemp*" })
    $machineArgs = @($mine | Where-Object { $_.Path -like "$pf*" } | ForEach-Object { $_.Arguments -join ' ' })
    $userArgs = @($mine | Where-Object { $_.Path -like "$lad*" } | ForEach-Object { $_.Arguments -join ' ' })
    Check 'RemoveOneDrive: a per user install is found; the uninstaller runs elevated only from Program Files (with /allusers), never from the user writable %LOCALAPPDATA%' (@($od.Installed).Count -eq 1 -and $mine.Count -eq 1 -and $machineArgs[0] -eq '/uninstall /allusers' -and $userArgs.Count -eq 0 -and @($od.Uninstallers | Where-Object { $_.Path -like "$lad*" }).Count -eq 0)
    Remove-Item -LiteralPath $odTemp -Recurse -Force

    # RemoveEdge: the newest uninstaller under Program Files is used, WebView2 is seen separately, and Edge stays while
    # it is the default browser or no browser was chosen.
    $edgeTemp = Join-Path ([IO.Path]::GetTempPath()) ('ft-edge-' + [guid]::NewGuid().ToString('N'))
    $app = Join-Path $edgeTemp 'Microsoft\Edge\Application'
    New-Item -ItemType Directory -Force -Path (Join-Path $app '120.0.1\Installer'), (Join-Path $app '121.0.2\Installer'), (Join-Path $edgeTemp 'Microsoft\EdgeWebView\Application') | Out-Null
    foreach ($f in (Join-Path $app 'msedge.exe'), (Join-Path $app '120.0.1\Installer\setup.exe'), (Join-Path $app '121.0.2\Installer\setup.exe')) { Set-Content -LiteralPath $f -Value '' }
    $es = Get-EdgeState -ProgramDirs @($edgeTemp, '')
    Check 'RemoveEdge: Edge, its newest uninstaller (under Program Files) and the WebView2 runtime are found' ($es.Installed -and @($es.Setups)[0] -like '*121.0.2\Installer\setup.exe' -and $es.WebView2)
    Remove-Item -LiteralPath $edgeTemp -Recurse -Force
    Check 'RemoveEdge: kept while Edge is the default browser or none was chosen; removed when another browser is the default' ((Get-EdgeRemovalBlock -HttpsHandler 'MSEdgeHTM' -HttpHandler 'FirefoxURL-308046B0AF4A39CB') -and (Get-EdgeRemovalBlock -HttpsHandler '' -HttpHandler '') -and $null -eq (Get-EdgeRemovalBlock -HttpsHandler 'FirefoxURL-308046B0AF4A39CB' -HttpHandler 'FirefoxURL-308046B0AF4A39CB'))
    Check 'RemoveEdge: WebView2 and Edge Update are never touched, and the region is never faked' ($text -notmatch 'EdgeWebView[^\r\n]*(Remove-Item|--uninstall)' -and $text -notmatch 'IntegratedServicesRegionPolicySet' -and $text -match "Stop-Process -Name msedge -Force" -and $text -notmatch 'Stop-Process -Name msedgewebview2')
    & {
        function Get-OneDriveState { [pscustomobject]@{ Installed = @('C:\x\OneDrive.exe'); Uninstallers = @(); SignedIn = @('Personal') } }
        function Set-TweakList { $script:odPolicy = $true }
        $script:odPolicy = $false; $script:LogLines.Clear()
        Remove-OneDrive
        Check 'RemoveOneDrive: with an account signed in nothing changes, not even the policy, and the log says why' (-not $script:odPolicy -and @($script:LogLines | Where-Object { $_ -like '`[WARN`] OneDrive kept: an account is signed in (Personal)*' }).Count -eq 1)
    }

    # Migration: a version 1 state file (v7.4 and older, no journal) loads without loss and is saved as version 2.
    Reset-TestState
    Remove-Item -LiteralPath $StateFile, "$StateFile.bak", $JournalFile -Force -ErrorAction SilentlyContinue
    $v1 = '{"Registry":[{"Path":"HKEY_CURRENT_USER\\Software\\X","Name":"S","Existed":true,"Kind":"String","Value":"s:2026-01-02T03:04:05Z"},{"Path":"HKEY_CURRENT_USER\\Software\\X","Name":"D","Existed":false,"Kind":null,"Value":null}],' +
    '"KeyBackups":[{"Path":"HKEY_CURRENT_USER\\Software\\X\\Run","File":"C:\\ProgramData\\FocusedTweaks\\keys\\HKEY_CURRENT_USER_Software_X_Run.reg"}],' +
    '"Tasks":[{"Path":"\\Microsoft\\Windows\\A\\","Name":"T","Action":"Deleted","WasEnabled":true,"XmlFile":"C:\\t.xml"}],"Removed":["Microsoft.BingNews"],"Hosts":["telemetry"],' +
    '"DesktopMoved":[],"CreatedKeys":["HKEY_CURRENT_USER\\Software\\X\\New"],"NetBindings":[],"Features":["SMB1Protocol"],"Power":{"Previous":"381b4222-f694-41f0-9685-ff5bb260df2e","Custom":"11111111-2222-3333-4444-555555555555"},' +
    '"Defender":true,"Hibernate":true,"MemCompress":null,"SleepStudy":["Microsoft-Windows-SleepStudy/Diagnostic"],"PwAge":"42","ConsentDb":null,"Run":null,"StartLayout":null,"Dep":null,"TimerService":null,"PowerOverlay":null,"PowerOverlaySet":null,"PowerOverlaySource":null,"NvidiaDrs":false}'
    [IO.File]::WriteAllText($StateFile, $v1)
    Import-State
    $checkV1 = {
        $s = @($script:State.Registry | Where-Object { $_.Name -eq 'S' })
        $s.Count -eq 1 -and $s[0].Value -is [string] -and $s[0].Value -ceq '2026-01-02T03:04:05Z' -and $script:State.Registry.Count -eq 2 -and $script:State.KeyBackups.Count -eq 1 -and
        $script:State.Tasks.Count -eq 1 -and $script:State.Tasks[0].XmlFile -eq 'C:\t.xml' -and @($script:State.Removed) -contains 'Microsoft.BingNews' -and @($script:State.Features) -contains 'SMB1Protocol' -and
        @($script:State.CreatedKeys) -contains 'HKEY_CURRENT_USER\Software\X\New' -and $script:State.Power.Custom -eq '11111111-2222-3333-4444-555555555555' -and $script:State.Defender -eq $true -and
        $null -eq $script:State.DefenderPrefs -and [string]$script:State.PwAge -eq '42' -and @($script:State.SleepStudy).Count -eq 1
    }
    Check 'Migration: a version 1 state file loads with every record' ((& $checkV1) -and $script:JournalSeq -eq 0 -and $script:LogLines.Count -eq 0)
    Save-State
    $saved = Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json
    Reset-TestState; Import-State
    Check 'Migration: saving writes version 2 with the journal position, and nothing is lost on the way' ($saved.StateVersion -eq 2 -and $null -ne $saved.PSObject.Properties['JournalSeq'] -and (& $checkV1))
    Remove-Item -LiteralPath $StateFile, "$StateFile.bak" -Force -ErrorAction SilentlyContinue

    # A-17: the Defender preferences are recorded once, before -Defender changes them, and -Revert puts them back.
    Reset-TestState
    $script:mp = [pscustomobject]@{ DisableRealtimeMonitoring = $false; DisableBehaviorMonitoring = $true; DisableIOAVProtection = $false }
    function Get-MpPreference { [CmdletBinding()] param() $script:mp }
    function Set-MpPreference { [CmdletBinding()] param([bool]$DisableRealtimeMonitoring, [bool]$DisableBehaviorMonitoring, [bool]$DisableIOAVProtection) $script:mpSet = '{0},{1},{2}' -f $DisableRealtimeMonitoring, $DisableBehaviorMonitoring, $DisableIOAVProtection }
    Save-DefenderPrefs
    $script:mp = [pscustomobject]@{ DisableRealtimeMonitoring = $true; DisableBehaviorMonitoring = $true; DisableIOAVProtection = $true }
    Save-DefenderPrefs
    Check 'Defender: the preferences are recorded the first time only' ($script:State.Defender -eq $true -and $script:State.DefenderPrefs.DisableRealtimeMonitoring -eq $false -and $script:State.DefenderPrefs.DisableBehaviorMonitoring -eq $true)
    Restore-DefenderPrefs
    Check 'Defender: -Revert restores the recorded preferences, not fixed values' ($script:mpSet -eq 'False,True,False')
    $script:State.DefenderPrefs = $null
    Restore-DefenderPrefs
    Check 'Defender: state from an older version without preferences still turns protection back on' ($script:mpSet -eq 'False,False,False')
    Remove-Item function:\Get-MpPreference, function:\Set-MpPreference
}
finally {
    . ([scriptblock]::Create($realWriteRegRaw))
    [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree(($scratch -replace '^HKEY_CURRENT_USER\\', ''), $false)
    Remove-Item -LiteralPath $StateDir -Recurse -Force
}
Check 'The scratch registry key is gone after the tests' ($null -eq (Open-RegKey -Full $scratch))
Check 'Revert archives the journal with the state, so the next run starts a new one' ($text -match 'Move-Item -LiteralPath \$JournalFile -Destination')
Check 'Every state change in the script goes through the journal' (@([regex]::Matches($text, '\$script:State\.\w+(\.\w+)? = |\$script:State\.\w+\.(Add|Remove)\(')).Count -eq 3)

# A-07: a restore point counts only when System Restore lists one made since the step started.
function ConvertTo-TestDmtf([DateTime]$When) {
    $minutes = [int][TimeZoneInfo]::Local.GetUtcOffset($When).TotalMinutes
    $sign = '+'; if ($minutes -lt 0) { $sign = '-' }
    '{0:yyyyMMddHHmmss}.000000{1}{2:000}' -f $When, $sign, [Math]::Abs($minutes)
}
$dmtf = ConvertFrom-DmtfDate '20261110120000.000000+060'
Check 'Restore point: DMTF times are read with their UTC offset' ($dmtf -eq ([DateTimeOffset]::new([DateTime]::new(2026, 11, 10, 12, 0, 0), [TimeSpan]::FromMinutes(60))).LocalDateTime -and $null -eq (ConvertFrom-DmtfDate 'garbage'))
Reset-TestState
$script:Opt = @{ EnableSystemRestore = $false }
$script:points = @([pscustomobject]@{ CreationTime = (ConvertTo-TestDmtf (Get-Date).AddHours(-3)) })
function Get-RestorePoints { $script:points }
function Checkpoint-Computer { [CmdletBinding()] param($Description, $RestorePointType) Write-Warning 'A new system restore point cannot be created because one has already been created within the past 1440 minutes.' }
$rp = New-SafetyRestorePoint
Check 'Restore point: the 24 hour refusal, which arrives as a warning, is reported with Windows'' own words and not as success' (-not $rp.Created -and $rp.Reason -match '1440 minutes' -and @($script:LogLines | Where-Object { $_ -like '`[WARN`] Restore point NOT created. Windows said: A new system restore point cannot be created*' }).Count -eq 1 -and @($script:LogLines | Where-Object { $_ -like '`[OK`]*' }).Count -eq 0)
function Checkpoint-Computer { [CmdletBinding()] param($Description, $RestorePointType) }
$rp = New-SafetyRestorePoint
Check 'Restore point: silence from Checkpoint-Computer without a new point is not success either' (-not $rp.Created -and $rp.Reason -match 'lists no restore point made since the run started')
function Checkpoint-Computer { [CmdletBinding()] param($Description, $RestorePointType) $script:points += [pscustomobject]@{ CreationTime = (ConvertTo-TestDmtf (Get-Date)) } }
Reset-TestState
$rp = New-SafetyRestorePoint
Check 'Restore point: a point that System Restore lists counts as created' ($rp.Created -and @($script:LogLines | Where-Object { $_ -like '`[OK`] Restore point created*' }).Count -eq 1)
Remove-Item function:\Checkpoint-Computer, function:\Get-RestorePoints
$Force = $true; Reset-TestState
Check 'Restore point: -Force continues without one and says why' ((Confirm-NoRestorePoint -Reason 'x') -and @($script:LogLines | Where-Object { $_ -like '`[WARN`] Continuing without a restore point because of -Force*' }).Count -eq 1)
$Force = $false
function Read-Host { param($Prompt) $script:answer }
$script:answer = 'yes'; $lower = Confirm-NoRestorePoint -Reason 'x'
$script:answer = 'YES'; $upper = Confirm-NoRestorePoint -Reason 'x'
Remove-Item function:\Read-Host
Check 'Restore point: without -Force the run continues only after YES' (-not $lower -and $upper)
Check 'Restore point: an unconfirmed run without a restore point stops before any tweak' ($text -match "Invoke-Step 'Restore point' \{ \`$script:RestorePoint = New-SafetyRestorePoint \}" -and $text -match "Cancelled before any tweak: no restore point")

# C-2 and A-08: pre flight checks, from facts the tests make up.
function New-TestFacts([hashtable]$Change = @{}, [hashtable]$Managed = @{}) {
    $m = [ordered]@{ PartOfDomain = $false; Domain = ''; EntraJoined = $false; MdmProviders = @(); DomainGpos = 0 }
    foreach ($k in $Managed.Keys) { $m[$k] = $Managed[$k] }
    $f = [ordered]@{ RebootPending = $false; Servicing = $false; HasBattery = $false; OnBattery = $false; Managed = [pscustomobject]$m; Edition = 'Professional'
        EditionIgnored = 0; EditionUnknown = 0; TamperChecked = $false; TamperProtected = $null; LatestRestorePoint = $null; SystemRestoreOff = $false; SkipRestorePoint = $false }
    foreach ($k in $Change.Keys) { $f[$k] = $Change[$k] }
    [pscustomobject]$f
}
$byCheck = { param($results) $h = @{}; foreach ($r in $results) { $h[$r.Check] = $r }; $h }
$clean = & $byCheck (Get-PreflightResults -Facts (New-TestFacts))
Check 'Pre flight: every check reports, and a clean desktop has no warning or block' (@($clean.Keys).Count -eq $PreflightChecks.Count -and @($clean.Values | Where-Object { $_.Status -in 'WARN', 'BLOCK' }).Count -eq 0)
$domain = New-TestFacts -Managed @{ PartOfDomain = $true; Domain = 'corp.example'; EntraJoined = $true; MdmProviders = @('MS DM Server'); DomainGpos = 3 }
$m = (& $byCheck (Get-PreflightResults -Facts $domain))['Managed']
Check 'Pre flight: a managed PC is blocked, with every reason, Netlogon and the way out named' ($m.Status -eq 'BLOCK' -and $m.Message -match 'corp\.example' -and $m.Message -match 'Entra ID' -and $m.Message -match 'MS DM Server' -and $m.Message -match '3 Group Policy' -and $m.Message -match 'Netlogon' -and $m.Message -match '-AllowManaged')
Check 'Pre flight: -AllowManaged turns the block into a warning' ((& $byCheck (Get-PreflightResults -Facts $domain -AllowManaged))['Managed'].Status -eq 'WARN')
$skipped = (& $byCheck (Get-PreflightResults -Facts $domain -Skip 'managed'))['Managed']
Check 'Pre flight: -SkipCheck skips a check by name (any case) and keeps what it would have said' ($skipped.Status -eq 'SKIPPED' -and $skipped.Message -match '\[BLOCK\]' -and $skipped.Message -match 'corp\.example')
$threw = ''; try { [void](Get-PreflightResults -Facts (New-TestFacts) -Skip 'NoSuchCheck') } catch { $threw = $_.Exception.Message }
Check 'Pre flight: an unknown -SkipCheck name is refused and the valid names listed' ($threw -match "Unknown check 'NoSuchCheck'" -and $threw -match 'PendingReboot')
$now = Get-Date
$warned = & $byCheck (Get-PreflightResults -Now $now -Facts (New-TestFacts @{ RebootPending = $true; Servicing = $true; HasBattery = $true; OnBattery = $true; EditionIgnored = 2; EditionUnknown = 5; Edition = 'Core'; TamperChecked = $true; TamperProtected = $true; LatestRestorePoint = $now.AddHours(-3) }))
Check 'Pre flight: pending restart, active servicing, battery, Home edition gaps, Tamper Protection and a recent restore point warn' (@('PendingReboot', 'WindowsUpdate', 'PowerSource', 'Edition', 'TamperProtection', 'SystemProtection' | Where-Object { $warned[$_].Status -ne 'WARN' }).Count -eq 0 -and $warned['SystemProtection'].Message -match '24 hours' -and $warned['Edition'].Message -match 'are not applicable on this edition, so Windows ignores them')
$older = & $byCheck (Get-PreflightResults -Now $now -Facts (New-TestFacts @{ LatestRestorePoint = $now.AddHours(-30); HasBattery = $true }))
Check 'Pre flight: a day old restore point and a laptop on AC power do not warn' ($older['SystemProtection'].Status -eq 'PASS' -and $older['PowerSource'].Status -eq 'INFO')
Check 'Pre flight: System Restore off by policy warns; -SkipRestorePoint is only noted' ((& $byCheck (Get-PreflightResults -Facts (New-TestFacts @{ SystemRestoreOff = $true })))['SystemProtection'].Status -eq 'WARN' -and (& $byCheck (Get-PreflightResults -Facts (New-TestFacts @{ SkipRestorePoint = $true; SystemRestoreOff = $true })))['SystemProtection'].Status -eq 'INFO')
Check 'Pre flight: it runs after the plan and before the confirmation, and a block exits with code 3' ($text -match "Invoke-Timed -Name 'Plan' -Block \{ Show-Plan \}\r\n\s+if \(-not \(Invoke-Timed -Name 'Pre flight checks' -Block \{ Invoke-Preflight \}\)\) \{ Exit-Run 3 [^\r\n]*\r\n\s+if \(-not \(Confirm-Run\)\)")

# C-5: -Json prints one result object, and the exit codes are fixed.
Check 'Exit codes: 0 ok, 1 failures, 2 cancelled, 3 pre flight refused, 4 state unreadable, 5 invalid options' (@($ExitCodes.Keys).Count -eq 6 -and $ExitCodes[0] -eq 'ok' -and $ExitCodes[1] -eq 'failures' -and $ExitCodes[2] -eq 'cancelled' -and $ExitCodes[3] -eq 'pre flight refused' -and $ExitCodes[4] -eq 'state unreadable' -and $ExitCodes[5] -eq 'invalid options')
$script:Health = @{ PASS = 3; WARN = 1; FAIL = 0; INFO = 0 }
$script:HealthItems = [System.Collections.Generic.List[object]]::new(); $script:HealthItems.Add([pscustomobject]@{ Status = 'WARN'; Area = 'Tasks'; Message = 'm' })
$script:PreflightResults = @([pscustomobject]@{ Check = 'Managed'; Status = 'BLOCK'; Message = 'domain' })
$Ctx.Failures = 0; $Ctx.Warnings = 2; $LogFile = 'C:\x\run.log'; $JournalFile = 'C:\nowhere\journal.jsonl'; $StateDir = 'C:\x'
$Revert = $false; $RestoreTask = @(); $HealthCheck = $false; $Benchmark = $false; $StartupReview = $false; $Ctx.DryRun = $false
$result = ConvertTo-Json -InputObject (Get-RunResult -Code 3 -Reason 'Refused by the pre flight check(s) Managed.') -Depth 6 | ConvertFrom-Json
Check '-Json result: exit code, its meaning, reason, mode, counts, pre flight, health and file paths' ($result.ExitCode -eq 3 -and $result.Result -eq 'pre flight refused' -and $result.Reason -match 'Managed' -and $result.Mode -eq 'apply' -and $result.Warnings -eq 2 -and @($result.Preflight)[0].Status -eq 'BLOCK' -and $result.Health.Counts.PASS -eq 3 -and @($result.Health.Items).Count -eq 1 -and $result.Log -eq 'C:\x\run.log' -and $null -eq $result.Journal)
$HealthCheck = $true; $modeHealth = Get-RunMode; $HealthCheck = $false; $Revert = $true; $modeRevert = Get-RunMode; $Revert = $false
Check '-Json result: the mode names what ran' ($modeHealth -eq 'healthcheck' -and $modeRevert -eq 'revert')
$entry = $text.Substring($text.IndexOf('#region Entry point'))
Check 'Every exit after start up goes through Exit-Run, so -Json always prints one result' (@([regex]::Matches($entry, '(?m)(^|[;{]\s*)exit\b')).Count -eq 0 -and @([regex]::Matches($entry, 'Exit-Run ')).Count -ge 8)
Check '-Json keeps the console to the result object, needs -Force for a real run and refuses without elevation' ($text -match "if \(-not \`$Json\) \{ Write-Host \`$line -ForegroundColor \`$colour \}" -and $text -match "if \(\`$Json -and -not \`$Force -and -not \`$Ctx.DryRun\) \{ Exit-Run 2" -and $text -match "Reason = 'Administrator rights are needed\. Start the -Json run from an elevated PowerShell\.'")

# Option errors come before the run result exists: they get a small object of their own and exit code 5.
$optionError = ConvertTo-Json -InputObject (Get-OptionErrorResult -Reason "Unknown option 'Bogus'.") | ConvertFrom-Json
Check '-Json option error: exit code 5, its meaning and the reason' ($optionError.ExitCode -eq 5 -and $optionError.Result -eq $ExitCodes[5] -and $optionError.Reason -eq "Unknown option 'Bogus'." -and @($optionError.PSObject.Properties).Count -eq 3)
Check '-Json option error: a bad profile, an unknown option name and a mode conflict all end through Exit-OptionError' ($text -match '(?m)^try \{ Import-RunProfile \}?
catch \{ Exit-OptionError \$_\.Exception\.Message \}' -and $text -match '(?m)^try \{ Resolve-Options \}?
catch \{ Exit-OptionError \$_\.Exception\.Message \}' -and $text -match '(?m)^if \(\$conflict\) \{ Exit-OptionError \$conflict \}' -and $text -match "if \(\`$Json\) \{ Write-Output \(ConvertTo-Json -InputObject \(Get-OptionErrorResult -Reason \`$Reason\)\) \}")

# B-01: repeated samples with median and range, machine context that must match, settings that may differ.
$odd = Get-Stats @(5, 1, 3); $even = Get-Stats @(4, 1, 3, 2)
Check 'Benchmark: statistics give median, minimum, maximum, mean and the sample count' ($odd.Median -eq 3 -and $odd.Min -eq 1 -and $odd.Max -eq 5 -and $odd.Mean -eq 3 -and $odd.Samples -eq 3 -and $even.Median -eq 2.5 -and $null -eq (Get-Stats @()))
Check 'Benchmark: virtual machines are recognised by manufacturer or model' ((Test-VirtualMachine 'VMware, Inc.' 'VMware20,1') -and (Test-VirtualMachine 'Microsoft Corporation' 'Virtual Machine') -and (Test-VirtualMachine 'innotek GmbH' 'VirtualBox') -and (Test-VirtualMachine 'QEMU' 'Standard PC') -and -not (Test-VirtualMachine 'LENOVO' '21HD') -and -not (Test-VirtualMachine 'Micro-Star International Co., Ltd.' 'MS-7D75'))
function New-TestBench([string]$Power = 'Ac', [string]$Vbs = 'running', [double]$Median = 10, [double]$Min = 9, [double]$Max = 11) {
    $o = [pscustomobject]@{ Format = 2; Machine = [pscustomobject]@{ CPU = 'Test CPU'; LogicalProcessors = 16; RamGB = 32; VirtualMachine = $false; PowerSource = $Power }
        Settings = [pscustomobject]@{ 'VBS (core isolation)' = $Vbs; 'Power plan' = 'Balanced' }
        Metrics = [pscustomobject]@{ 'Sleep(1) actual (ms)' = [pscustomobject]@{ Median = $Median; Min = $Min; Max = $Max; Mean = $Median; Samples = 5 }; 'Committed memory (MB)' = $null } }
    ConvertTo-Json -InputObject $o -Depth 5 | ConvertFrom-Json
}
$same = Get-BenchmarkComparison -Now (New-TestBench -Vbs 'off' -Median 2 -Min 1.9 -Max 2.2) -Before (New-TestBench)
Check 'Benchmark: runs on the same machine are compared; changed settings (VBS after a run) are listed, not refused' (-not $same.Refused -and @($same.SettingChanges).Count -eq 1 -and @($same.SettingChanges)[0] -match 'VBS \(core isolation\): running -> off' -and @($same.Rows).Count -eq 1 -and @($same.Rows)[0].Change -eq '-80.0%' -and @($same.Rows)[0].Note -eq '' -and @($same.Rows)[0].Now -eq '2 [1.9..2.2]')
$noise = Get-BenchmarkComparison -Now (New-TestBench -Median 10.5 -Min 10 -Max 12) -Before (New-TestBench)
Check 'Benchmark: a change whose ranges overlap is marked as within noise' (@($noise.Rows)[0].Note -match 'within noise')
$battery = Get-BenchmarkComparison -Now (New-TestBench -Power 'Dc') -Before (New-TestBench)
Check 'Benchmark: a different power source (or CPU, RAM, VM) refuses the comparison and says why' ($battery.Refused -and $battery.Reason -match 'PowerSource: Ac -> Dc' -and @($battery.Rows).Count -eq 0)
$oldFormat = Get-BenchmarkComparison -Now (New-TestBench) -Before ([pscustomobject]@{ Metrics = [pscustomobject]@{ 'Sleep(1) actual (ms)' = 15.9 } })
Check 'Benchmark: a v7.4 benchmark (one sample, no context) is not compared' ($oldFormat.Refused -and $oldFormat.Reason -match 'old format')

# -Revert -Only: journal lines decide what belongs to an option; a value two options set stays.
$jl = @(
    [pscustomobject]@{ Op = 'Change'; Kind = 'Registry'; Option = 'SvcBackground'; Target = 'HKLM\S\TrkWks\Start'; Before = [pscustomobject]@{ Path = 'HKLM\S\TrkWks'; Name = 'Start' } }
    [pscustomobject]@{ Op = 'Change'; Kind = 'Registry'; Option = 'SvcBackground'; Target = 'HKLM\P\Shared'; Before = [pscustomobject]@{ Path = 'HKLM\P'; Name = 'Shared' } }
    [pscustomobject]@{ Op = 'Change'; Kind = 'Registry'; Option = 'PauseUpdates'; Target = 'HKLM\P\Shared'; Before = [pscustomobject]@{ Path = 'HKLM\P'; Name = 'Shared' } }
    [pscustomobject]@{ Op = 'Change'; Kind = 'RegistryKey'; Option = 'SvcBackground'; Target = 'HKLM\S\PcaSvc'; Before = 'C:\keys\pca.reg' }
    [pscustomobject]@{ Op = 'Change'; Kind = 'Task'; Option = 'TaskMode'; Target = '\X\T'; Before = [pscustomobject]@{ Path = '\X\'; Name = 'T' } }
    [pscustomobject]@{ Op = 'Result'; Kind = 'Registry'; Target = 'HKLM\S\TrkWks\Start'; Result = 'OK' }
)
$oc = Get-OptionChanges -Options @('SvcBackground') -Lines $jl
Check 'Revert -Only: only the named option''s values, keys and tasks; a value another option set too is kept and listed' (@($oc.Registry).Count -eq 1 -and $oc.Registry[0].Name -eq 'Start' -and @($oc.Keys) -contains 'C:\keys\pca.reg' -and @($oc.Tasks).Count -eq 0 -and @($oc.Shared).Count -eq 1 -and $oc.Shared[0] -match 'also set by PauseUpdates')
$ocBoth = Get-OptionChanges -Options @('SvcBackground', 'PauseUpdates') -Lines $jl
Check 'Revert -Only: naming both options that set a value undoes it' (@($ocBoth.Registry).Count -eq 2 -and @($ocBoth.Shared).Count -eq 0)
Check 'Revert -Only: options the journal does not track per option are named, not silently skipped' ($NotRevertedAlone -contains 'Debloat' -and $NotRevertedAlone -contains 'RemoveEdge' -and $text -match 'Not undone on their own')

# Step 3 of the split: the run's mode flags, counters and current step live in one object, $Ctx, made once.
$ctxNames = 'DryRunCount', 'DryRun', 'Reapply', 'PostApply', 'SoftRuntime', 'AppliedAt', 'StopRun', 'ShellDirty', 'Failures', 'Warnings', 'TiCount', 'TiSkipped', 'JournalOption', 'StepId', 'StepName', 'StepEvents'
$oldFlags = @($ctxNames | Where-Object { $text -match ('\$script:' + $_ + '\b') })
$ctxMade = @([regex]::Matches($text, '(?m)^\s*\$Ctx\s*=')).Count
Check 'Run context: no script-level copy of a flag or counter is left, and $Ctx is made once, in the header' ($oldFlags.Count -eq 0 -and $ctxMade -eq 1 -and $Ctx.Failures -eq 0 -and $Ctx.StepEvents -is [System.Collections.Generic.List[object]]) ($oldFlags -join ', ')

# The source is src/NN-name.ps1, one file per area; the old single template is gone, so nobody edits a stale copy.
$srcDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'src'
$srcFiles = @(Get-ChildItem -LiteralPath $srcDir -Filter '*.ps1')
$srcBad = @($srcFiles | Where-Object { $_.Name -notmatch '^\d{2}-[a-z0-9-]+\.ps1$' -or [IO.File]::ReadAllText($_.FullName) -cnotmatch '^[\x00-\x7F]*$' })
Check 'Source: src holds the NN-name.ps1 files (ASCII), starting with the header, and the old template is gone' ($srcFiles.Count -ge 10 -and $srcBad.Count -eq 0 -and (Test-Path -LiteralPath (Join-Path $srcDir '00-header.ps1')) -and -not (Test-Path -LiteralPath (Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\FocusedTweaks.template.ps1'))) ($srcBad.Name -join ', ')

# docs/REGISTRY.md lists exactly what the script's own parser applies, one row per item.
$regDoc = Join-Path (Split-Path $PSScriptRoot -Parent) 'docs\REGISTRY.md'
$docRows = @(Get-Content -LiteralPath $regDoc | Where-Object { $_.StartsWith('| ' + [char]96 + 'HKEY_') }).Count
Check 'docs/REGISTRY.md has one row per upstream registry item the script parses' ((Test-Path -LiteralPath $regDoc) -and $docRows -eq @($ops).Count) "doc rows $docRows, parsed items $(@($ops).Count)"

# NoAutoUpdate follows the pause: a one-off SYSTEM task that only deletes that value ends it with the pause.
$inv = [Globalization.CultureInfo]::InvariantCulture
$px = Get-PauseExpiry -Text '2027-11-11T20:42:23Z'
Check 'PauseUpdates: the pause end is read as UTC; nothing or rubbish gives no date' ($px -and $px.Kind -eq 'Utc' -and $px.ToString('yyyy-MM-dd HH:mm', $inv) -eq '2027-11-11 20:42' -and $null -eq (Get-PauseExpiry -Text '') -and $null -eq (Get-PauseExpiry -Text 'soon'))

# Review of 12 Nov 2026: -Reapply must not report drift that is not drift, and the drift hint must ignore updates that
# are not Windows (daily Defender definitions, Store apps).
Check 'Reapply: the Connected Devices Platform cache, which Windows refills all the time, is never drift' ($text -match 'if \(-not \$Ctx\.Reapply -and \(Test-Path -LiteralPath \$cdpCache\)')

# Step 5 of the split: behaviour, not text. These run the real functions, with the Windows calls they make replaced
# by stubs that record what would have happened (each in its own & {} scope, so the stubs vanish afterwards).
& {
    # -Reapply: Quick Assist that is still gone is no drift; one that came back is.
    function Test-QuickAssistPresent { $script:qaPresent }
    function Get-WindowsCapability { throw 'not reached in a dry run' }
    $Ctx.Reapply = $true; $Ctx.DryRun = $true; $Ctx.DryRunCount = 0
    $script:qaPresent = $false; Remove-QuickAssist; $whenGone = $Ctx.DryRunCount
    $script:qaPresent = $true; Remove-QuickAssist; $whenBack = $Ctx.DryRunCount
    $Ctx.Reapply = $false; $Ctx.DryRun = $false
    Check 'Behaviour, Reapply: Quick Assist still gone is no drift, Quick Assist back is one item' ($whenGone -eq 0 -and $whenBack -eq 1)
}
& {
    # -Reapply and TaskMode Delete: only tasks the run deleted that came back, never Windows-managed or new ones.
    $StateDir = Join-Path ([IO.Path]::GetTempPath()) ('ft-tasks-' + [guid]::NewGuid().ToString('N'))
    $TaskKeep = @()
    function New-FakeTask([string]$Path, [string]$Name) { [pscustomobject]@{ TaskPath = $Path; TaskName = $Name; State = 'Ready' } }
    function Export-TaskXmlDirect { param($Path, $Name) '<Task />' }
    function Get-ScheduledTask { @((New-FakeTask '\Microsoft\Windows\UpdateOrchestrator\' 'Schedule Scan'), (New-FakeTask '\Microsoft\Windows\Application Experience\' 'ProgramDataUpdater'), (New-FakeTask '\Vendor\' 'NewTask')) }
    Reset-TestState
    foreach ($t in @(Get-ScheduledTask)[0..1]) { $script:State.Tasks.Add([pscustomobject]@{ Path = $t.TaskPath; Name = $t.TaskName; Action = 'Deleted'; WasEnabled = $true; XmlFile = 'x.xml' }) }
    $Ctx.Reapply = $true; $Ctx.DryRun = $true; $Ctx.DryRunCount = 0
    Remove-AllScheduledTasks
    $Ctx.Reapply = $false; $Ctx.DryRun = $false
    $lines = @($script:LogLines | Where-Object { $_ -like '*DRY RUN, would: delete task*' })
    Remove-Item -LiteralPath $StateDir -Recurse -Force -ErrorAction SilentlyContinue
    Check 'Behaviour, Reapply: of three tasks only the one the run deleted that came back is drift (not Windows-managed, not new)' ($Ctx.DryRunCount -eq 1 -and $lines.Count -eq 1 -and $lines[0] -like '*ProgramDataUpdater*')
}
& {
    # PauseUpdates: NoAutoUpdate and its end task follow the pause; -Reapply keeps the run's pause dates.
    $script:writes = [System.Collections.Generic.List[string]]::new(); $script:ends = [System.Collections.Generic.List[object]]::new()
    function Set-RegValue { param($Path, $Name, $Value, $Type) $script:writes.Add($Name) }
    function Set-TweakList { param($Tweaks) foreach ($t in $Tweaks) { $script:writes.Add($t.Name) } }
    function Set-ServiceStart { param($Name, $Mode) }
    function Disable-UpdateTasks { }
    function Get-ScheduledTask { $null }
    function Register-PauseEndTask { param($EndUtc) $script:ends.Add($EndUtc) }
    function Get-PauseExpiry { $script:expiry }
    $PauseDays = 60
    $saved = $Opt.Clone()
    foreach ($k in @($OptionInfo.Keys)) { $Opt[$k] = $false }
    $Opt['PauseUpdates'] = $true
    Set-UpdatePolicies
    $normal = @($script:writes); $normalEnd = @($script:ends)
    $script:writes.Clear(); $script:ends.Clear()
    $Ctx.Reapply = $true
    $script:expiry = [DateTime]::UtcNow.AddDays(10); Set-UpdatePolicies
    $during = @($script:writes); $duringEnd = @($script:ends)
    $script:writes.Clear(); $script:ends.Clear()
    $script:expiry = [DateTime]::UtcNow.AddDays(-1); Set-UpdatePolicies
    $after = @($script:writes); $afterEnd = @($script:ends)
    $Ctx.Reapply = $false
    foreach ($k in @($saved.Keys)) { $Opt[$k] = $saved[$k] }
    $inDays = { param($d) $d -and [Math]::Abs(($d - [DateTime]::UtcNow).TotalDays - 60) -lt 1 }
    Check 'Behaviour, PauseUpdates: a run writes the pause dates and NoAutoUpdate, and schedules its end at the end of the pause' ($normal -contains 'PauseUpdatesExpiryTime' -and $normal -contains 'NoAutoUpdate' -and $normalEnd.Count -eq 1 -and (& $inDays $normalEnd[0]))
    Check 'Behaviour, PauseUpdates: -Reapply during the pause sets NoAutoUpdate and its end again without new dates; after the pause, neither' ($during -contains 'NoAutoUpdate' -and $during -notcontains 'PauseUpdatesExpiryTime' -and $duringEnd.Count -eq 1 -and $after -notcontains 'NoAutoUpdate' -and $after -notcontains 'PauseUpdatesExpiryTime' -and $afterEnd.Count -eq 0)
}
& {
    # The end task: SYSTEM, reg.exe deleting only NoAutoUpdate, recorded in the state before it is registered.
    $script:calls = [System.Collections.Generic.List[string]]::new(); $script:task = @{}
    function New-ScheduledTaskAction { param($Execute, $Argument) $script:task.Execute = $Execute; $script:task.Argument = $Argument; 'action' }
    function New-ScheduledTaskTrigger { param([switch]$Once, $At) $script:task.At = $At; 'trigger' }
    function New-ScheduledTaskSettingsSet { param([switch]$StartWhenAvailable, [switch]$AllowStartIfOnBatteries, [switch]$DontStopIfGoingOnBatteries) $script:task.WhenAvailable = [bool]$StartWhenAvailable; 'settings' }
    function New-ScheduledTaskPrincipal { param($UserId, $LogonType, $RunLevel) $script:task.User = $UserId; 'principal' }
    function Register-ScheduledTask { param($TaskPath, $TaskName, $Action, $Trigger, $Settings, $Principal, [switch]$Force) $script:calls.Add("register $TaskPath$TaskName") }
    function Set-StateValue { param($Name, $Value) $script:calls.Add("state $Name") }
    Register-PauseEndTask -EndUtc ([DateTime]::UtcNow.AddDays(30))
    Check 'Behaviour, PauseUpdates: the end task runs reg.exe as SYSTEM to delete only NoAutoUpdate, also after the PC was off, and is recorded before it is made' ($script:task.Execute -like '*\System32\reg.exe' -and $script:task.Argument -eq 'delete "HKLM\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU" /v NoAutoUpdate /f' -and $script:task.User -eq 'S-1-5-18' -and $script:task.WhenAvailable -and (@($script:calls) -join ';') -eq 'state PauseEndTask;register \FocusedTweaks\End update pause' -and (Test-NameMatch '\FocusedTweaks\End update pause' $TaskKeepBuiltIn) -and $RevertOnlyExtra['PauseUpdates'] -eq 'PauseEndTask')
}
Check 'Every mode asks Windows to stay awake before it starts working (an idle PC slept mid run in the VM test of 13 Nov 2026)' ($text -match '(?m)^Enable-StayAwake\r?\nInitialize-StateDir' -and $text -match 'SetThreadExecutionState\(\[uint32\]''0x80000001''\)')
& {
    # -StateDir: a folder that holds other files and none of the script's is refused before anything is changed (it would
    # be closed to everyone but administrators), and a relative path is made absolute.
    $StateDir = Join-Path ([IO.Path]::GetTempPath()) ('ft-notours-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $StateDir | Out-Null
    Set-Content -LiteralPath (Join-Path $StateDir 'my-notes.txt') -Value 'mine'
    $msg = ''
    try { Initialize-StateDir } catch { $msg = $_.Exception.Message }
    # Still readable by this (non-administrator) test: a folder closed to administrators would not be. A plain read,
    # not Get-Acl, which Windows PowerShell 5.1 cannot load when started from PowerShell 7 (the pre-commit hook).
    $untouched = (Get-Content -LiteralPath (Join-Path $StateDir 'my-notes.txt') -ErrorAction SilentlyContinue) -eq 'mine'
    Remove-Item -LiteralPath $StateDir -Recurse -Force
    $resolveLine = [regex]::IsMatch($text, '(?m)^\$StateDir = \$ExecutionContext\.SessionState\.Path\.GetUnresolvedProviderPathFromPSPath\(\$StateDir\)\r?\n\$StateFile = ')
    Check 'StateDir: a folder with other files and none of the script''s is refused and left untouched; the path is made absolute first' ($msg -like '*holds other files and none of FocusedTweaks*' -and $untouched -and $resolveLine) $msg
}
& {
    # -Revert and Explorer settings: Explorer is stopped before the values are written again (a running Explorer saves
    # its own copy over them), and started when Windows did not start it by itself.
    $script:order = [System.Collections.Generic.List[string]]::new()
    function Stop-Process { param($Name, [switch]$Force) $script:order.Add("stop $Name") }
    function Start-Sleep { param($Seconds, $Milliseconds) }
    function Restore-RegValue { param($Entry) $script:order.Add("restore $($Entry.Name)") }
    function Get-Process { param($Name) $null }
    function Start-Process { param($FilePath) $script:order.Add('start explorer') }
    function Write-Log { param($Message, $Level) }
    Restore-ExplorerValues -Entries @([pscustomobject]@{ Path = 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'HideIcons' })
    Check 'Behaviour, revert: Explorer is stopped before its settings are written again, then started' (($script:order -join ';') -eq 'stop explorer;restore HideIcons;start explorer') ($script:order -join ';')
}
& {
    # -Revert and Explorer: an Explorer that Windows started before the values were written holds the old ones, so it is
    # stopped again (VM run of 15 Nov 2026, HideIcons was back at 1). One that started after the write is left alone.
    $script:order = [System.Collections.Generic.List[string]]::new()
    $script:explorerStart = (Get-Date).AddMinutes(-5)
    function Stop-Process { param([Parameter(ValueFromPipeline = $true)]$InputObject, $Name, [switch]$Force) process { $script:order.Add($(if ($Name) { "stop $Name" } else { 'stop stale' })) } }
    function Start-Sleep { param($Seconds, $Milliseconds) }
    function Restore-RegValue { param($Entry) $script:order.Add("restore $($Entry.Name)") }
    function Get-Process { param($Name) [pscustomobject]@{ StartTime = $script:explorerStart } }
    function Start-Process { param($FilePath) $script:order.Add('start explorer') }
    function Write-Log { param($Message, $Level) }
    $entry = [pscustomobject]@{ Path = 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Name = 'HideIcons' }
    Restore-ExplorerValues -Entries @($entry)
    $stale = ($script:order -join ';') -eq 'stop explorer;restore HideIcons;stop stale'
    $script:order.Clear(); $script:explorerStart = (Get-Date).AddMinutes(5)
    Restore-ExplorerValues -Entries @($entry)
    $fresh = ($script:order -join ';') -eq 'stop explorer;restore HideIcons'
    Check 'Behaviour, revert: an Explorer that started before the settings were written is stopped again, one that started after is left alone' ($stale -and $fresh) "$stale $fresh"
}
& {
    # docs/AUDIT.md A-18: -NoTrustedInstaller never repoints the TrustedInstaller service. A value only TrustedInstaller
    # may delete is a MISMATCH in the journal, not a failure (a failure would roll the whole step back).
    $NoTrustedInstaller = $true
    $script:serviceCalls = 0
    function sc.exe { $script:serviceCalls++ }
    function Stop-Service { $script:serviceCalls++ }
    function taskkill.exe { $script:serviceCalls++ }
    function Write-Log { param($Message, $Level) }
    function Get-RegSnapshot { param($Full, $Name) [pscustomobject]@{ Path = $Full; Name = $Name; Existed = $true; Kind = 'DWord'; Value = 1 } }
    function Open-RegKey { param($Full, [switch]$Write) throw [System.UnauthorizedAccessException]::new('Access to the registry key is denied.') }
    function New-RegChangeEvents { param($Full, $Name, $After, [switch]$SkipKeys) [ordered]@{ Op = 'Change'; Kind = 'Registry'; Target = "$Full\$Name"; Seq = 7 } }
    $script:results = [System.Collections.Generic.List[object]]::new()
    function Add-JournalEvents { param($Events) foreach ($e in $Events) { if ($e['Op'] -eq 'Result') { $script:results.Add($e) } } }
    $skippedBefore = $Ctx.TiSkipped; $usedBefore = $Ctx.TiCount; $failuresBefore = $Ctx.Failures
    $ran = Invoke-AsTI -PsCommand 'Write-Output never'
    $raw = Remove-RegValueRaw -Full 'HKEY_LOCAL_MACHINE\SOFTWARE\FtProtected' -Name 'Locked'
    Remove-RegValue -Path 'HKLM:\SOFTWARE\FtProtected' -Name 'Locked'
    $mismatch = $script:results.Count -eq 1 -and $script:results[0].Result -eq 'MISMATCH' -and $script:results[0].Ref -eq 7
    Check 'Behaviour, -NoTrustedInstaller: the service is never touched, a protected value stays and is a MISMATCH, not a failure' ($ran -eq $false -and $raw -eq $false -and $script:serviceCalls -eq 0 -and $mismatch -and $Ctx.Failures -eq $failuresBefore -and $Ctx.TiCount -eq $usedBefore -and $Ctx.TiSkipped -eq $skippedBefore + 3) "skipped $($Ctx.TiSkipped - $skippedBefore), service calls $($script:serviceCalls)"
    # Without the switch, a value that survives the helper is still an error, as before.
    $NoTrustedInstaller = $false
    function Invoke-AsTI { param($PsCommand) $true }
    $threw = $false
    try { [void](Remove-RegValueRaw -Full 'HKEY_LOCAL_MACHINE\SOFTWARE\FtProtected' -Name 'Locked') } catch { $threw = $true }
    Check 'Behaviour, TrustedInstaller helper: a value still there after it ran is an error' $threw
    $Ctx.TiSkipped = $skippedBefore
}
& {
    # ToolPackages: small tools whose download links rot. A package that fails is a warning, never a failure, while the
    # runtime packages keep counting a failure. Every ID must be an exact winget ID (the bundle was checked with winget show).
    $script:installed = [System.Collections.Generic.List[string]]::new()
    $script:failId = 'AntibodySoftware.WizTree'
    function Write-Log { param($Message, $Level) if ($Level -in 'WARN', 'ERROR') { $script:levels.Add("$Level $Message") } }
    function winget.exe { $script:installed.Add($args[2]); $global:LASTEXITCODE = if ($args[2] -eq $script:failId) { 1 } else { 0 } }
    function Test-NvidiaGpu { $false }
    $script:levels = [System.Collections.Generic.List[string]]::new()
    $before = $Ctx.Failures
    Install-RuntimePackages -Ids $ToolPackageIds -Soft
    $softOk = $Ctx.Failures -eq $before -and ($script:installed -join ',') -eq ($ToolPackageIds -join ',') -and @($script:levels | Where-Object { $_ -like 'WARN*WizTree*' }).Count -eq 1 -and @($script:levels | Where-Object { $_ -like 'ERROR*' }).Count -eq 0
    $script:failId = 'Mozilla.Firefox'
    $script:levels.Clear()
    Install-RuntimePackages -Ids @('Mozilla.Firefox')
    $hardFails = $Ctx.Failures -eq $before + 1 -and @($script:levels | Where-Object { $_ -like 'ERROR*' }).Count -eq 1
    $Ctx.Failures = $before
    Check 'Behaviour, ToolPackages: a tool that does not install is a warning and the rest still install; a runtime package that fails is still a failure' ($softOk -and $hardFails) "$softOk $hardFails"
    $badId = @($ToolPackageIds | Where-Object { $_ -notmatch '^[A-Za-z0-9]+(\.[A-Za-z0-9+-]+)+$' })
    Check 'ToolPackages: exact winget IDs, none shared with the runtime packages, and not the ones whose download link is dead (HWiNFO, GPU-Z)' ($badId.Count -eq 0 -and @($ToolPackageIds | Where-Object { $PackageIds -contains $_ }).Count -eq 0 -and @($ToolPackageIds | Where-Object { $_ -match 'HWiNFO|GPU-Z' }).Count -eq 0 -and $ToolPackageIds.Count -eq 3)
}
& {
    # TcpLatency: two values per physical adapter whose TCP/IP interface key exists.
    function Get-NetAdapter { param([switch]$Physical) @([pscustomobject]@{ InterfaceGuid = '{AAA}' }, [pscustomobject]@{ InterfaceGuid = '{BBB}' }) }
    function Test-Path { param($LiteralPath) $LiteralPath -notlike '*BBB*' }
    $t = @(Get-TcpLatencyTweaks)
    Check 'Behaviour, TcpLatency: TcpAckFrequency and TCPNoDelay as DWord 1 on each physical adapter that has a TCP/IP key, none for one without' ($t.Count -eq 2 -and @($t | Where-Object { $_.Path -like '*Interfaces\{AAA}' }).Count -eq 2 -and (($t | ForEach-Object { $_.Name }) -join ',') -eq 'TcpAckFrequency,TCPNoDelay' -and @($t | Where-Object { $_.Value -ne 1 -or $_.Type -ne 'DWord' }).Count -eq 0)
}
& {
    # Reserved storage: DISM is asked first and the state recorded before the change; a DISM that cannot answer or fails is a
    # warning, never a failure, and nothing is recorded when nothing was touched.
    $script:dism = [System.Collections.Generic.List[string]]::new()
    $script:logs = [System.Collections.Generic.List[string]]::new()
    $script:rec = [System.Collections.Generic.List[string]]::new()
    $script:reported = 'Enabled'; $script:getExit = 0; $script:setExit = 0
    function cmd.exe {
        $line = $args -join ' '
        $script:dism.Add($line)
        if ($line -like '*Get-ReservedStorageState*') { $global:LASTEXITCODE = $script:getExit; "Reserved storage state is: $script:reported" }
        else { $global:LASTEXITCODE = $script:setExit }
    }
    function Write-Log { param($Message, $Level) $script:logs.Add("$Level $Message") }
    function Set-StateValue { param($Name, $Value) $script:rec.Add("$Name=$Value") }
    $failuresBefore = $Ctx.Failures
    Disable-ReservedStorage
    $on = ($script:rec -join ';') -eq 'ReservedStorage=True' -and @($script:dism | Where-Object { $_ -like '*/State:Disabled*' }).Count -eq 1
    $script:dism.Clear(); $script:rec.Clear(); $script:reported = 'Disabled'
    Disable-ReservedStorage
    $already = $script:rec.Count -eq 0 -and @($script:dism | Where-Object { $_ -like '*Set-ReservedStorageState*' }).Count -eq 0
    $script:dism.Clear(); $script:rec.Clear(); $script:reported = 'Enabled'; $script:getExit = 5; $script:logs.Clear()
    Disable-ReservedStorage
    $unknown = $script:rec.Count -eq 0 -and @($script:dism | Where-Object { $_ -like '*Set-ReservedStorageState*' }).Count -eq 0 -and @($script:logs | Where-Object { $_ -like 'WARN*' }).Count -eq 1
    $script:dism.Clear(); $script:rec.Clear(); $script:getExit = 0; $script:setExit = 1; $script:logs.Clear()
    Disable-ReservedStorage
    $setFails = @($script:logs | Where-Object { $_ -like 'WARN*' }).Count -eq 1
    $script:setExit = 0; $script:dism.Clear()
    Restore-ReservedStorage
    $back = @($script:dism | Where-Object { $_ -like '*/State:Enabled*' }).Count -eq 1
    Check 'Behaviour, ReservedStorageOff: recorded before DISM turns it off, left alone when already off, a DISM that cannot answer or fails is a warning, -Revert turns it back on, and no failure counted' ($on -and $already -and $unknown -and $setFails -and $back -and $Ctx.Failures -eq $failuresBefore) "$on $already $unknown $setFails $back"
}
& {
    # ReapplyTask: a copy of the script in the state folder, a task at sign in with a ten minute delay that runs the copy
    # elevated as the current user, recorded before it is made, and removed together with the copy.
    $StateDir = Join-Path ([IO.Path]::GetTempPath()) ('ft-reapply-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $StateDir | Out-Null
    $source = Join-Path ([IO.Path]::GetTempPath()) ('ft-source-' + [guid]::NewGuid().ToString('N') + '.ps1')
    Set-Content -LiteralPath $source -Value 'Write-Output copy'
    $script:calls = [System.Collections.Generic.List[string]]::new(); $script:task = @{}
    function Write-Log { param($Message, $Level) }
    function Set-StateValue { param($Name, $Value) $script:calls.Add("state $Name") }
    function New-ScheduledTaskAction { param($Execute, $Argument) $script:task.Execute = $Execute; $script:task.Argument = $Argument; 'action' }
    function New-ScheduledTaskTrigger { param([switch]$AtLogOn, $User) $script:task.User = $User; [pscustomobject]@{ Delay = '' } }
    function New-ScheduledTaskSettingsSet { param([switch]$StartWhenAvailable, [switch]$AllowStartIfOnBatteries, [switch]$DontStopIfGoingOnBatteries, $ExecutionTimeLimit) 'settings' }
    function New-ScheduledTaskPrincipal { param($UserId, $LogonType, $RunLevel) $script:task.Principal = "$LogonType|$RunLevel"; 'principal' }
    function Register-ScheduledTask { param($TaskPath, $TaskName, $Action, $Trigger, $Settings, $Principal, [switch]$Force) $script:calls.Add("register $TaskPath$TaskName"); $script:task.Delay = $Trigger.Delay }
    function Get-ScheduledTask { param($TaskPath, $TaskName, $ErrorAction) $null }
    $target = Join-Path $StateDir 'FocusedTweaks.ps1'
    Register-ReapplyTask -Source $source
    $copied = (Test-Path -LiteralPath $target) -and (Get-Content -LiteralPath $target -Raw) -eq (Get-Content -LiteralPath $source -Raw)
    $args1 = [string]$script:task.Argument
    $made = (@($script:calls) -join ';') -eq 'state ReapplyTask;register \FocusedTweaks\Reapply after sign in' -and $script:task.Delay -eq 'PT10M' -and $script:task.Principal -eq 'Interactive|Highest' -and $script:task.Execute -like '*\powershell.exe' -and $args1 -like "*-File `"$target`" -Reapply -Force -StateDir `"$StateDir`"*"
    $script:calls.Clear()
    Register-ReapplyTask -Source $target
    $again = $script:calls.Count -eq 2 -and (Test-Path -LiteralPath $target)
    Remove-ReapplyTask
    $gone = -not (Test-Path -LiteralPath $target)
    Remove-Item -LiteralPath $StateDir -Recurse -Force; Remove-Item -LiteralPath $source -Force
    Check 'Behaviour, ReapplyTask: copies the script into the state folder, schedules -Reapply at sign in (ten minutes later, elevated, as the current user) after recording it, runs again from the copy, and -Revert removes the copy' ($copied -and $made -and $again -and $gone) "$copied $made $again $gone"
    Check 'ReapplyTask: the task is on the never-delete list, and -Revert -Only ReapplyTask removes it' ((Test-NameMatch "$ReapplyTaskPath$ReapplyTaskName" $TaskKeepBuiltIn) -and $RevertOnlyExtra['ReapplyTask'] -eq 'ReapplyTask')
}
& {
    # The pieces of -Revert that -Revert -Only now shares: each does what the full revert did before they were moved out.
    $saved = $script:State
    $script:calls = [System.Collections.Generic.List[string]]::new()
    function Write-Log { param($Message, $Level) }
    function powercfg { $script:calls.Add("powercfg $($args -join ' ')"); $global:LASTEXITCODE = 0 }
    function Enable-MMAgent { param([switch]$MemoryCompression) $script:calls.Add('mmagent') }
    function wevtutil.exe { $script:calls.Add("wevtutil $($args -join ' ')"); $global:LASTEXITCODE = 0 }
    function net.exe { $script:calls.Add("net $($args -join ' ')"); $global:LASTEXITCODE = 0 }
    $SleepStudyLogs = @('LogA', 'LogB')
    $script:State = @{ SleepStudy = @('LogA', 'Other'); PwAge = '90' }
    Restore-Hibernation; Restore-MemoryCompression; Restore-SleepStudy; Restore-PasswordExpiry
    $listed = (@($script:calls) -join ';') -eq 'powercfg /hibernate on;mmagent;wevtutil sl LogA /e:true;net accounts /maxpwage:90'
    $script:calls.Clear(); $script:State = @{ SleepStudy = $true; PwAge = $true }
    Restore-SleepStudy; Restore-PasswordExpiry
    $older = (@($script:calls) -join ';') -eq 'wevtutil sl LogA /e:true;wevtutil sl LogB /e:true;net accounts /maxpwage:42'
    $script:State = @{ PwAge = 'x;y' }
    $bad = $false
    try { Restore-PasswordExpiry } catch { $bad = $true }
    $script:State = $saved
    Check 'Behaviour, revert pieces: hibernation, memory compression, Sleep Study logs (only the ones that were on) and password age (42 for older states, an invalid value refused)' ($listed -and $older -and $bad) "$listed $older $bad"
}
$undoable = @($RevertOnlyExtra.Keys)
$cases = @($RevertOnlyExtra.Values | Sort-Object -Unique)
$noCase = @($cases | Where-Object { $text -notmatch ("'" + $_ + "' \{") })
Check 'Revert -Only: an option is either undone on its own or named as not undoable, never both, and each undo has a handler' (@($NotRevertedAlone | Where-Object { $undoable -contains $_ }).Count -eq 0 -and $noCase.Count -eq 0 -and $undoable.Count -ge 17) ($noCase -join ', ')
Check 'CrossDeviceResumeOff: on by default, writes the Settings value IsResumeAllowed = 0 for the current user' ($OptionInfo.Contains('CrossDeviceResumeOff') -and $OptionInfo['CrossDeviceResumeOff'][0] -and @($CrossDeviceResumeRegs).Count -eq 1 -and $CrossDeviceResumeRegs[0].Name -eq 'IsResumeAllowed' -and $CrossDeviceResumeRegs[0].Value -eq 0 -and $CrossDeviceResumeRegs[0].Path -like 'HKCU\*\CrossDeviceResume\Configuration')
Check 'SvcExtra: PushToInstall is not in it (it stops by itself, so disabling it removes nothing)' (-not $text.Contains("'PushToInstall'"))
$thrownUnknown = $false
try { [void](Resolve-OptionNames -Name 'Nope*') } catch { $thrownUnknown = $true }
Check 'Option names: a wildcard stands for every option it matches, names are not case sensitive, an unknown name is an error' (@(Resolve-OptionNames -Name 'Svc*').Count -ge 10 -and (@(Resolve-OptionNames -Name 'svc*') -contains 'SvcOther') -and @(Resolve-OptionNames -Name 'tempcleanup')[0] -eq 'TempCleanup' -and (@(Resolve-OptionNames -Name 'Menu*') -contains 'MenuRunAsAdmin') -and $thrownUnknown)
foreach ($o in 'SvcHostGrouping', 'Short8dot3Off') { Check "$o exists and is on by default" ($OptionInfo.Contains($o) -and $OptionInfo[$o][0]) }
foreach ($o in 'TcpLatency', 'ReservedStorageOff', 'ComponentCleanup', 'ReapplyTask') { Check "$o exists and is off by default" ($OptionInfo.Contains($o) -and -not $OptionInfo[$o][0]) }
Check 'SvcHostGrouping: the split threshold is above any real amount of RAM (in KB), so services share processes' (@($SvcHostGroupingRegs).Count -eq 1 -and $SvcHostGroupingRegs[0].Name -eq 'SvcHostSplitThresholdInKB' -and [int64]$SvcHostGroupingRegs[0].Value -ge 134217728)
$stateBlock = [regex]::Match($text, '(?s)\$script:State = @\{(.*?)\r?\n\}').Groups[1].Value
$scalarKeys = @([regex]::Matches($stateBlock, '(?m)^\s+(\w+)\s*=\s*(\$null|\$false|\$true)\b') | ForEach-Object { $_.Groups[1].Value })
$restoreLine = [regex]::Match($text, 'foreach \(\$scalar in ([^)]*)\)').Groups[1].Value
$notRestored = @($scalarKeys | Where-Object { $restoreLine -notmatch "'$_'" })
Check 'State: every single value of the state is read back by Import-State (one that is not is forgotten after a restart and -Revert skips it, as PauseEndTask was)' ($scalarKeys.Count -ge 18 -and $notRestored.Count -eq 0) ($notRestored -join ', ')
Check 'Events: a service this run disabled that logs 7023 while it stops is expected, any other service error is not' ((Test-DisabledServiceEvent -Message 'The Downloaded Maps Manager service terminated with the following error: ' -DisabledNames @('Downloaded Maps Manager')) -and -not (Test-DisabledServiceEvent -Message 'The Windows Audio service terminated unexpectedly.' -DisabledNames @('Downloaded Maps Manager')) -and -not (Test-DisabledServiceEvent -Message 'Something else' -DisabledNames @('Something else')))
& {
    # Get-Inventory reads what the script handles from the built script's syntax tree: every list is found, the option
    # names that key the service and feature groups are not taken for items, and real items are there.
    $invAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\Get-Inventory.ps1'), [ref]$null, [ref]$null)
    $fn = $invAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-ScriptLists' }, $true) | Select-Object -First 1
    Invoke-Expression $fn.Extent.Text
    $lists = Get-ScriptLists -Path (Join-Path (Split-Path $PSScriptRoot -Parent) 'FocusedTweaks.ps1')
    $ok = ($lists.TelemetryServices -contains 'DiagTrack') -and ($lists.ServiceGroups -contains 'WerSvc') -and ($lists.ServiceGroups -notcontains 'SvcOther') -and
        ($lists.FeatureGroups -contains 'SMB1Protocol') -and ($lists.FeatureGroups -notcontains 'LegacyFeatures') -and
        ($lists.AppsToRemove -contains 'Microsoft.BingNews') -and ($lists.KeepApps -contains 'Microsoft.WindowsStore')
    Check 'Inventory: the handled lists come from the built script, without the group option names' $ok
}
& {
    # Invoke-Timed passes the result through and writes its Starting and Completed lines to the log file only, also when
    # the work fails, so CI's step times see them.
    $LogFile = Join-Path ([IO.Path]::GetTempPath()) ('ft-timed-' + [guid]::NewGuid().ToString('N') + '.log')
    $value = Invoke-Timed -Name 'Plan' -Block { 42 }
    $threw = $false
    try { Invoke-Timed -Name 'Pre flight checks' -Block { throw 'no' } } catch { $threw = $true }
    $lines = @(Get-Content -LiteralPath $LogFile | ForEach-Object { $_.Substring(9) })
    Remove-Item -LiteralPath $LogFile -Force
    Check 'Behaviour, timing: Invoke-Timed passes the result through and logs Completed even when the work fails' ($value -eq 42 -and $threw -and ($lines -join ';') -eq '[INFO] Starting: Plan;[INFO] Completed: Plan;[INFO] Starting: Pre flight checks;[INFO] Completed: Pre flight checks') ($lines -join ';')
}
& {
    # Test-Smoke's step timing reads the run log: a failed step ends at its "Failed:" line, a repeat gets "(2)", and
    # a run past midnight still counts forward.
    $smokeAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\Test-Smoke.ps1'), [ref]$null, [ref]$null)
    $fn = $smokeAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-StepTimes' }, $true) | Select-Object -First 1
    Invoke-Expression $fn.Extent.Text
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('ft-steps-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $dir | Out-Null
    @('23:59:50 [INFO] Starting: Packages', '00:00:20 [ERROR] Failed: Packages. 1 change(s) in it failed, listed above.',
      '00:00:21 [INFO] Starting: Tasks', '00:00:31 [OK] Completed: Tasks', '00:00:32 [INFO] Starting: Tasks', '00:00:34 [OK] Completed: Tasks') |
        Set-Content -LiteralPath (Join-Path $dir 'run-1.log')
    $steps = @(Get-StepTimes -Dir $dir -Stage 'S')
    Remove-Item -LiteralPath $dir -Recurse -Force
    $got = ($steps | ForEach-Object { "$($_.Step)=$($_.Seconds)" }) -join ';'
    Check 'Behaviour, smoke step times: failed steps, repeated steps and midnight are timed right' ($got -eq 'Packages=30;Tasks=10;Tasks (2)=2') $got
    # An earlier steps.json with an empty object where a number belongs (a stage with no log) must not stop the summary.
    $fn = $smokeAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-TimeFindings' }, $true) | Select-Object -First 1
    Invoke-Expression $fn.Extent.Text
    $prev = '{"Stages":[{"Stage":"06-Explain","Seconds":70,"BeforeLog":{},"AfterLog":{},"Untimed":{}}],"Steps":[]}' | ConvertFrom-Json
    $ok = $true
    try { $f = Get-TimeFindings -Stages @([pscustomobject]@{ Stage = '06-Explain'; Seconds = 60; BeforeLog = $null; AfterLog = $null; Untimed = $null; UntimedAfter = '' }) -Steps @() -Previous $prev }
    catch { $ok = $false }
    Check 'Behaviour, smoke step times: a bad value in the previous run is skipped, not fatal' ($ok -and ($f.Lines -join ' ') -match '60 s \(was 70 s\)')
}
& {
    # The revert check and the protected task restore look tasks up in one index, not one query per task.
    function Get-ScheduledTask { @([pscustomobject]@{ TaskPath = '\Microsoft\Windows\A\'; TaskName = 'One'; State = 'Ready' }, [pscustomobject]@{ TaskPath = '\'; TaskName = 'Two'; State = 'Disabled' }) }
    $index = Get-TaskIndex
    Check 'Behaviour, tasks: one query indexes every task by full path, case-insensitively' ($index.Count -eq 2 -and $index['\microsoft\windows\a\one'].TaskName -eq 'One' -and $index['\Two'].State -eq 'Disabled' -and -not $index['\Three'])
}
& {
    # Tasks are read through Task Scheduler directly; the XML must be what Export-ScheduledTask gives (reads only).
    $sample = @(Get-ScheduledTask -TaskPath '\Microsoft\Windows\*' -ErrorAction SilentlyContinue | Select-Object -First 3)
    $match = 0
    foreach ($s in $sample) {
        $direct = Export-TaskXmlDirect -Path $s.TaskPath -Name $s.TaskName
        $viaWmi = [string](Export-ScheduledTask -TaskPath $s.TaskPath -TaskName $s.TaskName)
        if (($direct -replace '\s', '') -eq ($viaWmi -replace '\s', '')) { $match++ }
    }
    Check 'Behaviour, tasks: the direct Task Scheduler export works under strict mode and gives the same XML as Export-ScheduledTask' ($sample.Count -gt 0 -and $match -eq $sample.Count) "$match of $($sample.Count) identical"
}
& {
    # Feature status: one light query for the names; only what it calls enabled is confirmed through servicing, which
    # tells a feature turned off before the restart (DisablePending) from one that is on.
    $script:servicingAsked = [System.Collections.Generic.List[string]]::new()
    function Get-CimInstance { param($ClassName, $Filter) @([pscustomobject]@{ Name = 'On'; InstallState = 1 }, [pscustomobject]@{ Name = 'Pending'; InstallState = 1 }, [pscustomobject]@{ Name = 'Off'; InstallState = 2 }) }
    function Get-WindowsOptionalFeature { param([switch]$Online, $FeatureName) $script:servicingAsked.Add($FeatureName); [pscustomobject]@{ FeatureName = $FeatureName; State = $(if ($FeatureName -eq 'On') { 'Enabled' } else { 'DisablePending' }) } }
    $on = @(Get-EnabledFeatureNames -Names @('On', 'Pending', 'Off'))
    Check 'Behaviour, optional features: status from one light query, and a feature turned off before the restart is not counted as on' (($on -join ',') -eq 'On' -and ($script:servicingAsked -join ',') -eq 'On,Pending')
}
& {
    # Revert check: features that are on need no servicing call; one turning on at the restart counts as back.
    $script:servicingAsked = [System.Collections.Generic.List[string]]::new()
    function Get-CimInstance { param($ClassName, $Filter) @([pscustomobject]@{ Name = 'On'; InstallState = 1 }, [pscustomobject]@{ Name = 'Pending'; InstallState = 2 }, [pscustomobject]@{ Name = 'Off'; InstallState = 2 }) }
    function Get-WindowsOptionalFeature { param([switch]$Online, $FeatureName) $script:servicingAsked.Add($FeatureName); [pscustomobject]@{ FeatureName = $FeatureName; State = $(if ($FeatureName -eq 'Pending') { 'EnablePending' } else { 'Disabled' }) } }
    $notBack = @(Get-FeaturesNotBackOn -Names @('On', 'Pending', 'Off'))
    Check 'Behaviour, revert check: a feature turning back on at the restart counts as restored, and features already on need no servicing query' (($notBack -join ';') -eq 'Off (Disabled)' -and ($script:servicingAsked -join ',') -eq 'Pending,Off')
}
& {
    # Optional features change in one servicing call; only when that fails is each name tried alone.
    $script:featureCalls = [System.Collections.Generic.List[string]]::new()
    function Disable-WindowsOptionalFeature { param([switch]$Online, [string[]]$FeatureName, [switch]$NoRestart) $script:featureCalls.Add($FeatureName -join '+'); if ($script:failJoint -and $FeatureName.Count -gt 1) { throw 'busy' } }
    $script:failJoint = $false; Set-FeatureState -Names @('A', 'B', 'C') -Enable $false; $joint = @($script:featureCalls)
    $script:featureCalls.Clear(); $script:failJoint = $true; Set-FeatureState -Names @('A', 'B') -Enable $false; $fallback = @($script:featureCalls)
    Check 'Behaviour, optional features: turned off in one call, and one at a time only when that call fails' (($joint -join ';') -eq 'A+B+C' -and ($fallback -join ';') -eq 'A+B;A;B')
}
& {
    # TaskMode Delete leaves a task alone when its account no longer exists: it cannot run, and Windows would refuse to
    # register it again on -Revert (seen on the Windows 11 ARM runner).
    # The account may sit in the logon trigger rather than the principal, as on the runner.
    $trigger = '<Task><Triggers><LogonTrigger><UserId>S-1-5-21-1-2-3-987654</UserId></LogonTrigger></Triggers><Principals><Principal><GroupId>S-1-5-32-545</GroupId></Principal></Principals></Task>'
    $gone = @(Get-TaskMissingAccount -Xml $trigger)
    $system = @(Get-TaskMissingAccount -Xml '<Task><Principals><Principal><UserId>S-1-5-18</UserId></Principal></Principals></Task>')
    $named = @(Get-TaskMissingAccount -Xml '<Task><Principals><Principal><UserId>SYSTEM</UserId></Principal></Principals></Task>')
    $none = @(Get-TaskMissingAccount -Xml '<Task />')
    Check 'Behaviour, TaskMode Delete: a task naming a deleted account (also only in its logon trigger) is kept, tasks of existing accounts or without one are not' ($gone.Count -eq 1 -and $gone[0] -eq 'S-1-5-21-1-2-3-987654' -and $system.Count -eq 0 -and $named.Count -eq 0 -and $none.Count -eq 0)
}
& {
    # -Reapply's strict pre flight: a pending restart blocks it; the same facts only warn a normal run.
    $script:facts = New-TestFacts @{ RebootPending = $true }
    function Get-PreflightFacts { $script:facts }
    $SkipCheck = @(); $AllowManaged = $false
    $strict = Invoke-Preflight -Strict
    $normal = Invoke-Preflight
    $script:facts = New-TestFacts @{ Servicing = $true }
    $servicing = Invoke-Preflight -Strict
    Check 'Behaviour, Reapply: a pending restart or Windows servicing at work blocks it, where a normal run only warns' ($strict -eq $false -and $normal -eq $true -and $servicing -eq $false)
}
Check 'Drift hint: a Windows cumulative update counts; Defender definitions, the Defender platform, MSRT and Store apps do not' ((Test-WindowsUpdateMessage 'Installation Successful: Windows successfully installed the following update: 2026-11 Cumulative Update for Windows 11 Version 25H2 for x64-based Systems (KB5070773)') -and -not (Test-WindowsUpdateMessage 'Installation Successful: Windows successfully installed the following update: Security Intelligence Update for Microsoft Defender Antivirus - KB2267602 (Version 1.463.242.0)') -and -not (Test-WindowsUpdateMessage 'Installation Successful: Windows successfully installed the following update: 9WZDNCRFJBMP-MICROSOFT.WINDOWSSTORE') -and -not (Test-WindowsUpdateMessage 'Windows Malicious Software Removal Tool x64 - v5.130 (KB890830)'))
$noFlags = @{ Revert = $false; DryRun = $false; Reapply = $false; HealthCheck = $false; StartupReview = $false; RestoreTask = $false; Only = $false; Benchmark = $false; FrameBenchmark = $false }
function Get-Flags([hashtable]$Set) { $f = $noFlags.Clone(); foreach ($k in $Set.Keys) { $f[$k] = $Set[$k] }; $f }
Check 'Modes: one function refuses every combination that would drop a mode, and allows the ones that work together' (
    $null -eq (Get-ModeConflict -Flags (Get-Flags @{})) -and
    $null -eq (Get-ModeConflict -Flags (Get-Flags @{ Revert = $true; Only = $true })) -and
    $null -eq (Get-ModeConflict -Flags (Get-Flags @{ HealthCheck = $true; DryRun = $true })) -and
    (Get-ModeConflict -Flags (Get-Flags @{ Reapply = $true; Only = $true })) -match '-Only does not apply' -and
    (Get-ModeConflict -Flags (Get-Flags @{ Reapply = $true; Revert = $true })) -match 'separate modes' -and
    (Get-ModeConflict -Flags (Get-Flags @{ HealthCheck = $true; Revert = $true })) -match 'separate modes' -and
    (Get-ModeConflict -Flags (Get-Flags @{ Revert = $true; DryRun = $true })) -match 'not supported' -and
    (Get-ModeConflict -Flags (Get-Flags @{ RestoreTask = $true; DryRun = $true })) -match 'cannot be combined' -and
    (Get-ModeConflict -Flags (Get-Flags @{ Benchmark = $true })) -match 'Measure-Performance')
$modeKeys = @($ast.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] -and $args[0].Left.Extent.Text -eq '$ModeActions' }, $true))[0].Right.Extent.Text
$runModes = @([regex]::Matches(($fns | Where-Object { $_.Name -eq 'Get-RunMode' } | Select-Object -First 1).Extent.Text, "return '(\w+)'") | ForEach-Object { $_.Groups[1].Value })
Check 'Modes: every mode Get-RunMode returns has an action in the dispatch table' ($runModes.Count -ge 7 -and @($runModes | Where-Object { $modeKeys -notmatch ('(?m)^\s+' + $_ + '\s+=') }).Count -eq 0) ($runModes -join ', ')
Check 'Modes: a failed benchmark ends with exit code 1, not a stack trace; game names with spaces reach PresentMon whole' ($perfText -match "if \(\`$FrameProcess\) \{ Invoke-FrameBenchmark \} else \{ Invoke-Benchmark \}" -and $perfText -match "Measurement stopped" -and $perfText -match "'--process_name', `"``\`"\`$Process``\`"`"")

# -FrameBenchmark: a synthetic PresentMon 2.6 CSV. Chain A is the game (10 ms frames, a 30 ms stutter every 50th,
# one 1.5 s pause, five frames not shown, three generated); chain B is an overlay with fewer frames.
$pmLines = [System.Collections.Generic.List[string]]::new()
$pmLines.Add('Application,ProcessID,SwapChainAddress,PresentRuntime,PresentMode,FrameType,DisplayedTime,MsBetweenPresents')
for ($i = 0; $i -lt 1200; $i++) {
    $ms = '10.000000'; if ($i % 50 -eq 25) { $ms = '30.000000' }; if ($i -eq 600) { $ms = '1500.000000' }
    $shown = '10.000000'; if ($i -ge 700 -and $i -le 704) { $shown = 'NA' }
    $type = 'Application'; if ($i -ge 650 -and $i -le 652) { $type = 'Intel_XEFG' }
    $pmLines.Add("game.exe,100,0xA,DXGI,Hardware: Independent Flip,$type,$shown,$ms")
    if ($i % 20 -eq 0) { $pmLines.Add('overlay.exe,200,0xB,DXGI,Composed: Flip,Application,16.000000,16.000000') }
}
$pmLines.Add('game.exe,100,0xA,DXGI,Hardware: Independent Flip,Application,NA,NA')
$pmFrames = @(Read-PresentMonCsv -Lines $pmLines.ToArray())
$fs = Get-FrameStats -Frames $pmFrames
Check 'FrameBenchmark: the busiest swap chain is read, numbers in invariant culture, NA lines skipped' ($pmFrames.Count -eq 1200 -and @($pmFrames | Where-Object { $_.Dropped }).Count -eq 5)
Check 'FrameBenchmark: the 1 % low is the 99th percentile frame time, pauses and trimmed edges are left out' ($fs.P99Ms -eq 30 -and $fs.Pauses -eq 1 -and $fs.AvgMs -gt 10 -and $fs.AvgMs -lt 11 -and $fs.StuttersPerMin -gt 0 -and $fs.DroppedPct -gt 0 -and $fs.PresentMode -eq 'Hardware: Independent Flip' -and $fs.GeneratedFrames -eq 3 -and $fs.Frames -lt 1199)
Check 'FrameBenchmark: too few frames give no result, a CSV without frame times is refused' ($null -eq (Get-FrameStats -Frames @($pmFrames | Select-Object -First 20)) -and $(try { [void](Read-PresentMonCsv -Lines @('Application,ProcessID,SwapChainAddress', 'x,1,0xA')); $false } catch { $_.Exception.Message -match "no 'MsBetweenPresents' column" }))
Check 'FrameBenchmark: PresentMon is one pinned release checked by SHA256 before every use, from an administrators only folder' ($PresentMonSha256 -match '^[0-9A-F]{64}$' -and $PresentMonUrl -like "*/v$PresentMonVersion/PresentMon-$PresentMonVersion-x64.exe" -and $perfText -match '(?s)function Get-PresentMon \{\s+\$dir = Join-Path \$StateDir .tools.' -and $perfText -match "Checked every time, not only after the download")

# VM test of 11 Nov 2026: the first benchmark ran at 92.5 % CPU, the plan name was printed raw, and the boot time
# repeated the boot before the run.
function New-BusyBench([double]$Median) { [pscustomobject]@{ Metrics = [pscustomobject]@{ 'Idle CPU over 60 s (%)' = [pscustomobject]@{ Median = $Median } } } }
Check 'Benchmark: a run with median CPU use above the busy limit is flagged, a quiet one is not' ((Test-BenchmarkBusy (New-BusyBench 92.5)) -eq 92.5 -and $null -eq (Test-BenchmarkBusy (New-BusyBench 8)) -and $null -eq (Test-BenchmarkBusy ([pscustomobject]@{ Metrics = [pscustomobject]@{} })))
$planEn = 'Power Scheme GUID: a08e8239-bfef-4694-87b7-ea2a0a515204  (Tweaked Performance (High))'
$planPt = 'GUID do Esquema de Energia: 381b4222-f694-41f0-9685-ff5bb260df2e  (Equilibrado)'
Check 'Benchmark: the power plan name is read after the GUID, brackets in the name included, in any language' ((Get-ActivePlanName -Text $planEn) -eq 'Tweaked Performance (High)' -and (Get-ActivePlanName -Text $planPt) -eq 'Equilibrado')
function New-BootEvent([datetime]$When, [int]$Ms) {
    $e = [pscustomobject]@{ TimeCreated = $When; Xml = "<Event><EventData><Data Name='BootTime'>$Ms</Data></EventData></Event>" }
    $e | Add-Member -MemberType ScriptMethod -Name ToXml -Value { $this.Xml }
    $e
}
$boot = Get-Date '2026-11-11T19:01:00'
$stale = Get-BootTimesSinceBoot -Max 3 -LastBoot $boot -Events @((New-BootEvent $boot.AddHours(-2) 109642), (New-BootEvent $boot.AddHours(-5) 39005))
$fresh = Get-BootTimesSinceBoot -Max 3 -LastBoot $boot -Events @((New-BootEvent $boot.AddMinutes(3) 45000), (New-BootEvent $boot.AddHours(-2) 109642))
$none = Get-BootTimesSinceBoot -Max 3 -LastBoot $boot -Events @()
Check 'Benchmark: boot time counts only when Windows recorded the current boot, so an old result is not shown as new' (-not $stale.Current -and @($stale.Times).Count -eq 0 -and $fresh.Current -and @($fresh.Times).Count -eq 2 -and @($fresh.Times)[0] -eq 45 -and $none.Current -and @($none.Times).Count -eq 0)
$hub = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Enum\USB\ROOT_HUB30\5&11106705&0&0\Device Parameters\WDF'
Check 'Revert check: values Windows sets itself match, the USB root hub by wildcard; other devices and values do not' ((Test-WindowsRewritten -Path 'HKEY_CURRENT_USER\System\GameConfigStore' -Name 'GameDVR_Enabled') -and (Test-WindowsRewritten -Path $hub -Name 'IdleInWorkingState') -and (Test-WindowsRewritten -Path 'HKEY_CURRENT_USER\Software\Microsoft\Windows\DWM' -Name 'AccentColor') -and -not (Test-WindowsRewritten -Path ($hub -replace 'USB\\ROOT_HUB30', 'PCI\VEN_8086') -Name 'IdleInWorkingState') -and -not (Test-WindowsRewritten -Path $hub -Name 'EnhancedPowerManagementEnabled') -and $text -notmatch '\$WindowsRewrittenValues -contains')
Check 'Revert check: tasks UsoSvc sets itself are notes (Update Orchestrator), other tasks still warn' ( (Test-NameMatch '\Microsoft\Windows\UpdateOrchestrator\Schedule Work' $WindowsManagedTasks) -and -not (Test-NameMatch '\Microsoft\Windows\Application Experience\ProgramDataUpdater' $WindowsManagedTasks) -and $text -match 'Test-NameMatch "\$\(\$t\.Path\)\$\(\$t\.Name\)" \$WindowsManagedTasks')
Check 'Benchmark: 5 repetitions and 60 idle seconds by default, a named baseline, DPC and ISR as time share, and VM results marked' ($perfText -match '\[int\]\$BenchmarkRuns = 5' -and $perfText -match '\[int\]\$BenchmarkIdleSeconds = 60' -and $perfText -match 'benchmark-baseline-\$BenchmarkBaseline\.json' -and $perfText -match "'DPC time share \(%\)'" -and $perfText -match "'Interrupt \(ISR\) time share \(%\)'" -and $perfText -match 'ValidForPerformance = \(-not \$machine\.VirtualMachine\)' -and $perfText -match 'not performance evidence')

# B-02: the security trade-offs keep their defaults, and the plan says what each one weakens.
$script:Opt = @{ SpectreMeltdownOff = $true; CoreIsolation = $true; Uac = $true }
$tradeoffs = @(Get-SecurityTradeoffs)
$script:Opt = @{ SpectreMeltdownOff = $false; CoreIsolation = $true; Uac = $false }
$onlyCore = @(Get-SecurityTradeoffs)
Check 'Security trade-offs: on by default, and the plan names what SpectreMeltdownOff, CoreIsolation and Uac weaken' ($OptionInfo['SpectreMeltdownOff'][0] -and $OptionInfo['CoreIsolation'][0] -and $OptionInfo['Uac'][0] -and $tradeoffs.Count -eq 3 -and $tradeoffs[0] -match 'Spectre variant 2 and Meltdown' -and $tradeoffs[1] -match 'memory integrity' -and $tradeoffs[2] -match 'administrator rights' -and $onlyCore.Count -eq 1 -and $text -match 'Write-Log "  Security trade-off: \$line" ''WARN''')

# B-03: the timer service stays on by default, but is skipped where it does nothing or drains a battery.
$w10 = Get-TimerSkipReason -Build 19045 -HasBattery $false -Force $false
$bat = Get-TimerSkipReason -Build 26200 -HasBattery $true -Force $false
Check 'Timer service: on by default, skipped on Windows 10 and with a battery (each with its reason), installed on a Windows 11 desktop or when forced' ($OptionInfo['TimerResolution'][0] -and $w10 -match 'per process' -and $bat -match 'battery' -and $null -eq (Get-TimerSkipReason -Build 26200 -HasBattery $false -Force $false) -and $null -eq (Get-TimerSkipReason -Build 22000 -HasBattery $true -Force $true) -and $null -ne (Get-TimerSkipReason -Build 19045 -HasBattery $true -Force $true))
Check 'Timer service: the skip is logged with its reason and the health check reports it as a note, not a failure' ($text -match 'Write-Log "Timer resolution service skipped: \$skip\." ''WARN''' -and $text -match "Write-Health 'INFO' 'System' `"Timer resolution service not installed on this PC: \`$timerSkip\.`"")

# B-04: hardware accelerated GPU scheduling is its own option, on by default, and needs a WDDM 2.7 display driver.
Check 'HAGS: its upstream group belongs to HardwareGpuScheduling, on by default and Documented' ((Get-RegGroupOption 'Turn on hardware accelerated GPU scheduling') -eq 'HardwareGpuScheduling' -and $OptionInfo['HardwareGpuScheduling'][0] -and $OptionInfo['HardwareGpuScheduling'][2] -eq 'Documented' -and @($ops | Where-Object { $_.Name -eq 'HwSchMode' -and (Get-RegOpOption $_) -eq 'HardwareGpuScheduling' }).Count -eq 1)
Check 'HAGS: a WDDM 2.7 or later driver qualifies, older and basic display drivers do not, one capable adapter is enough' ((Test-HagsDriverSupport @('31.0.15.5222')) -and (Test-HagsDriverSupport @('27.21.14.6079')) -and -not (Test-HagsDriverSupport @('26.20.100.7262')) -and -not (Test-HagsDriverSupport @('10.0.26100.1')) -and -not (Test-HagsDriverSupport @()) -and (Test-HagsDriverSupport @('10.0.26100.1', '32.0.101.6078')))
Check 'HAGS: an unsupported driver skips the value in the import and the health check, with the reason' ($text -match 'if \(\$gated\.ContainsKey\(\$Ctx\.JournalOption\)\) \{ \$byOption\+\+; continue \}' -and $text -match 'if \(\$gated\.ContainsKey\(\$optName\)\) \{ continue \}' -and $text -match "Write-Log `"\`$g skipped on this PC: ")

# B-05: memory compression is turned off only with 32 GB of RAM or more, in the run and in the health check alike.
Check 'Memory compression: off from 32 GB of RAM, kept below; the run and the health check use the same rule' (-not (Test-MemoryCompressionTarget 8.5) -and -not (Test-MemoryCompressionTarget 16) -and -not (Test-MemoryCompressionTarget 31.9) -and (Test-MemoryCompressionTarget 32) -and (Test-MemoryCompressionTarget 64) -and @([regex]::Matches($text, 'Test-MemoryCompressionTarget -RamGB \$ram')).Count -eq 2 -and $text -notmatch '\$ram -(le|gt) 8\b')

# A-10: every action is pinned to a commit with its tag in a comment; the release attests build provenance; the CI
# check that fails on a stale generated script stays.
$workflowDir = Join-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) '.github\workflows'
$uses = @(Get-ChildItem -LiteralPath $workflowDir -Filter '*.yml' | ForEach-Object { Select-String -LiteralPath $_.FullName -Pattern '^\s*-?\s*uses:\s*(\S+)(.*)$' } | ForEach-Object { [pscustomobject]@{ File = $_.Filename; Ref = $_.Matches[0].Groups[1].Value; Rest = $_.Matches[0].Groups[2].Value } } | Where-Object { $_.Ref -notlike './*' })
$unpinned = @($uses | Where-Object { $_.Ref -notmatch '@[0-9a-f]{40}$' -or $_.Rest -notmatch '^\s+#\s+v\d+(\.\d+)*\s*$' })
Check 'Workflows: every action is pinned to a commit SHA with its release tag in a comment' ($uses.Count -ge 7 -and $unpinned.Count -eq 0) (@($unpinned | ForEach-Object { "$($_.File): $($_.Ref)" }) -join ', ')
$release = [IO.File]::ReadAllText((Join-Path $workflowDir 'windows-release.yml'))
$build = [IO.File]::ReadAllText((Join-Path $workflowDir 'windows-build.yml'))
Check 'Workflows: the release attests build provenance for the script and the zip, with the permissions it needs' ($release -match 'uses: actions/attest-build-provenance@[0-9a-f]{40}' -and $release -match 'dist/FocusedTweaks\.ps1' -and $release -match 'dist/FocusedTweaks\.zip' -and $release -match 'id-token: write' -and $release -match 'attestations: write' -and $readmeText -match 'gh attestation verify' -and $readmeText -match 'does not protect against a compromised release')
Check 'Workflows: CI still fails when the committed script or docs/OPTIONS.md differ from a fresh build' ($build -match 'git diff --ignore-cr-at-eol --exit-code -- windows/FocusedTweaks\.ps1 windows/docs/OPTIONS\.md')

# The VM test of 11 Nov 2026 was refused as managed: Windows creates 'Local', 'Cloud' and 'Deploy Authority' enrolments
# itself. Those must not count as MDM; a real provider such as Intune's 'MS DM Server' must.
Check 'Pre flight: the enrolments Windows creates itself are not MDM, a real provider is' (-not (Test-MdmProvider 'Local Authority') -and -not (Test-MdmProvider 'Cloud Authority') -and -not (Test-MdmProvider 'Deploy Authority') -and -not (Test-MdmProvider '') -and (Test-MdmProvider 'MS DM Server') -and $text -match 'if \(\(Test-MdmProvider \$provider\) -and')

$keep = 'C:\Users\x\AppData\Local\Temp\sub\FocusedTweaks.ps1', 'C:\ProgramData\FocusedTweaks'
Check 'Cleanup protects the folder holding the script and the state folder' ((Test-ProtectedPath 'C:\Users\x\AppData\Local\Temp\sub' -Keep $keep) -and (Test-ProtectedPath 'C:\ProgramData\FocusedTweaks' -Keep $keep) -and -not (Test-ProtectedPath 'C:\Users\x\AppData\Local\Temp\other' -Keep $keep))

# A service Windows disables itself (RemoteRegistry) must not be blamed on the script; one the script changed must be.
$svcKey = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\'
$script:State = @{ Registry = [System.Collections.Generic.List[object]]::new() }
$script:State.Registry.Add([pscustomobject]@{ Path = $svcKey + 'DiagTrack'; Name = 'Start'; Existed = $true; Kind = 'DWord'; Value = 2 })
$script:State.Registry.Add([pscustomobject]@{ Path = $svcKey + 'AlreadyOff'; Name = 'Start'; Existed = $true; Kind = 'DWord'; Value = 4 })
Check 'Health check blames a disabled service only when the script changed it' ((Test-ServiceStartChanged 'DiagTrack') -and -not (Test-ServiceStartChanged 'RemoteRegistry') -and -not (Test-ServiceStartChanged 'AlreadyOff'))

# Values from the state file are quoted before they reach a TrustedInstaller command, including typographic quotes.
$hostile = "x'; Remove-Item C:\; '" + [char]0x2019 + "; calc; " + [char]0x2018
Check 'Quoting keeps hostile text inside one string literal' ((Invoke-Expression (ConvertTo-PsLiteral $hostile)) -ceq $hostile)

# Cleanup must remove a junction as a link and leave its target alone (Windows PowerShell 5.1 -Recurse would follow it).
function Write-Log { param([string]$Message, [string]$Level = 'INFO') }
$Ctx.DryRun = $false
$root = Join-Path ([IO.Path]::GetTempPath()) ('ft-test-' + [guid]::NewGuid().ToString('N'))
$victim = Join-Path $root 'victim'; $target = Join-Path $root 'target'
New-Item -ItemType Directory -Path $victim, (Join-Path $target 'sub'), (Join-Path $victim 'real\inner') -Force | Out-Null
Set-Content -LiteralPath (Join-Path $victim 'real\inner\a.txt') -Value 'a'
Set-Content -LiteralPath (Join-Path $target 'keep.txt') -Value 'keep'
Set-Content -LiteralPath (Join-Path $target 'sub\keep2.txt') -Value 'keep2'
Set-Content -LiteralPath (Join-Path $victim 'ro.txt') -Value 'ro'; Set-ItemProperty -LiteralPath (Join-Path $victim 'ro.txt') -Name IsReadOnly -Value $true
Set-Content -LiteralPath (Join-Path $victim 'skipme.txt') -Value 'skip'
New-Item -ItemType Junction -Path (Join-Path $victim 'link') -Target $target | Out-Null
Clear-FolderContents -Label 'test' -Path $victim -Skip 'skipme*'
Check 'Cleanup keeps the junction target and its files' ((Test-Path -LiteralPath (Join-Path $target 'keep.txt')) -and (Test-Path -LiteralPath (Join-Path $target 'sub\keep2.txt')))
Check 'Cleanup removes the junction, real folders and read-only files' (-not (Test-Path -LiteralPath (Join-Path $victim 'link')) -and -not (Test-Path -LiteralPath (Join-Path $victim 'real')) -and -not (Test-Path -LiteralPath (Join-Path $victim 'ro.txt')))
Check 'Cleanup honours the skip pattern' (Test-Path -LiteralPath (Join-Path $victim 'skipme.txt'))
Remove-Item -LiteralPath $root -Recurse -Force

$hosts = "127.0.0.1 localhost`r`n# FocusedTweaks BEGIN t`r`n0.0.0.0 a.com`r`n# FocusedTweaks END t`r`n"
Check 'Hosts block removal leaves other lines alone' ((Remove-HostsText -Text $hosts -Name 't') -eq "127.0.0.1 localhost`r`n")

# docs\OPTIONS.md is generated by the build; it must list every option with its current default and description.
$optionsDoc = [IO.File]::ReadAllText((Join-Path (Split-Path $PSScriptRoot -Parent) 'docs\OPTIONS.md'))
$stale = @($OptionInfo.Keys | Where-Object {
        $row = '| `{0}` | {1} |' -f $_, $(if ($OptionInfo[$_][0]) { 'on' } else { 'off' })
        -not $optionsDoc.Contains($row) -or -not $optionsDoc.Contains(($OptionInfo[$_][1] -replace '\|', '/'))
    })
# C-3: every option has an evidence tier; Measured and Documented ones name their source.
$untiered = @($OptionInfo.Keys | Where-Object { @($OptionInfo[$_]).Count -ne 4 -or $EvidenceTiers -notcontains $OptionInfo[$_][2] })
$unsourced = @($OptionInfo.Keys | Where-Object { @($OptionInfo[$_]).Count -eq 4 -and $OptionInfo[$_][2] -in 'Measured', 'Documented' -and $OptionInfo[$_][3] -notlike 'https://*' })
Check 'Every option has an evidence tier (Measured, Documented, Folklore or n/a)' ($untiered.Count -eq 0) ($untiered -join ', ')
Check 'Every Measured or Documented option links its source' ($unsourced.Count -eq 0) ($unsourced -join ', ')
$tierRows = @($OptionInfo.Keys | Where-Object { -not $optionsDoc.Contains(('| `{0}` |' -f $_)) -or -not ($optionsDoc -match ('(?m)^\| `{0}` \|[^
]*\| (\[{1}\]\(|{1} \|)' -f $_, [regex]::Escape($OptionInfo[$_][2]))) })
Check 'docs\OPTIONS.md and -ListOptions show the evidence tier' ($tierRows.Count -eq 0 -and $text -match "\`$OptionInfo\[\`$k\]\[2\]") ($tierRows -join ', ')
Check 'docs\OPTIONS.md lists every option with its default and description (rebuild if not)' ($stale.Count -eq 0) ($stale -join ', ')

$vmTool = Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\Test-InVm.ps1'
$vmErrs = $null; $vmTokens = $null
$vmAst = [System.Management.Automation.Language.Parser]::ParseFile($vmTool, [ref]$vmTokens, [ref]$vmErrs)
Check 'tools\Test-InVm.ps1 parses without errors' ($vmErrs.Count -eq 0) ($vmErrs | ForEach-Object { "$($_.Extent.StartLineNumber): $($_.Message)" } | Out-String)
$vmText = [IO.File]::ReadAllText($vmTool)
Check 'tools\Test-InVm.ps1 is ASCII and never starts FocusedTweaks on this PC' (($vmText -cmatch '^[\x00-\x7F]*$') -and ($vmText -notmatch '(?m)^\s*&\s*\$scriptFile'))

# Every other script in the repo parses in this PowerShell and is ASCII.
$windowsDir = Split-Path $PSScriptRoot -Parent
foreach ($tool in @(Get-ChildItem -Path (Join-Path $windowsDir 'tools\*.ps1') | Where-Object { $_.Name -notin 'Test-InVm.ps1' })) {
    $tErrs = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($tool.FullName, [ref]$null, [ref]$tErrs)
    $tText = [IO.File]::ReadAllText($tool.FullName)
    Check "tools\$($tool.Name) parses and is ASCII" ($tErrs.Count -eq 0 -and $tText -cmatch '^[\x00-\x7F]*$') ($tErrs | ForEach-Object { "$($_.Extent.StartLineNumber): $($_.Message)" } | Out-String)
}
$smokeText = [IO.File]::ReadAllText((Join-Path $windowsDir 'tools\Test-Smoke.ps1'))
Check 'tools\Test-Smoke.ps1 refuses to run outside GitHub Actions' ($smokeText -match "GITHUB_ACTIONS -ne 'true'")

# Windows PowerShell 5.1 turns redirected stderr of a native command into errors that stop the script under 'Stop'
# (2>&1 into a pipe, *> $null). Native output goes through Invoke-Native, or through cmd.exe with its own >nul 2>&1.
$risky = @([regex]::Matches($text, '(?m)^[^\r\n#]*(\*>\s*\$null|2>&1\s*\)\s*\|)[^\r\n]*$') | Where-Object { $_.Value -notmatch 'cmd\.exe' } | ForEach-Object { $_.Value.Trim() })
Check 'No native command redirects stderr in a way that stops the script under Windows PowerShell 5.1' ($risky.Count -eq 0) ($risky -join ' | ')

if ($script:fail -gt 0) { Write-Host "`n$script:fail check(s) failed." -ForegroundColor Red; exit 1 }
Write-Host "`nAll checks passed." -ForegroundColor Green
