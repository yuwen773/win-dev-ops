#requires -Version 5.1
<#
.SYNOPSIS
    100% read-only 6-phase Windows 10/11 performance, memory, power, S0ix sleep,
    and background-tax auditor. Works without Administrator privileges and emits
    both a readable report and an optional structured JSON snapshot for before/after
    comparison via compare-perf.ps1.
#>
param(
    [string]$OutJson,
    [switch]$SkipBatteryXml,
    [int]$TopProcesses = 12,
    [int]$TopPoolTags = 12
)

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'perf-common.ps1')

function Write-Banner([string]$Title) {
    Write-Output ""
    Write-Output "================================================================"
    Write-Output "  $Title"
    Write-Output "================================================================"
}

$ts = Get-Date
$isAdmin = Test-IsAdministrator

# ------------------------------------------------------------------
# PHASE 0: Host Hardware, OS, Locale, Privilege & Uptime
# ------------------------------------------------------------------
Write-Banner "PHASE 0: Host Baseline & Privilege"
$os = Get-CimInstance Win32_OperatingSystem
$cs = Get-CimInstance Win32_ComputerSystem
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$gpus = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)
$batteries = @(Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)
$uptime = $ts - $os.LastBootUpTime
$sysLocale = (Get-WinSystemLocale).Name
$uiLocale = (Get-UICulture).Name

$acPowerOnline = $false
if ($batteries.Count -eq 0) {
    $acPowerOnline = $true
} elseif ($batteries[0].BatteryStatus -in @(2, 6, 7, 8, 9)) {
    $acPowerOnline = $true
}

Write-Output ("IsAdmin         : {0}" -f $isAdmin)
Write-Output ("OS              : {0} (Build {1}, {2})" -f $os.Caption, $os.BuildNumber, $os.OSArchitecture)
Write-Output ("Locale          : System={0} | UI={1}" -f $sysLocale, $uiLocale)
Write-Output ("FormFactor      : {0} (ACOnline={1})" -f $(if ($batteries.Count -gt 0) { "Laptop/Battery" } else { "Desktop" }), $acPowerOnline)
Write-Output ("CPU             : {0} ({1}C/{2}T, Max={3}MHz, Cur={4}MHz)" -f $cpu.Name.Trim(), $cpu.NumberOfCores, $cpu.NumberOfLogicalProcessors, $cpu.MaxClockSpeed, $cpu.CurrentClockSpeed)
Write-Output ("GPUs ({0})        : {1}" -f $gpus.Count, (($gpus | ForEach-Object { $_.Name }) -join ' | '))
Write-Output ("Uptime          : {0}d {1}h {2}m (Boot: {3})" -f $uptime.Days, $uptime.Hours, $uptime.Minutes, $os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm'))

# ------------------------------------------------------------------
# PHASE 1: Memory, Ghost RAM & Zero-Admin Kernel Pool Tags
# ------------------------------------------------------------------
Write-Banner "PHASE 1: Memory, Ghost RAM & Kernel Pool Attribution"
$mem = Get-LocaleIndependentMemorySnapshot
$wmiMem = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory -ErrorAction SilentlyContinue
$pagesPerSec = if ($wmiMem) { [int]$wmiMem.PagesPersec } else { 0 }

$procs = @(Get-Process -ErrorAction SilentlyContinue)
$sumWS = [math]::Round((($procs | Measure-Object -Property WorkingSet64 -Sum).Sum) / 1GB, 2)
$sumPM = [math]::Round((($procs | Measure-Object -Property PrivateMemorySize64 -Sum).Sum) / 1GB, 2)
$ghostWS = [math]::Round($mem.PhysicalInUseGB - $sumWS, 2)
$ghostCommit = [math]::Round($mem.CommitTotalGB - $sumPM, 2)

Write-Output ("Physical RAM    : {0} / {1} GB ({2}%) | Avail={3} GB | Pages/s={4}" -f $mem.PhysicalInUseGB, $mem.PhysicalTotalGB, $mem.PhysicalInUsePct, $mem.PhysicalAvailableGB, $pagesPerSec)
Write-Output ("Commit Charge   : {0} / {1} GB ({2}%) | Peak={3} GB" -f $mem.CommitTotalGB, $mem.CommitLimitGB, $mem.CommitPct, $mem.CommitPeakGB)
Write-Output ("Kernel Memory   : Total={0} GB | NonPaged={1} GB | Paged={2} GB | SysCache={3} GB" -f $mem.KernelTotalGB, $mem.KernelNonPagedGB, $mem.KernelPagedGB, $mem.SystemCacheGB)
Write-Output ("Ghost RAM Delta : (OS_InUse - Sum_WS)={0} GB | (Commit - Sum_Private)={1} GB | Handles={2}" -f $ghostWS, $ghostCommit, $mem.HandleCount)

$poolTags = @(Get-TopKernelPoolTags -Top $TopPoolTags)
if ($poolTags.Count -gt 0) {
    Write-Output "--- Top Non-Paged Pool Tags (Zero-Admin NtQuerySystemInformation) ---"
    $poolTags | Format-Table Tag, NonPagedMB, PagedMB, NonPagedNetAllocs -AutoSize | Out-String | Write-Output
}

$pfs = @(Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue)
foreach ($pf in $pfs) {
    Write-Output ("PageFile        : {0} | Alloc={1} MB | Cur={2} MB | Peak={3} MB" -f $pf.Name, $pf.AllocatedBaseSize, $pf.CurrentUsage, $pf.PeakUsage)
}

$wslCfgPath = Join-Path $env:USERPROFILE '.wslconfig'
$hasWslCfg = Test-Path -LiteralPath $wslCfgPath
$vmmem = @($procs | Where-Object { $_.ProcessName -match '^vmmem' })
$vmmemPrivGB = if ($vmmem.Count -gt 0) { [math]::Round((($vmmem | Measure-Object PrivateMemorySize64 -Sum).Sum) / 1GB, 2) } else { 0 }
Write-Output ("WSL2 / .wslconfig: vmmemPriv={0} GB | .wslconfig={1}" -f $vmmemPrivGB, $hasWslCfg)

$procGroups = @($procs | Group-Object ProcessName | ForEach-Object {
    $grp = $_.Group
    [PSCustomObject]@{
        Name    = $_.Name
        Count   = $grp.Count
        PrivGB  = [math]::Round((($grp | Measure-Object PrivateMemorySize64 -Sum).Sum) / 1GB, 2)
        WorkGB  = [math]::Round((($grp | Measure-Object WorkingSet64 -Sum).Sum) / 1GB, 2)
        Handles = [int](($grp | Measure-Object HandleCount -Sum).Sum)
        CPU_s   = [math]::Round((($grp | Measure-Object CPU -Sum).Sum), 1)
    }
})

Write-Output "--- Top $TopProcesses Process Groups by Private Memory ---"
$topMemGroups = @($procGroups | Sort-Object PrivGB -Descending | Select-Object -First $TopProcesses)
$topMemGroups | Format-Table -AutoSize | Out-String | Write-Output

# ------------------------------------------------------------------
# PHASE 2: CPU, DPC/Interrupt, Disk & Power Mode Overlay
# ------------------------------------------------------------------
Write-Banner "PHASE 2: CPU, DPC/Interrupt, Disk & Power Mode"
$schemeLine = (powercfg /getactivescheme 2>$null) -join ' '
$activeSchemeGuid = if ($schemeLine -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') { $Matches[1].ToLowerInvariant() } else { '' }
$psKey = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes' -ErrorAction SilentlyContinue
$acOverlayGuid = if ($psKey -and $psKey.ActiveOverlayAcPowerScheme) { [string]$psKey.ActiveOverlayAcPowerScheme } else { '00000000-0000-0000-0000-000000000000' }
$dcOverlayGuid = if ($psKey -and $psKey.ActiveOverlayDcPowerScheme) { [string]$psKey.ActiveOverlayDcPowerScheme } else { '00000000-0000-0000-0000-000000000000' }
$acOverlayLabel = Resolve-OverlayLabel $acOverlayGuid
$dcOverlayLabel = Resolve-OverlayLabel $dcOverlayGuid

$standbyIdle = Get-PowerIdleSeconds -SubgroupAlias 'SUB_SLEEP' -SettingAlias 'STANDBYIDLE'
$videoIdle   = Get-PowerIdleSeconds -SubgroupAlias 'SUB_VIDEO' -SettingAlias 'VIDEOIDLE'

Write-Output ("Active Scheme   : {0}" -f $activeSchemeGuid)
Write-Output ("AC Overlay      : {0} ({1})" -f $acOverlayGuid, $acOverlayLabel)
Write-Output ("DC Overlay      : {0} ({1})" -f $dcOverlayGuid, $dcOverlayLabel)
Write-Output ("Idle Timeouts   : Video AC={0}s / DC={1}s | Sleep AC={2}s / DC={3}s" -f $videoIdle.AcSeconds, $videoIdle.DcSeconds, $standbyIdle.AcSeconds, $standbyIdle.DcSeconds)

$procPerf = Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction SilentlyContinue
$sysPerf = Get-CimInstance Win32_PerfFormattedData_PerfOS_System -ErrorAction SilentlyContinue
$dpcPct = if ($procPerf) { [int]$procPerf.PercentDPCTime } else { 0 }
$intPct = if ($procPerf) { [int]$procPerf.PercentInterruptTime } else { 0 }
$cpuPct = if ($procPerf) { [int]$procPerf.PercentProcessorTime } else { 0 }
$queueLen = if ($sysPerf) { [int]$sysPerf.ProcessorQueueLength } else { 0 }
Write-Output ("CPU / DPC       : Total={0}% | DPC={1}% | Interrupt={2}% | QueueLen={3}" -f $cpuPct, $dpcPct, $intPct, $queueLen)

$disks = @(Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne '_Total' })
foreach ($d in $disks) {
    Write-Output ("Disk [{0}]      : Busy={1}% | Queue={2} | Read={3} MB/s | Write={4} MB/s" -f $d.Name, $d.PercentDiskTime, $d.CurrentDiskQueueLength, [math]::Round($d.DiskReadBytesPersec/1MB,2), [math]::Round($d.DiskWriteBytesPersec/1MB,2))
}

Write-Output "--- Top 10 Process Groups by Cumulative CPU Seconds ---"
$topCpuGroups = @($procGroups | Sort-Object CPU_s -Descending | Select-Object -First 10)
$topCpuGroups | Select-Object Name, Count, CPU_s, PrivGB | Format-Table -AutoSize | Out-String | Write-Output

# ------------------------------------------------------------------
# PHASE 3: Sleep States (S0ix/S3), Wake Armed & Battery XML
# ------------------------------------------------------------------
Write-Banner "PHASE 3: Sleep States, Wake Sources & Battery"
$sleepRaw = (powercfg /availablesleepstates 2>$null) -join "`n"
$supportsS0 = ($sleepRaw -match 'S0')
$wakeArmed = @(powercfg /devicequery wake_armed 2>$null | Where-Object { $_ -and $_.Trim() -ne '' -and $_ -notmatch '^NONE$|^无$' } | ForEach-Object { $_.Trim() })
Write-Output ("S0ix Detected   : {0}" -f $supportsS0)
Write-Output ("Wake Armed ({0})  : {1}" -f $wakeArmed.Count, ($wakeArmed -join '; '))

$batteryHealthPct = $null
$batteryCycles = $null
if ($batteries.Count -gt 0 -and -not $SkipBatteryXml) {
    $brXml = Join-Path $env:TEMP ("perf_audit_battery_{0}.xml" -f $PID)
    try {
        $null = powercfg /batteryreport /xml /output $brXml 2>$null
        if (Test-Path -LiteralPath $brXml) {
            [xml]$bdoc = Get-Content -LiteralPath $brXml -Encoding UTF8
            $bnode = $bdoc.BatteryReport.Batteries.Battery | Select-Object -First 1
            if ($bnode -and [double]$bnode.DesignCapacity -gt 0) {
                $batteryHealthPct = [math]::Round(([double]$bnode.FullChargeCapacity / [double]$bnode.DesignCapacity) * 100, 1)
                $batteryCycles = $bnode.CycleCount
                Write-Output ("Battery Health  : {0}% ({1} / {2} mWh, Cycles={3})" -f $batteryHealthPct, $bnode.FullChargeCapacity, $bnode.DesignCapacity, $batteryCycles)
            }
        }
    } catch {
        Write-Output "Battery Health  : XML report unavailable"
    } finally {
        if (Test-Path -LiteralPath $brXml) { Remove-Item -LiteralPath $brXml -Force -ErrorAction SilentlyContinue }
    }
}

# ------------------------------------------------------------------
# PHASE 4: Startup, 3rd-Party Services, Scheduled Tasks & Event Logs
# ------------------------------------------------------------------
Write-Banner "PHASE 4: Startup, Services, Scheduled Tasks & Events"
$hkcuApp = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' -ErrorAction SilentlyContinue
$enabledStartupNames = @()
if ($hkcuApp) {
    foreach ($prop in @($hkcuApp.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' })) {
        $b = $prop.Value
        if ($b -is [byte[]] -and $b.Length -ge 1 -and (($b[0] -band 1) -eq 0)) {
            $enabledStartupNames += $prop.Name
        }
    }
}
$svcs = @(Get-CimInstance Win32_Service -Filter "State='Running'" -ErrorAction SilentlyContinue)
$thirdPartySvcs = @($svcs | Where-Object { $_.PathName -and $_.PathName -notmatch 'svchost\.exe|C:\\WINDOWS\\system32\\|C:\\Windows\\System32\\' })
$nonMsTasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.State -ne 'Disabled' -and $_.TaskPath -notlike '\Microsoft\*' })

Write-Output ("HKCU Enabled Run: {0} ({1})" -f $enabledStartupNames.Count, ($enabledStartupNames -join ', '))
Write-Output ("Running Services: Total={0} | Non-System32={1}" -f $svcs.Count, $thirdPartySvcs.Count)
Write-Output ("Non-MS Tasks    : {0} enabled" -f $nonMsTasks.Count)

$since7d = $ts.AddDays(-7)
$s0Exits7d = 0
$throttle7d = 0
try {
    $s0Exits7d = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-Power'; Id=507; StartTime=$since7d} -ErrorAction Stop).Count
} catch { $s0Exits7d = 0 }
try {
    $throttle7d = @(Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-Processor-Power'; Id=37; StartTime=$since7d} -ErrorAction Stop).Count
} catch { $throttle7d = 0 }
Write-Output ("Events (7d)     : ModernStandbyExits(507)={0} | CpuThermalThrottle(37)={1}" -f $s0Exits7d, $throttle7d)

# ------------------------------------------------------------------
# PHASE 5: Security Center AV & Core Services
# ------------------------------------------------------------------
Write-Banner "PHASE 5: Active AV & Core OS Services"
$avList = @()
try {
    $avList = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction Stop | ForEach-Object {
        $rtOn = (([int]$_.productState -band 0x1000) -ne 0)
        "{0} (RT={1})" -f $_.displayName, $rtOn
    })
} catch {}
$thirdPartyAvRunning = @($thirdPartySvcs | Where-Object { $_.Name -match 'HipsDaemon|avp|SavService|MBAMService|ekrn|Avast|AVG|360' } | ForEach-Object { $_.Name })
Write-Output ("SecurityCenter2 : {0}" -f $(if ($avList.Count -gt 0) { $avList -join '; ' } else { 'Unavailable' }))
Write-Output ("3rd-Party AV Svc: {0}" -f $(if ($thirdPartyAvRunning.Count -gt 0) { $thirdPartyAvRunning -join ', ' } else { 'None detected' }))

# ------------------------------------------------------------------
# PHASE 6: Automated Finding Flags & Structured Snapshot Export
# ------------------------------------------------------------------
$findings = @()
if ($mem.PhysicalInUsePct -ge 85) { $findings += "P0_HIGH_RAM_PRESSURE ($($mem.PhysicalInUsePct)%)" }
if ($mem.KernelNonPagedGB -ge 1.2) { $findings += "P0_HIGH_NONPAGED_POOL ($($mem.KernelNonPagedGB) GB)" }
if ($mem.CommitPeakGB -ge ($mem.CommitLimitGB * 0.95)) { $findings += "P0_COMMIT_PEAK_CEILING ($($mem.CommitPeakGB)/$($mem.CommitLimitGB) GB)" }
if ($acPowerOnline -and $acOverlayGuid -eq '961cc777-2547-4f9d-8174-7d86181b8a7a') { $findings += "P0_AC_POWER_OVERLAY_EFFICIENCY" }
if ($supportsS0 -and ($wakeArmed -match 'mouse').Count -gt 0) { $findings += "P1_MOUSE_WAKE_ARMED_IN_S0IX" }
if ($thirdPartySvcs.Count -ge 10) { $findings += "P1_HIGH_3P_RUNNING_SERVICES ($($thirdPartySvcs.Count))" }
if ($nonMsTasks.Count -ge 10) { $findings += "P1_HIGH_NONMS_SCHEDULED_TASKS ($($nonMsTasks.Count))" }
if (-not $isAdmin) { $findings += "INFO_NON_ADMIN_DEEP_SLEEPSTUDY_REQUIRES_UAC" }

Write-Banner "FINDING FLAGS"
if ($findings.Count -eq 0) {
    Write-Output "No P0/P1 anomalies detected."
} else {
    foreach ($f in $findings) { Write-Output ("  - " + $f) }
}

$snapshot = [PSCustomObject]@{
    schema_version = 1
    captured_at    = $ts.ToString('o')
    is_admin       = $isAdmin
    host           = [PSCustomObject]@{
        os_build        = $os.BuildNumber
        system_locale   = $sysLocale
        ui_locale       = $uiLocale
        uptime_hours    = [math]::Round($uptime.TotalHours, 2)
        ac_online       = $acPowerOnline
        gpu_count       = $gpus.Count
    }
    metrics        = [PSCustomObject]@{
        ram_total_gb            = $mem.PhysicalTotalGB
        ram_in_use_gb           = $mem.PhysicalInUseGB
        ram_in_use_pct          = $mem.PhysicalInUsePct
        ram_available_gb        = $mem.PhysicalAvailableGB
        commit_total_gb         = $mem.CommitTotalGB
        commit_limit_gb         = $mem.CommitLimitGB
        commit_peak_gb          = $mem.CommitPeakGB
        kernel_nonpaged_gb      = $mem.KernelNonPagedGB
        kernel_paged_gb         = $mem.KernelPagedGB
        pages_per_sec           = $pagesPerSec
        handle_count            = $mem.HandleCount
        process_count           = $mem.ProcessCount
        ac_overlay_guid         = $acOverlayGuid
        ac_overlay_label        = $acOverlayLabel
        dc_overlay_guid         = $dcOverlayGuid
        ac_sleep_idle_sec       = $standbyIdle.AcSeconds
        ac_video_idle_sec       = $videoIdle.AcSeconds
        wake_armed_count        = $wakeArmed.Count
        wake_armed_devices      = $wakeArmed
        running_services_total  = $svcs.Count
        running_services_3p     = $thirdPartySvcs.Count
        hkcu_startup_enabled    = $enabledStartupNames.Count
        non_ms_tasks_enabled    = $nonMsTasks.Count
        s0ix_exits_7d           = $s0Exits7d
        cpu_throttle_events_7d  = $throttle7d
        battery_health_pct      = $batteryHealthPct
        battery_cycles          = $batteryCycles
    }
    top_pool_tags  = $poolTags
    top_mem_groups = $topMemGroups
    findings       = $findings
}

if ($OutJson) {
    Write-Utf8Bom -Path $OutJson -Text ($snapshot | ConvertTo-Json -Depth 6)
    Write-Output ""
    Write-Output "Snapshot written: $OutJson"
}
