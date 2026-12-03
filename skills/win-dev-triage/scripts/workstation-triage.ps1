#requires -Version 5.1
<#
.SYNOPSIS
    Strictly read-only, zero-admin, ~15-second 5-pillar triage scorecard for the
    win-dev-ops suite (Storage, Network, App Hygiene, Performance/Power, Environment).
    Performs zero mutations and routes issues to the matching specialist skill.
#>
param(
    [string]$OutJson,
    [switch]$SkipEnvSubAudit,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$sw = [System.Diagnostics.Stopwatch]::StartNew()
$triageVersion = '1.0.0'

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
}
"@ -ErrorAction Stop
}

$overlayMap = @{
    '961cc777-2547-4f9d-8174-7d86181b8a7a' = 'Best Power Efficiency'
    '00000000-0000-0000-0000-000000000000' = 'Balanced'
    'ded574b5-45a0-4f42-8737-46345c09c238' = 'Best Performance'
}

# ==============================================================================
# PILLAR 1: STORAGE (Fast LogicalDisk free space check, <0.5s)
# ==============================================================================
$disks = @(Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" -ErrorAction SilentlyContinue | ForEach-Object {
    $totGb = if ($_.Size -gt 0) { [math]::Round($_.Size / 1GB, 1) } else { 0 }
    $freeGb = [math]::Round($_.FreeSpace / 1GB, 1)
    $freePct = if ($_.Size -gt 0) { [math]::Round(($_.FreeSpace * 100.0) / $_.Size, 1) } else { 0 }
    [ordered]@{ drive = $_.DeviceID; total_gb = $totGb; free_gb = $freeGb; free_pct = $freePct }
})
$sysDrive = $disks | Where-Object { $_.drive -ieq $env:SystemDrive } | Select-Object -First 1
$storageStatus = 'GREEN'
$storageSummary = 'All fixed drives have healthy free space'
if ($sysDrive) {
    $driveParts = @($disks | ForEach-Object { "$($_.drive) $($_.free_gb)/$($_.total_gb)GB ($($_.free_pct)% free)" })
    $storageSummary = $driveParts -join ' | '
    if ($sysDrive.free_gb -lt 15 -or $sysDrive.free_pct -lt 10) {
        $storageStatus = 'RED'
    } elseif ($sysDrive.free_gb -lt 30 -or $sysDrive.free_pct -lt 18) {
        $storageStatus = 'YELLOW'
    }
}

# ==============================================================================
# PILLAR 2: NETWORK & 4 PROXY PLANES (<1.5s)
# ==============================================================================
$tunAdapters = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
    $_.Status -eq 'Up' -and ($_.Name -match '(?i)wintun|clash|mihomo|sing-box|tailscale|wireguard|tun|utun' -or $_.InterfaceDescription -match '(?i)wintun|wireguard|tailscale|clash|sing-box')
} | ForEach-Object { "$($_.Name) ($($_.InterfaceDescription))" })

$inetReg = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
$winInetEnabled = if ($inetReg -and $inetReg.ProxyEnable -eq 1) { $true } else { $false }
$winInetServer = if ($winInetEnabled -and $inetReg.ProxyServer) { [string]$inetReg.ProxyServer } else { $null }

$winHttpRaw = try { (& netsh winhttp show proxy 2>$null) -join ' ' } catch { '' }
$winHttpDirect = ($winHttpRaw -match '(?i)Direct access|直接访问')

$envProxies = New-Object System.Collections.Generic.List[string]
foreach ($scope in @('Machine', 'User')) {
    foreach ($pk in @('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY', 'http_proxy', 'https_proxy')) {
        $pv = [Environment]::GetEnvironmentVariable($pk, $scope)
        if ($pv) { $envProxies.Add("${scope}:$pk") }
    }
}
$envProxyUnique = @($envProxies.ToArray() | Select-Object -Unique)

$dnsServers = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Where-Object { $_.ServerAddresses.Count -gt 0 } |
    ForEach-Object { $_.ServerAddresses } |
    Select-Object -Unique | Select-Object -First 4)

$netStatus = 'GREEN'
$netNotes = New-Object System.Collections.Generic.List[string]
if ($tunAdapters.Count -gt 0) { $netNotes.Add("TUN=ON ($($tunAdapters.Count))") } else { $netNotes.Add('TUN=OFF') }
if ($winInetEnabled) { $netNotes.Add("WinINET=$winInetServer") } else { $netNotes.Add('WinINET=OFF') }
$netNotes.Add($(if ($winHttpDirect) { 'WinHTTP=Direct' } else { 'WinHTTP=Proxy' }))
if ($envProxyUnique.Count -gt 0) { $netNotes.Add("EnvProxy=$($envProxyUnique.Count)") }
if ($dnsServers.Count -gt 0) { $netNotes.Add("DNS=$($dnsServers -join ',')") }

if ($tunAdapters.Count -gt 0 -and $winInetEnabled) {
    $netStatus = 'YELLOW'
    $netNotes.Add('Dual proxy plane active (TUN + WinINET)')
} elseif ($envProxyUnique.Count -gt 0 -and -not $winInetEnabled -and $tunAdapters.Count -eq 0) {
    $netStatus = 'YELLOW'
    $netNotes.Add('Orphaned *_proxy env var without active proxy')
}
$networkSummary = $netNotes.ToArray() -join ' | '

# ==============================================================================
# PILLAR 3: APP HYGIENE (Check non-system drive roots for flat-installed scatter, <0.5s)
# ==============================================================================
$scatteredRoots = New-Object System.Collections.Generic.List[object]
$dataDrives = @($disks | Where-Object { $_.drive -ine $env:SystemDrive })
foreach ($dd in $dataDrives) {
    $rootPath = "$($dd.drive)\"
    $looseBins = @(Get-ChildItem -LiteralPath $rootPath -File -ErrorAction SilentlyContinue | Where-Object {
        $_.Extension -in @('.exe', '.dll') -and $_.Name -notmatch '^(?i)(pagefile|hiberfil|swapfile)'
    })
    if ($looseBins.Count -ge 3) {
        $scatteredRoots.Add([ordered]@{ path = $rootPath; loose_exe_dll_count = $looseBins.Count })
    }
}
$appStatus = if ($scatteredRoots.Count -gt 0) { 'YELLOW' } else { 'GREEN' }
$appSummary = if ($scatteredRoots.Count -gt 0) {
    ($scatteredRoots.ToArray() | ForEach-Object { "$($_.path) has $($_.loose_exe_dll_count) loose .exe/.dll files" }) -join '; '
} else {
    'No loose .exe/.dll scatter on data drive roots (on-demand boxing ready)'
}

# ==============================================================================
# PILLAR 4: PERFORMANCE & POWER (<1.5s, locale-independent)
# ==============================================================================
$pi = New-Object WinDevTriageNative+PERFORMANCE_INFORMATION
$pi.cb = [uint32][System.Runtime.InteropServices.Marshal]::SizeOf($pi)
$okPi = [WinDevTriageNative]::GetPerformanceInfo([ref]$pi, $pi.cb)
$ramTotalGb = 0; $ramAvailGb = 0; $ramUsedPct = 0; $commitGb = 0; $nonPagedGb = 0
if ($okPi) {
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

# AC Sleep timeout via locale-independent powercfg /q hex index
$acSleepSec = $null
try {
    $pq = & powercfg /q SCHEME_CURRENT SUB_SLEEP STANDBYIDLE 2>$null
    $hexMatches = @([regex]::Matches(($pq -join "`n"), '0x[0-9a-fA-F]{8}') | ForEach-Object { $_.Value })
    if ($hexMatches.Count -ge 2) {
        $acSleepSec = [Convert]::ToInt32($hexMatches[$hexMatches.Count - 2], 16)
    }
} catch {}

$perfStatus = 'GREEN'
$perfFlags = New-Object System.Collections.Generic.List[string]
if ($ramUsedPct -ge 90 -or $nonPagedGb -ge 2.0) { $perfStatus = 'RED' }
elseif ($ramUsedPct -ge 80 -or $nonPagedGb -ge 1.2) { $perfStatus = 'YELLOW' }
if ($ramUsedPct -ge 80) { $perfFlags.Add("High RAM ($ramUsedPct%)") }
if ($nonPagedGb -ge 1.2) { $perfFlags.Add("High Non-Paged Pool (${nonPagedGb}GB)") }

$sleepStr = if ($null -eq $acSleepSec) { 'unknown' } elseif ($acSleepSec -eq 0) { 'Never(0s)' } else { "${acSleepSec}s" }
$perfSummary = "RAM ${ramUsedPct}% (Avail ${ramAvailGb}/${ramTotalGb}GB) | Commit ${commitGb}GB | NonPaged ${nonPagedGb}GB | Overlay=$ovLabel | ACSleep=$sleepStr"

# ==============================================================================
# PILLAR 5: ENVIRONMENT & TOOLCHAINS (Reuses sibling windows-env-ops/scripts/env-audit.ps1)
# ==============================================================================
$envStatus = 'GREEN'
$envSummary = 'Skipped (-SkipEnvSubAudit)'
$envMetrics = $null
$siblingEnvAudit = Join-Path (Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent) 'windows-env-ops\scripts\env-audit.ps1'

if (-not $SkipEnvSubAudit) {
    if (Test-Path -LiteralPath $siblingEnvAudit) {
        $tmpEnvJson = Join-Path $env:TEMP ("win_dev_triage_env_{0}.json" -f $PID)
        try {
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $siblingEnvAudit -RefreshProcessEnv -OutJson $tmpEnvJson -Quiet
            if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $tmpEnvJson)) {
                $ej = ([System.IO.File]::ReadAllText($tmpEnvJson, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
                $envMetrics = $ej.metrics
                $p0 = [int]$envMetrics.findings_p0
                $p1 = [int]$envMetrics.findings_p1
                $p2 = [int]$envMetrics.findings_p2
                if ($p0 -gt 0) { $envStatus = 'RED' }
                elseif ($p1 -gt 0) { $envStatus = 'YELLOW' }
                else { $envStatus = 'GREEN' }
                $envSummary = "Findings P0=$p0/P1=$p1/P2=$p2 | Broken=$($envMetrics.broken_toolchains_count) | StoreStubs=$($envMetrics.store_stub_total_count) | LongPaths=$($envMetrics.long_paths_enabled) | DevMode=$($envMetrics.dev_mode_enabled) | PYUTF8=$($envMetrics.pythonutf8_effective)"
            } else {
                $envStatus = 'YELLOW'
                $envSummary = "env-audit.ps1 exited $LASTEXITCODE"
            }
        } finally {
            if (Test-Path -LiteralPath $tmpEnvJson) { Remove-Item -LiteralPath $tmpEnvJson -Force -ErrorAction SilentlyContinue }
        }
    } else {
        # Fallback lightweight check if standalone without sibling windows-env-ops
        $lp = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name LongPathsEnabled -ErrorAction SilentlyContinue).LongPathsEnabled
        $pyu = [Environment]::GetEnvironmentVariable('PYTHONUTF8', 'User')
        $envStatus = if ($lp -ne 1 -or $pyu -ne '1') { 'YELLOW' } else { 'GREEN' }
        $envSummary = "Lightweight fallback: LongPathsEnabled=$lp | PYTHONUTF8=$pyu"
    }
}

$sw.Stop()
$elapsedSec = [math]::Round($sw.Elapsed.TotalSeconds, 1)

$pillars = @(
    [ordered]@{ pillar = 'Storage';     specialist = 'windows-storage-ops'; status = $storageStatus; summary = $storageSummary },
    [ordered]@{ pillar = 'Network';     specialist = 'windows-network-ops'; status = $netStatus;     summary = $networkSummary },
    [ordered]@{ pillar = 'Apps';        specialist = 'windows-app-migrate'; status = $appStatus;     summary = $appSummary },
    [ordered]@{ pillar = 'Performance'; specialist = 'windows-perf-ops';    status = $perfStatus;    summary = $perfSummary },
    [ordered]@{ pillar = 'Environment'; specialist = 'windows-env-ops';     status = $envStatus;     summary = $envSummary }
)

$priorityOrder = @{ 'RED' = 0; 'YELLOW' = 1; 'GREEN' = 2 }
$recommended = @($pillars | Where-Object { $_.status -ne 'GREEN' } | Sort-Object { $priorityOrder[$_.status] } | ForEach-Object { $_.specialist })

$result = [ordered]@{
    schema_version          = 1
    tool                    = 'win-dev-triage'
    version                 = $triageVersion
    timestamp               = (Get-Date).ToString('o')
    elapsed_seconds         = $elapsedSec
    read_only               = $true
    pillars                 = $pillars
    recommended_specialists = $recommended
    details                 = [ordered]@{
        disks          = $disks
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
        $tag = ("[{0,-6}]" -f $p.status)
        Write-Output (" {0} {1,-11} -> {2}" -f $tag, $p.pillar, $p.specialist)
        Write-Output ("          {0}" -f $p.summary)
    }
    Write-Output "------------------------------------------------------------------"
    if ($recommended.Count -gt 0) {
        Write-Output (" Recommended Handoff Order : {0}" -f ($recommended -join ' -> '))
    } else {
        Write-Output " All 5 Pillars GREEN! No urgent remediation required."
    }
    Write-Output " Mode: 100% Read-Only (0 mutations, 0 UAC). Hand off edits to specialists."
}
