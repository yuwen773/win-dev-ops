#requires -Version 7.0
<#
.SYNOPSIS
    Strictly read-only, zero-admin 5-pillar triage scorecard for the
    win-dev-ops suite (Storage, Network, App Hygiene, Performance/Power, Environment).
    Performs zero mutations, reports per-pillar coverage, and routes issues to the
    matching specialist skill. Default wall-clock budget is 25 seconds.
#>
param(
    [string]$OutJson,
    [switch]$SkipEnvSubAudit,
    [switch]$Quiet,
    [ValidateRange(5, 120)][int]$BudgetSeconds = 25
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$sw = [System.Diagnostics.Stopwatch]::StartNew()
$triageVersion = '1.0.1'

# Native psapi.dll + powrprof.dll probes (zero admin, locale-independent)
if (-not ('WinDevTriageNative' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class WinDevTriageNative {
    [StructLayout(LayoutKind.Sequential)]
    public struct PERFORMANCE_INFORMATION {
        public uint cb;
        public UIntPtr CommitTotal;
        public UIntPtr CommitLimit;
        public UIntPtr CommitPeak;
        public UIntPtr PhysicalTotal;
        public UIntPtr PhysicalAvailable;
        public UIntPtr SystemCache;
        public UIntPtr KernelTotal;
        public UIntPtr KernelPaged;
        public UIntPtr KernelNonpaged;
        public UIntPtr PageSize;
        public uint HandleCount;
        public uint ProcessCount;
        public uint ThreadCount;
    }

    [DllImport("psapi.dll", SetLastError = true)]
    public static extern bool GetPerformanceInfo(out PERFORMANCE_INFORMATION pPerformanceInformation, uint cb);

    [DllImport("powrprof.dll")]
    public static extern uint PowerGetEffectiveOverlayScheme(out Guid EffectiveOverlayGuid);

    [DllImport("powrprof.dll")]
    private static extern uint PowerGetActiveScheme(IntPtr root, out IntPtr scheme);
    [DllImport("powrprof.dll")]
    private static extern uint PowerReadACValueIndex(IntPtr root, IntPtr scheme, ref Guid subgroup, ref Guid setting, out uint value);
    [DllImport("kernel32.dll")]
    private static extern IntPtr LocalFree(IntPtr memory);

    public static uint ReadAcSleep(out uint value) {
        value = 0;
        uint error = PowerGetActiveScheme(IntPtr.Zero, out IntPtr scheme);
        if (error != 0) return error;
        try {
            var sleep = new Guid("238c9fa8-0aad-41ed-83f4-97be242c8f20");
            var standbyIdle = new Guid("29f6c1db-86da-48c5-9fdb-f2b67b1f44da");
            return PowerReadACValueIndex(IntPtr.Zero, scheme, ref sleep, ref standbyIdle, out value);
        } finally {
            LocalFree(scheme);
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ProxyInfo {
        public uint AccessType;
        public IntPtr Proxy;
        public IntPtr ProxyBypass;
    }
    [DllImport("winhttp.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool WinHttpGetDefaultProxyConfiguration(out ProxyInfo config);
    [DllImport("kernel32.dll")]
    private static extern IntPtr GlobalFree(IntPtr memory);

    public static string ReadWinHttpMode() {
        if (!WinHttpGetDefaultProxyConfiguration(out ProxyInfo config)) return "Unknown";
        try {
            switch (config.AccessType) {
                case 1: return "Direct";
                case 3: return "Proxy";
                case 4: return "Automatic";
                default: return "Unknown";
            }
        } finally {
            if (config.Proxy != IntPtr.Zero) GlobalFree(config.Proxy);
            if (config.ProxyBypass != IntPtr.Zero) GlobalFree(config.ProxyBypass);
        }
    }
}
"@ -ErrorAction Stop
}

$overlayMap = @{
    '961cc777-2547-4f9d-8174-7d86181b8a7a' = 'Best Power Efficiency'
    '00000000-0000-0000-0000-000000000000' = 'Balanced'
    'ded574b5-45a0-4f42-8737-46345c09c238' = 'Best Performance'
}

# ==============================================================================
# PILLAR 5 PRE-START: launch the sibling env audit concurrently. On slow or cold
# machines it used to run after the other four pillars and exhaust the budget,
# reporting Environment=UNKNOWN even though the audit itself works. Starting it
# here lets it share the whole BudgetSeconds window.
# ==============================================================================
$siblingEnvAudit = Join-Path (Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent) 'windows-env-ops\scripts\env-audit.ps1'
$envAuditProc = $null
$tmpEnvJson = Join-Path $env:TEMP ("win_dev_triage_env_{0}.json" -f $PID)
$envAuditLaunchError = $null
if (-not $SkipEnvSubAudit -and (Test-Path -LiteralPath $siblingEnvAudit)) {
    try {
        $envStart = [Diagnostics.ProcessStartInfo]::new()
        $envStart.FileName = Join-Path $PSHOME 'pwsh.exe'
        $envStart.UseShellExecute = $false
        $envStart.CreateNoWindow = $true
        foreach ($argument in @('-NoLogo', '-NoProfile', '-NonInteractive', '-File', $siblingEnvAudit,
                '-RefreshProcessEnv', '-OutJson', $tmpEnvJson, '-Quiet')) {
            $envStart.ArgumentList.Add($argument)
        }
        $envAuditProc = [Diagnostics.Process]::Start($envStart)
    } catch {
        $envAuditLaunchError = $_.Exception.Message
    }
}

# ==============================================================================
# PILLAR 1: STORAGE (Fast LogicalDisk free space check, <0.5s)
# ==============================================================================
$disks = @()
try {
    $disks = @(Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction Stop | ForEach-Object {
        $totGb = if ($_.Size -gt 0) { [math]::Round($_.Size / 1GB, 1) } else { 0 }
        $freeGb = [math]::Round($_.FreeSpace / 1GB, 1)
        $freePct = if ($_.Size -gt 0) { [math]::Round(($_.FreeSpace * 100.0) / $_.Size, 1) } else { 0 }
        [ordered]@{ drive = $_.DeviceID; total_gb = $totGb; free_gb = $freeGb; free_pct = $freePct }
    })
} catch {
    # CIM can be denied in a restricted shell even for read-only queries.
}
$sysDrive = $disks | Where-Object { $_.drive -ieq $env:SystemDrive } | Select-Object -First 1
$storageStatus = 'UNKNOWN'
$storageCoverage = 'unavailable'
$storageReason = 'Disk inventory unavailable'
$storageSummary = 'Disk inventory unavailable; free space could not be checked'
$pagefileGb = $null
$pagefileBloated = $false
$measuredDisks = @($disks | Where-Object { $_.total_gb -gt 0 })
if ($measuredDisks.Count -gt 0) {
    $storageCoverage = if ($measuredDisks.Count -eq $disks.Count) { 'measured' } else { 'partial' }
    $storageReason = if ($storageCoverage -eq 'partial') { 'Some fixed drives lack capacity data' } else { $null }
    $storageSeverity = @('GREEN', 'YELLOW', 'RED')
    $highestSeverity = 0
    $driveParts = @(foreach ($disk in $measuredDisks) {
        $severity = if ($disk.free_gb -lt 15 -or $disk.free_pct -lt 10) { 2 }
            elseif ($disk.free_gb -lt 30 -or $disk.free_pct -lt 18) { 1 }
            else { 0 }
        $highestSeverity = [Math]::Max($highestSeverity, $severity)
        "$($disk.drive) $($disk.free_gb)/$($disk.total_gb)GB ($($disk.free_pct)% free, $($storageSeverity[$severity]))"
    })
    $storageStatus = $storageSeverity[$highestSeverity]
    $storageSummary = $driveParts -join ' | '
}
if ($sysDrive -and $sysDrive.total_gb -gt 0) {
    try {
        $pfEntry = Get-ChildItem -LiteralPath "$($sysDrive.drive)\" -Filter 'pagefile.sys' -Force -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($pfEntry -and $pfEntry.Length -gt 0) {
            $pagefileGb = [math]::Round($pfEntry.Length / 1GB, 2)
        }
    } catch {}
}

# ==============================================================================
# PILLAR 2: NETWORK & 4 PROXY PLANES (<1.5s)
# ==============================================================================
$adapters = @()
try { $adapters = @(Get-NetAdapter -ErrorAction Stop) } catch {}
$tunAdapters = @($adapters | Where-Object {
    $_.Status -eq 'Up' -and ($_.Name -match '(?i)wintun|clash|mihomo|sing-box|tailscale|wireguard|tun|utun' -or $_.InterfaceDescription -match '(?i)wintun|wireguard|tailscale|clash|sing-box')
} | ForEach-Object { "$($_.Name) ($($_.InterfaceDescription))" })

$inetReg = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
$winInetEnabled = if ($inetReg -and $inetReg.ProxyEnable -eq 1) { $true } else { $false }

$winHttpMode = try { [WinDevTriageNative]::ReadWinHttpMode() } catch { 'Unknown' }

$envProxies = New-Object System.Collections.Generic.List[string]
foreach ($scope in @('Machine', 'User')) {
    foreach ($pk in @('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'http_proxy', 'https_proxy')) {
        $pv = [Environment]::GetEnvironmentVariable($pk, $scope)
        if ($pv) { $envProxies.Add("${scope}:$pk") }
    }
}
$envProxyUnique = @($envProxies.ToArray() | Select-Object -Unique)

$dnsServers = @()
$dnsAvailable = $false
try {
    $dnsEntries = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction Stop)
    $dnsAvailable = $dnsEntries.Count -gt 0
    $dnsServers = @($dnsEntries | ForEach-Object { $_.ServerAddresses } | Where-Object { $_ } |
        Select-Object -Unique | Select-Object -First 4)
} catch {}

$netStatus = 'GREEN'
$netCoverage = 'measured'
$netReason = $null
$netNotes = New-Object System.Collections.Generic.List[string]
if ($adapters.Count -eq 0) {
    $netStatus = 'UNKNOWN'
    $netCoverage = 'unavailable'
    $netReason = 'Adapter data unavailable'
    $netNotes.Add('TUN=Unavailable (adapter data unavailable)')
} elseif ($tunAdapters.Count -gt 0) {
    $netNotes.Add("TUN=ON ($($tunAdapters.Count))")
} else {
    $netNotes.Add('TUN=OFF')
}
$netNotes.Add($(if ($winInetEnabled) { 'WinINET=ON' } else { 'WinINET=OFF' }))
$netNotes.Add("WinHTTP=$winHttpMode")
if ($winHttpMode -eq 'Unknown' -and $netCoverage -eq 'measured') {
    $netStatus = 'UNKNOWN'
    $netCoverage = 'partial'
    $netReason = 'WinHTTP configuration unavailable'
}
if ($envProxyUnique.Count -gt 0) { $netNotes.Add("EnvProxy=$($envProxyUnique.Count)") }
if (-not $dnsAvailable) {
    $netStatus = 'UNKNOWN'
    if ($netCoverage -eq 'measured') { $netCoverage = 'partial' }
    if (-not $netReason) { $netReason = 'IPv4 DNS data unavailable' }
    $netNotes.Add('DNS=Unavailable (IPv4 DNS data unavailable)')
} elseif ($dnsServers.Count -gt 0) {
    $netNotes.Add("DNS=$($dnsServers -join ',')")
}

if ($tunAdapters.Count -gt 0 -and $winInetEnabled) {
    $netStatus = 'YELLOW'
    $netNotes.Add('Dual proxy plane active (TUN + WinINET)')
} elseif ($adapters.Count -gt 0 -and $envProxyUnique.Count -gt 0 -and -not $winInetEnabled -and $tunAdapters.Count -eq 0) {
    $netStatus = 'YELLOW'
    $netNotes.Add('Orphaned *_proxy env var without active proxy')
}
$networkSummary = $netNotes.ToArray() -join ' | '

# ==============================================================================
# PILLAR 3: APP HYGIENE (Check non-system drive roots and immediate subfolders)
# ==============================================================================
$scatteredRoots = New-Object System.Collections.Generic.List[object]
$appNotes = [System.Collections.Generic.List[string]]::new()
$appScanFailures = 0
$appScanBudgetExpired = $false
$appScanDeadline = [Math]::Min($sw.ElapsedMilliseconds + 1500, $BudgetSeconds * 1000)
if ($disks.Count -eq 0) { $appNotes.Add('Disk inventory unavailable; data drives could not be checked') }
$dataDrives = @($disks | Where-Object { $_.drive -ine $env:SystemDrive })
:driveScan foreach ($dd in $dataDrives) {
    $rootPath = "$($dd.drive)\"
    $pending = [Collections.Generic.Queue[string]]::new()
    $pending.Enqueue($rootPath)
    while ($pending.Count -gt 0) {
        $path = $pending.Dequeue()
        $count = 0
        try {
            foreach ($entry in [IO.Directory]::EnumerateFileSystemEntries($path)) {
                if ($sw.ElapsedMilliseconds -ge $appScanDeadline) {
                    $appScanBudgetExpired = $true
                    break driveScan
                }
                $attributes = [IO.File]::GetAttributes($entry)
                if ($attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System)) { continue }
                if ($attributes -band [IO.FileAttributes]::Directory) {
                    if ($path -eq $rootPath) { $pending.Enqueue($entry) }
                } elseif ([IO.Path]::GetExtension($entry) -in @('.exe', '.dll')) {
                    $count++
                }
            }
            if ($count -ge 3) {
                $scatteredRoots.Add([ordered]@{ path = $path; loose_exe_dll_count = $count })
                $appNotes.Add("$path has $count loose .exe/.dll files")
            }
        } catch {
            $appScanFailures++
            $appNotes.Add("Directory scan unavailable for $path")
        }
    }
}
if ($disks.Count -eq 0) {
    $appStatus = 'UNKNOWN'; $appCoverage = 'unavailable'; $appReason = 'Disk inventory unavailable'
} elseif ($scatteredRoots.Count -gt 0) {
    $appStatus = 'YELLOW';  $appCoverage = 'measured';    $appReason = $null
} elseif ($appScanFailures -gt 0 -or $appScanBudgetExpired) {
    $appStatus = 'UNKNOWN'; $appCoverage = 'partial'; $appReason = $null
} else {
    $appStatus = 'GREEN';   $appCoverage = 'measured';    $appReason = $null
}
if ($appScanFailures -gt 0 -or $appScanBudgetExpired) {
    $appCoverage = 'partial'
    $appReason = if ($appScanBudgetExpired) { 'Directory scan reached its time budget' } else { "$appScanFailures directories could not be scanned" }
    $appNotes.Add($appReason)
}
$appSummary = if ($appNotes.Count -gt 0) {
    $appNotes -join ' | '
} else {
    'No loose .exe/.dll scatter on data drive roots or their first-level directories'
}

# ==============================================================================
# PILLAR 4: PERFORMANCE & POWER (<1.5s, locale-independent)
# ==============================================================================
$pi = New-Object WinDevTriageNative+PERFORMANCE_INFORMATION
$pi.cb = [uint32][System.Runtime.InteropServices.Marshal]::SizeOf($pi)
$okPi = $false
try { $okPi = [WinDevTriageNative]::GetPerformanceInfo([ref]$pi, $pi.cb) } catch {}
$ramTotalGb = $null; $ramAvailGb = $null; $ramUsedPct = $null; $commitGb = $null; $nonPagedGb = $null
if ($okPi -and $pi.PhysicalTotal.ToUInt64() -gt 0 -and $pi.PageSize.ToUInt64() -gt 0) {
    $psize = [double]$pi.PageSize.ToUInt64()
    $ramTotalGb = [math]::Round(($pi.PhysicalTotal.ToUInt64() * $psize) / 1GB, 2)
    $ramAvailGb = [math]::Round(($pi.PhysicalAvailable.ToUInt64() * $psize) / 1GB, 2)
    $ramUsedPct = if ($ramTotalGb -gt 0) { [math]::Round((($ramTotalGb - $ramAvailGb) * 100.0) / $ramTotalGb, 1) } else { 0 }
    $commitGb   = [math]::Round(($pi.CommitTotal.ToUInt64() * $psize) / 1GB, 2)
    $nonPagedGb = [math]::Round(($pi.KernelNonpaged.ToUInt64() * $psize) / 1GB, 2)
}

$ovGuid = [Guid]::Empty
$ovLabel = 'Unknown'
try {
    $rcOv = [WinDevTriageNative]::PowerGetEffectiveOverlayScheme([ref]$ovGuid)
    if ($rcOv -eq 0) {
        $gk = $ovGuid.ToString().ToLowerInvariant()
        $ovLabel = if ($overlayMap.ContainsKey($gk)) { $overlayMap[$gk] } else { "Custom($gk)" }
    }
} catch {}

# Read the AC value by power setting GUID, independently of display language.
$acSleepSec = $null
try {
    $seconds = [uint32]0
    if ([WinDevTriageNative]::ReadAcSleep([ref]$seconds) -eq 0) { $acSleepSec = $seconds }
} catch {}

$perfStatus = if ($null -eq $ramUsedPct) { 'UNKNOWN' } else { 'GREEN' }
$perfCoverage = if ($null -eq $ramUsedPct) { 'unavailable' } elseif ($null -eq $commitGb -or $null -eq $nonPagedGb) { 'partial' } else { 'measured' }
$perfReason = if ($null -eq $ramUsedPct) { 'Native memory readings unavailable' } elseif ($perfCoverage -eq 'partial') { 'Commit/non-paged pool readings unavailable' } else { $null }
$perfFlags = New-Object System.Collections.Generic.List[string]
if ($ramUsedPct -ge 90 -or $nonPagedGb -ge 2.0) { $perfStatus = 'RED' }
elseif ($ramUsedPct -ge 80 -or $nonPagedGb -ge 1.2) { $perfStatus = 'YELLOW' }
if ($ramUsedPct -ge 80) { $perfFlags.Add("High RAM ($ramUsedPct%)") }
if ($nonPagedGb -ge 1.2) { $perfFlags.Add("High Non-Paged Pool (${nonPagedGb}GB)") }

$sleepStr = if ($null -eq $acSleepSec) { 'unknown' } elseif ($acSleepSec -eq 0) { 'Never(0s)' } else { "${acSleepSec}s" }
$memorySummary = if ($null -eq $ramUsedPct) { 'Native memory readings unavailable' } else {
    "RAM ${ramUsedPct}% (Avail ${ramAvailGb}/${ramTotalGb}GB) | Commit ${commitGb}GB | NonPaged ${nonPagedGb}GB"
}
$perfSummary = "$memorySummary | Overlay=$ovLabel | ACSleep=$sleepStr"

# Cross-pillar check: silent pagefile.sys bloat (>16 GB and >1x physical RAM)
if ($storageCoverage -eq 'measured' -and $null -ne $pagefileGb -and $null -ne $ramTotalGb -and $ramTotalGb -gt 0) {
    if ($pagefileGb -ge 16 -and $pagefileGb -gt $ramTotalGb) {
        $pagefileBloated = $true
        $storageSummary = "$storageSummary | pagefile.sys=${pagefileGb}GB (>${ramTotalGb}GB RAM; check RAM pressure via windows-perf-ops)"
        if ($storageStatus -eq 'GREEN') {
            $storageStatus = 'YELLOW'
            $storageReason = "System pagefile.sys bloated to ${pagefileGb}GB (> ${ramTotalGb}GB physical RAM)"
        }
    }
}

# ==============================================================================
# PILLAR 5: ENVIRONMENT & TOOLCHAINS (sibling env-audit started above)
# ==============================================================================
$envStatus = 'SKIPPED'
$envCoverage = 'skipped'
$envReason = 'Skipped (-SkipEnvSubAudit)'
$envSummary = 'Skipped (-SkipEnvSubAudit)'
$envMetrics = $null

if (-not $SkipEnvSubAudit) {
    if ($envAuditProc) {
        try {
            $remainingMs = [int][math]::Max(0, ($BudgetSeconds * 1000) - $sw.ElapsedMilliseconds)
            if (-not $envAuditProc.WaitForExit($remainingMs)) {
                $envAuditProc.Kill($true)
                $null = $envAuditProc.WaitForExit(500)
                throw [TimeoutException]::new()
            }
            if ($envAuditProc.ExitCode -eq 0 -and (Test-Path -LiteralPath $tmpEnvJson)) {
                $ej = ([System.IO.File]::ReadAllText($tmpEnvJson, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
                $envMetrics = $ej.metrics
                $p0 = [int]$envMetrics.findings_p0
                $p1 = [int]$envMetrics.findings_p1
                $p2 = [int]$envMetrics.findings_p2
                if ($p0 -gt 0) { $envStatus = 'RED' }
                elseif ($p1 -gt 0) { $envStatus = 'YELLOW' }
                else { $envStatus = 'GREEN' }
                $envCoverage = 'measured'
                $envReason = $null
                $envSummary = "Findings P0=$p0/P1=$p1/P2=$p2 | Broken=$($envMetrics.broken_toolchains_count) | StoreStubs=$($envMetrics.store_stub_total_count) | LongPaths=$($envMetrics.long_paths_enabled) | DevMode=$($envMetrics.dev_mode_enabled) | PYUTF8=$($envMetrics.pythonutf8_effective)"
                if (($envMetrics.PSObject.Properties.Name -contains 'coverage') -and $envMetrics.coverage -ne 'measured') {
                    $envCoverage = 'partial'
                    $envReason = "Sibling env audit coverage=$($envMetrics.coverage)"
                }
            } else {
                $envStatus = 'UNKNOWN'
                $envCoverage = 'unavailable'
                $envReason = "Environment audit exited with code $($envAuditProc.ExitCode)"
                $envSummary = "Environment audit report unavailable (exit $($envAuditProc.ExitCode))"
            }
        } catch [TimeoutException] {
            $envStatus = 'UNKNOWN'
            $envCoverage = 'unavailable'
            $envReason = "Environment audit exceeded the ${BudgetSeconds}s triage budget"
            $envSummary = 'Environment audit timed out within the triage budget'
        } catch {
            $envStatus = 'UNKNOWN'
            $envCoverage = 'unavailable'
            $envReason = "Environment audit failed: $($_.Exception.Message)"
            $envSummary = 'Environment audit unavailable'
        } finally {
            if ($envAuditProc) { $envAuditProc.Dispose() }
            if (Test-Path -LiteralPath $tmpEnvJson) { Remove-Item -LiteralPath $tmpEnvJson -Force -ErrorAction SilentlyContinue }
        }
    } elseif ($envAuditLaunchError) {
        $envStatus = 'UNKNOWN'
        $envCoverage = 'unavailable'
        $envReason = "Could not start env audit: $envAuditLaunchError"
        $envSummary = 'Environment audit could not be started'
    } else {
        # Fallback lightweight check if standalone without sibling windows-env-ops
        $lp = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name LongPathsEnabled -ErrorAction SilentlyContinue).LongPathsEnabled
        $pyu = [Environment]::GetEnvironmentVariable('PYTHONUTF8', 'User')
        $envStatus = if ($lp -ne 1 -or $pyu -ne '1') { 'YELLOW' } else { 'GREEN' }
        $envCoverage = 'partial'
        $envReason = 'Sibling windows-env-ops not installed; only LongPaths/PYTHONUTF8 checked'
        $envSummary = "Lightweight fallback: LongPathsEnabled=$lp | PYTHONUTF8=$pyu"
    }
}

$sw.Stop()
$elapsedSec = [math]::Round($sw.Elapsed.TotalSeconds, 1)

$pillars = @(
    [ordered]@{ pillar = 'Storage';     specialist = 'windows-storage-ops'; status = $storageStatus; coverage = $storageCoverage; reason = $storageReason; summary = $storageSummary },
    [ordered]@{ pillar = 'Network';     specialist = 'windows-network-ops'; status = $netStatus;     coverage = $netCoverage;     reason = $netReason;     summary = $networkSummary },
    [ordered]@{ pillar = 'Apps';        specialist = 'windows-app-migrate'; status = $appStatus;     coverage = $appCoverage;     reason = $appReason;     summary = $appSummary },
    [ordered]@{ pillar = 'Performance'; specialist = 'windows-perf-ops';    status = $perfStatus;    coverage = $perfCoverage;    reason = $perfReason;    summary = $perfSummary },
    [ordered]@{ pillar = 'Environment'; specialist = 'windows-env-ops';     status = $envStatus;     coverage = $envCoverage;     reason = $envReason;     summary = $envSummary }
)

$coverageSummary = [ordered]@{
    measured    = @($pillars | Where-Object { $_.coverage -eq 'measured' }).Count
    partial     = @($pillars | Where-Object { $_.coverage -eq 'partial' }).Count
    unavailable = @($pillars | Where-Object { $_.coverage -eq 'unavailable' }).Count
    skipped     = @($pillars | Where-Object { $_.coverage -eq 'skipped' }).Count
    total       = $pillars.Count
}

$priorityOrder = @{ 'RED' = 0; 'YELLOW' = 1; 'UNKNOWN' = 2 }
$recommended = @($pillars | Where-Object { $priorityOrder.ContainsKey($_.status) } | Sort-Object { $priorityOrder[$_.status] } | ForEach-Object { $_.specialist })

$result = [ordered]@{
    schema_version          = 2
    tool                    = 'win-dev-triage'
    version                 = $triageVersion
    timestamp               = (Get-Date).ToString('o')
    elapsed_seconds         = $elapsedSec
    budget_seconds          = $BudgetSeconds
    read_only               = $true
    coverage_summary        = $coverageSummary
    pillars                 = $pillars
    recommended_specialists = $recommended
    details                 = [ordered]@{
        disks          = $disks
        storage        = [ordered]@{ pagefile_gb = $pagefileGb; pagefile_bloated = $pagefileBloated }
        tun_adapters   = $tunAdapters
        scattered_roots = $scatteredRoots.ToArray()
        memory         = [ordered]@{ total_gb = $ramTotalGb; avail_gb = $ramAvailGb; used_pct = $ramUsedPct; commit_gb = $commitGb; nonpaged_gb = $nonPagedGb }
        power          = [ordered]@{ overlay = $ovLabel; ac_sleep_sec = $acSleepSec }
        env_metrics    = $envMetrics
    }
}

if ($OutJson) {
    $parent = Split-Path -Path $OutJson -Parent
    if ($parent -and -not (Test-Path -LiteralPath $parent)) { $null = New-Item -ItemType Directory -Path $parent -Force }
    [System.IO.File]::WriteAllText($OutJson, ($result | ConvertTo-Json -Depth 7), (New-Object System.Text.UTF8Encoding($false)))
}

if (-not $Quiet) {
    Write-Output "=================================================================="
    Write-Output (" Win Dev Ops Suite - 5-Pillar Read-Only Triage (v{0} | {1}s)" -f $triageVersion, $elapsedSec)
    Write-Output "=================================================================="
    foreach ($p in $pillars) {
        $tag = ("[{0,-7}]" -f $p.status)
        Write-Output (" {0} {1,-11} -> {2}  [{3}]" -f $tag, $p.pillar, $p.specialist, $p.coverage)
        Write-Output ("          {0}" -f $p.summary)
        if ($p.reason) { Write-Output ("          reason: {0}" -f $p.reason) }
    }
    Write-Output "------------------------------------------------------------------"
    Write-Output (" Coverage: {0}/{1} measured, {2} partial, {3} unavailable, {4} skipped (budget {5}s)" -f `
        $coverageSummary.measured, $coverageSummary.total, $coverageSummary.partial, $coverageSummary.unavailable, $coverageSummary.skipped, $BudgetSeconds)
    if ($recommended.Count -gt 0) {
        Write-Output (" Recommended Handoff Order : {0}" -f ($recommended -join ' -> '))
    } elseif (@($pillars | Where-Object { $_.status -eq 'SKIPPED' }).Count -eq 0) {
        Write-Output " All 5 Pillars GREEN! No urgent remediation required."
    } else {
        Write-Output " No alerts in available checks. Some checks were skipped."
    }
    Write-Output " Mode: 100% Read-Only (0 mutations, 0 UAC). Hand off edits to specialists."
}
