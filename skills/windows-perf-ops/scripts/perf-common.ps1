#requires -Version 5.1
<#
.SYNOPSIS
    Shared primitives for windows-perf-ops: UTF-8 BOM I/O, Console QuickEdit disabler,
    locale-independent Win32 memory & kernel pool tag probes (zero admin / zero WDK),
    Power Overlay GUID resolver, SecurityCenter2 AV detection, and anti-snake-oil guards.
#>

$script:PerfOpsVersion = '1.0.0'

$script:PowerOverlayMap = @{
    '961cc777-2547-4f9d-8174-7d86181b8a7a' = 'Best Power Efficiency'
    '00000000-0000-0000-0000-000000000000' = 'Balanced'
    'ded574b5-45a0-4f42-8737-46345c09c238' = 'Best Performance'
}

$script:PowerOverlayByAlias = @{
    'best_power_efficiency' = '961cc777-2547-4f9d-8174-7d86181b8a7a'
    'efficiency'            = '961cc777-2547-4f9d-8174-7d86181b8a7a'
    'balanced'              = '00000000-0000-0000-0000-000000000000'
    'best_performance'      = 'ded574b5-45a0-4f42-8737-46345c09c238'
    'performance'           = 'ded574b5-45a0-4f42-8737-46345c09c238'
}

# Hard-refused cargo-cult / snake-oil tweaks and critical OS/security services
$script:BlockedSnakeOilTypes = @(
    'disable_paging_executive',
    'clear_pagefile_shutdown',
    'empty_working_set',
    'ram_cleaner',
    'disable_defender',
    'disable_pagefile',
    'registry_booster'
)

$script:ProtectedServices = @(
    'EventLog', 'RpcSs', 'RpcEptMapper', 'DcomLaunch', 'LSM', 'SamSs',
    'Dhcp', 'Dnscache', 'NlaSvc', 'Netman', 'nsi', 'BFE', 'MpsSvc',
    'WinDefend', 'SecurityHealthService', 'WdNisSvc', 'Sense',
    'HipsDaemon', 'HRWSCCtrl', 'CryptSvc', 'PlugPlay', 'Power',
    'ProfSvc', 'Schedule', 'UserManager', 'Winmgmt', 'AudioSrv', 'Audiosrv'
)

function Test-IsAdministrator {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Write-Utf8Bom {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Text
    )
    $parent = Split-Path -Path $Path -Parent
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $enc = New-Object System.Text.UTF8Encoding($true)
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

function Write-Utf8NoBom {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Text
    )
    $parent = Split-Path -Path $Path -Parent
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $enc)
}

function Read-JsonFile {
    param([Parameter(Mandatory = $true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "JSON file not found: $Path"
    }
    $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    return ($raw | ConvertFrom-Json)
}

function Get-PerfRunsRoot {
    param([string]$OverrideRoot)
    if ($OverrideRoot) {
        if (-not (Test-Path -LiteralPath $OverrideRoot)) {
            New-Item -ItemType Directory -Path $OverrideRoot -Force | Out-Null
        }
        return $OverrideRoot
    }
    $root = Join-Path $env:LOCALAPPDATA 'windows-perf-ops\runs'
    if (-not (Test-Path -LiteralPath $root)) {
        New-Item -ItemType Directory -Path $root -Force | Out-Null
    }
    return $root
}

function Resolve-OverlayLabel {
    param([string]$Guid)
    if (-not $Guid) { return 'Default/Unset (Balanced)' }
    $k = $Guid.ToLowerInvariant().Trim('{}')
    if ($script:PowerOverlayMap.ContainsKey($k)) {
        return $script:PowerOverlayMap[$k]
    }
    return "Custom ($k)"
}

function Resolve-OverlayGuid {
    param([string]$InputValue)
    if (-not $InputValue) { throw "Overlay value cannot be empty." }
    $norm = $InputValue.ToLowerInvariant().Trim('{}').Trim()
    if ($script:PowerOverlayByAlias.ContainsKey($norm)) {
        return $script:PowerOverlayByAlias[$norm]
    }
    if ($script:PowerOverlayMap.ContainsKey($norm)) {
        return $norm
    }
    throw "Unsupported Power Overlay target '$InputValue'. Allowed: balanced, best_power_efficiency, best_performance, or their exact GUIDs."
}

function Initialize-WinPerfNativeTypes {
    if (-not ('WinPerfOpsNative' -as [type])) {
        $code = @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

public static class WinPerfOpsNative {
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

    [DllImport("ntdll.dll")]
    private static extern int NtQuerySystemInformation(int SystemInformationClass, IntPtr SystemInformation, int SystemInformationLength, out int ReturnLength);

    [DllImport("powrprof.dll")]
    public static extern uint PowerSetActiveOverlayScheme(ref Guid OverlaySchemeGuid);

    [DllImport("powrprof.dll")]
    public static extern uint PowerGetEffectiveOverlayScheme(out Guid EffectiveOverlayGuid);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr GetStdHandle(int nStdHandle);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);

    public static bool DisableQuickEdit() {
        IntPtr hIn = GetStdHandle(-10);
        if (hIn == IntPtr.Zero || hIn == new IntPtr(-1)) return false;
        uint mode;
        if (!GetConsoleMode(hIn, out mode)) return false;
        mode &= ~0x0040u; // ENABLE_QUICK_EDIT_MODE
        mode |= 0x0080u;  // ENABLE_EXTENDED_FLAGS
        return SetConsoleMode(hIn, mode);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct SYSTEM_POOLTAG {
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 4)]
        public byte[] Tag;
        public uint PagedAllocs;
        public uint PagedFrees;
        public UIntPtr PagedUsed;
        public uint NonPagedAllocs;
        public uint NonPagedFrees;
        public UIntPtr NonPagedUsed;
    }

    public class PoolTagRow {
        public string Tag;
        public double NonPagedMB;
        public double PagedMB;
        public uint NonPagedAllocs;
        public uint NonPagedFrees;
        public long NonPagedNetAllocs;
    }

    public static List<PoolTagRow> GetTopNonPagedPoolTags(int topN) {
        int size = 1024 * 1024;
        IntPtr buf = IntPtr.Zero;
        try {
            int retLen = 0;
            int status = 0;
            for (int attempt = 0; attempt < 6; attempt++) {
                buf = Marshal.AllocHGlobal(size);
                status = NtQuerySystemInformation(22, buf, size, out retLen);
                if (status == 0) break;
                Marshal.FreeHGlobal(buf);
                buf = IntPtr.Zero;
                if ((uint)status == 0xC0000004u) {
                    size = Math.Max(size * 2, retLen + 65536);
                } else {
                    throw new Exception(string.Format("NtQuerySystemInformation(22) failed: NTSTATUS=0x{0:X8}", (uint)status));
                }
            }
            if (status != 0) {
                throw new Exception(string.Format("NtQuerySystemInformation(22) failed: NTSTATUS=0x{0:X8}", (uint)status));
            }
            int count = Marshal.ReadInt32(buf);
            int offset = IntPtr.Size;
            int structSize = Marshal.SizeOf(typeof(SYSTEM_POOLTAG));
            var rows = new List<PoolTagRow>(count);
            for (int i = 0; i < count; i++) {
                IntPtr ptr = new IntPtr(buf.ToInt64() + offset + i * structSize);
                var item = (SYSTEM_POOLTAG)Marshal.PtrToStructure(ptr, typeof(SYSTEM_POOLTAG));
                string tag = Encoding.ASCII.GetString(item.Tag);
                rows.Add(new PoolTagRow {
                    Tag = tag,
                    NonPagedMB = Math.Round(item.NonPagedUsed.ToUInt64() / (1024.0 * 1024.0), 2),
                    PagedMB = Math.Round(item.PagedUsed.ToUInt64() / (1024.0 * 1024.0), 2),
                    NonPagedAllocs = item.NonPagedAllocs,
                    NonPagedFrees = item.NonPagedFrees,
                    NonPagedNetAllocs = (long)item.NonPagedAllocs - (long)item.NonPagedFrees
                });
            }
            rows.Sort((a, b) => b.NonPagedMB.CompareTo(a.NonPagedMB));
            return rows.GetRange(0, Math.Min(topN, rows.Count));
        } finally {
            if (buf != IntPtr.Zero) Marshal.FreeHGlobal(buf);
        }
    }
}
"@
        Add-Type -TypeDefinition $code -ErrorAction Stop
    }
}

function Disable-ConsoleQuickEdit {
    try {
        Initialize-WinPerfNativeTypes
        $null = [WinPerfOpsNative]::DisableQuickEdit()
    } catch {
        # Safe to ignore in redirected / non-interactive hosts
    }
}

function Get-LocaleIndependentMemorySnapshot {
    Initialize-WinPerfNativeTypes
    $pi = New-Object WinPerfOpsNative+PERFORMANCE_INFORMATION
    $pi.cb = [uint32][System.Runtime.InteropServices.Marshal]::SizeOf($pi)
    if (-not [WinPerfOpsNative]::GetPerformanceInfo([ref]$pi, $pi.cb)) {
        throw "GetPerformanceInfo failed."
    }
    $ps = [double]$pi.PageSize.ToUInt64()
    $toGB = { param($pages) [math]::Round(($pages.ToUInt64() * $ps) / 1GB, 2) }
    $physTotal = & $toGB $pi.PhysicalTotal
    $physAvail = & $toGB $pi.PhysicalAvailable
    $physInUse = [math]::Round($physTotal - $physAvail, 2)
    $commitTot = & $toGB $pi.CommitTotal
    $commitLim = & $toGB $pi.CommitLimit
    $commitPk  = & $toGB $pi.CommitPeak

    return [PSCustomObject]@{
        PhysicalTotalGB     = $physTotal
        PhysicalInUseGB     = $physInUse
        PhysicalInUsePct    = if ($physTotal -gt 0) { [math]::Round(($physInUse / $physTotal) * 100, 1) } else { 0 }
        PhysicalAvailableGB = $physAvail
        CommitTotalGB       = $commitTot
        CommitLimitGB       = $commitLim
        CommitPct           = if ($commitLim -gt 0) { [math]::Round(($commitTot / $commitLim) * 100, 1) } else { 0 }
        CommitPeakGB        = $commitPk
        KernelTotalGB       = & $toGB $pi.KernelTotal
        KernelPagedGB       = & $toGB $pi.KernelPaged
        KernelNonPagedGB    = & $toGB $pi.KernelNonpaged
        SystemCacheGB       = & $toGB $pi.SystemCache
        ProcessCount        = [int]$pi.ProcessCount
        ThreadCount         = [int]$pi.ThreadCount
        HandleCount         = [int]$pi.HandleCount
    }
}

function Get-TopKernelPoolTags {
    param([int]$Top = 12)
    try {
        Initialize-WinPerfNativeTypes
        return @([WinPerfOpsNative]::GetTopNonPagedPoolTags($Top))
    } catch {
        return @()
    }
}

function Get-PowerIdleSeconds {
    param(
        [Parameter(Mandatory = $true)][string]$SubgroupAlias,
        [Parameter(Mandatory = $true)][string]$SettingAlias
    )
    $lines = @(powercfg /q SCHEME_CURRENT $SubgroupAlias $SettingAlias 2>$null)
    $hexMatches = @()
    foreach ($l in $lines) {
        if ($l -match '0x([0-9a-fA-F]{8})') {
            $hexMatches += [Convert]::ToInt64($Matches[1], 16)
        }
    }
    # Last two 32-bit hex indices in powercfg /q output are AC then DC (locale-independent!)
    if ($hexMatches.Count -ge 2) {
        return [PSCustomObject]@{
            AcSeconds = $hexMatches[$hexMatches.Count - 2]
            DcSeconds = $hexMatches[$hexMatches.Count - 1]
        }
    }
    return [PSCustomObject]@{ AcSeconds = $null; DcSeconds = $null }
}

function Test-ActionIsSafe {
    param([Parameter(Mandatory = $true)]$Action)
    $t = [string]$Action.type
    if ($script:BlockedSnakeOilTypes -contains $t.ToLowerInvariant()) {
        throw "SAFETY GUARD: Refused snake-oil / high-risk action type '$t'. windows-perf-ops never applies cargo-cult registry boosters or working-set cleaners."
    }
    switch ($t.ToLowerInvariant()) {
        'set_service_manual' {
            $svcName = [string]$Action.service_name
            foreach ($prot in $script:ProtectedServices) {
                if ($svcName -ieq $prot) {
                    throw "SAFETY GUARD: Refused to alter protected OS/security service '$svcName'."
                }
            }
            if ($svcName -notmatch '^[A-Za-z0-9_.\- ]{1,256}$') {
                throw "SAFETY GUARD: Invalid service_name '$svcName'."
            }
        }
        'disable_scheduled_task' {
            if ([string]$Action.task_path -notmatch '^\\[^"]*$' -or [string]$Action.task_name -notmatch '^[^\\/:*?"<>|\r\n]{1,256}$') {
                throw "SAFETY GUARD: Invalid scheduled task path/name."
            }
        }
        'set_power_idle_timeout' {
            $seconds = $Action.seconds
            if ($null -eq $seconds -or [int]$seconds -lt 0 -or [int]$seconds -gt 86400) {
                throw "SAFETY GUARD: Power idle timeout seconds must be between 0 and 86400."
            }
            if ([string]$Action.subgroup -notmatch '^SUB_[A-Z0-9_]+$' -or [string]$Action.setting -notmatch '^[A-Z0-9_]+$') {
                throw "SAFETY GUARD: Invalid power subgroup/setting alias."
            }
        }
        'disable_wake_device' {
            $device = [string]$Action.device_name
            if ([string]::IsNullOrWhiteSpace($device) -or $device.Length -gt 512 -or $device -match '[\r\n]') {
                throw "SAFETY GUARD: Invalid wake device name."
            }
        }
        'set_wslconfig' {
            $content = [string]$Action.content
            if ($content.Length -gt 65536 -or $content -match "`0") {
                throw "SAFETY GUARD: .wslconfig content is too large or contains NUL bytes."
            }
        }
    }
}
