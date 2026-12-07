#requires -Version 7.0
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$triage = Join-Path $repoRoot 'skills/win-dev-triage/scripts/workstation-triage.ps1'
$performance = Join-Path $repoRoot 'skills/windows-perf-ops/scripts/perf-audit.ps1'
$reportPath = Join-Path $env:TEMP ('win-dev-ops-limited-' + [guid]::NewGuid() + '.json')
$testDrive = [IO.Path]::ChangeExtension($reportPath, $null)
$testApps = Join-Path $testDrive 'Apps'
$failures = [System.Collections.Generic.List[string]]::new()

function Write-AccessDenied($Cmdlet) {
    $errorRecord = [System.Management.Automation.ErrorRecord]::new(
        [UnauthorizedAccessException]::new('Simulated sandbox access denied'),
        'SandboxAccessDenied', [System.Management.Automation.ErrorCategory]::PermissionDenied, $null)
    $Cmdlet.WriteError($errorRecord)
}

function Get-CimInstance {
    [CmdletBinding()]
    param([Parameter(Position = 0)][string]$ClassName, [string]$Filter, [string]$Namespace)
    if ($ClassName -eq 'Win32_LogicalDisk' -and -not $denyDisks) {
        [pscustomobject]@{ DeviceID = $env:SystemDrive; Size = 100GB; FreeSpace = 80GB }
        if ($includeDataDrive) {
            [pscustomobject]@{ DeviceID = $testDrive; Size = 100GB; FreeSpace = 8GB }
        }
        return
    }
    Write-AccessDenied $PSCmdlet
}

function Get-NetAdapter {
    [CmdletBinding()]
    param()
    if ($denyAdapter) { Write-AccessDenied $PSCmdlet; return }
    [pscustomobject]@{ Name = 'Ethernet'; InterfaceDescription = 'Physical Adapter'; Status = 'Up' }
}

function Get-DnsClientServerAddress {
    [CmdletBinding()]
    param([string]$AddressFamily)
    if ($denyDns) { Write-AccessDenied $PSCmdlet; return }
    [pscustomobject]@{ ServerAddresses = @('192.0.2.53') }
}

function Get-ItemProperty {
    [CmdletBinding()]
    param([Parameter(Position = 0)][string]$Path, [string]$Name)
    if ($Path -eq 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings') {
        return [pscustomobject]@{ ProxyEnable = 1; ProxyServer = 'fixture-user:fixture-password@proxy.example.test:8080' }
    }
    Microsoft.PowerShell.Management\Get-ItemProperty @PSBoundParameters
}

# A fresh test process uses this type to exercise the native-query failure path.
Add-Type -TypeDefinition @'
public static class WinDevTriageNative {
    public struct PERFORMANCE_INFORMATION { public uint cb; }
    public static bool GetPerformanceInfo(ref PERFORMANCE_INFORMATION info, uint size) => false;
    public static uint PowerGetEffectiveOverlayScheme(out System.Guid guid) {
        guid = System.Guid.Empty;
        return 1;
    }
    public static string ReadWinHttpMode() => "Direct";
    public static uint ReadAcSleep(out uint seconds) { seconds = 900; return 0; }
}
'@

try {
    $denyDisks = $true
    $denyAdapter = $true
    $denyDns = $false
    & $triage -SkipEnvSubAudit -OutJson $reportPath -Quiet
    $reportJson = Get-Content -LiteralPath $reportPath -Raw
    $report = $reportJson | ConvertFrom-Json
    $storage = $report.pillars | Where-Object pillar -eq 'Storage'
    $apps = $report.pillars | Where-Object pillar -eq 'Apps'
    $network = $report.pillars | Where-Object pillar -eq 'Network'
    $perf = $report.pillars | Where-Object pillar -eq 'Performance'
    $envPillar = $report.pillars | Where-Object pillar -eq 'Environment'
    if ($storage.status -ne 'UNKNOWN' -or $storage.summary -notmatch 'unavailable' -or $apps.status -ne 'UNKNOWN') {
        $failures.Add('Unavailable disk inventory must mark storage and software hygiene as incomplete.')
    }
    if ($network.status -ne 'UNKNOWN' -or $network.summary -notmatch 'TUN=Unavailable' -or $network.summary -notmatch 'DNS=192\.0\.2\.53') {
        $failures.Add('A denied adapter query must leave TUN unknown and preserve successful DNS data.')
    }
    if ($reportJson -match 'fixture-user|fixture-password' -or $network.summary -notmatch 'WinINET=ON') {
        $failures.Add('The triage report must show that WinINET is enabled without exposing proxy credentials.')
    }
    if ($perf.status -ne 'UNKNOWN' -or $null -ne $report.details.memory.total_gb -or
        $envPillar.status -ne 'SKIPPED' -or $report.recommended_specialists -contains 'windows-env-ops') {
        $failures.Add('A failed native probe and an intentionally skipped audit must keep distinct statuses.')
    }

    $denyDisks = $false
    $denyAdapter = $false
    $denyDns = $true
    & $triage -SkipEnvSubAudit -OutJson $reportPath -Quiet
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    $storage = $report.pillars | Where-Object pillar -eq 'Storage'
    $network = $report.pillars | Where-Object pillar -eq 'Network'
    if ($storage.status -ne 'GREEN' -or $network.status -notin @('UNKNOWN', 'YELLOW') -or $network.summary -notmatch 'DNS=Unavailable') {
        $failures.Add('A denied DNS query must mark the network incomplete without changing a healthy storage result.')
    }

    $includeDataDrive = $true
    $null = New-Item -ItemType Directory -Path $testApps -Force
    foreach ($name in @('app.exe', 'app.dll', 'helper.dll')) {
        New-Item -ItemType File -Path (Join-Path $testApps $name) | Out-Null
    }
    & $triage -SkipEnvSubAudit -OutJson $reportPath -Quiet
    $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
    $storage = $report.pillars | Where-Object pillar -eq 'Storage'
    $apps = $report.pillars | Where-Object pillar -eq 'Apps'
    $network = $report.pillars | Where-Object pillar -eq 'Network'
    if ($storage.status -ne 'RED' -or -not $storage.summary.Contains("$testDrive 8/100GB")) {
        $failures.Add('A low-capacity data drive must turn Storage red and identify that drive.')
    }
    if ($apps.status -ne 'YELLOW' -or $report.details.scattered_roots.path -notcontains $testApps) {
        $failures.Add('App Hygiene must detect a flat install in a first-level data-drive folder.')
    }
    if ($network.summary -notmatch 'WinHTTP=Direct' -or $report.details.power.ac_sleep_sec -ne 900) {
        $failures.Add('Triage must use the structured WinHTTP mode and AC sleep reading.')
    }

    Remove-Item -LiteralPath $reportPath
    try {
        $auditOutput = @(& $performance -OutJson $reportPath -SkipBatteryXml -TopProcesses 2 2>&1)
        $auditErrors = @($auditOutput | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
        if ($auditErrors.Count -gt 0) { $failures.Add('Denied CIM queries produced PowerShell errors instead of a partial audit.') }
        $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
        if ($report.schema_version -ne 1 -or $report.metrics.ram_total_gb -le 0 -or
            $report.metrics.kernel_nonpaged_gb -le 0 -or $null -ne $report.host.uptime_hours -or
            $null -ne $report.host.ac_online -or $null -ne $report.metrics.pages_per_sec -or
            $null -ne $report.metrics.running_services_total -or $report.unavailable_probes -notcontains 'Win32_OperatingSystem') {
            $failures.Add('The partial audit must retain native memory readings and mark unobserved CIM metrics as unavailable.')
        }
    } catch {
        $failures.Add("Performance audit did not finish with denied CIM access: $($_.Exception.Message)")
    }
} finally {
    if (Test-Path -LiteralPath $reportPath) { Remove-Item -LiteralPath $reportPath -Force }
    foreach ($name in @('app.exe', 'app.dll', 'helper.dll')) {
        $file = Join-Path $testApps $name
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file }
    }
    if (Test-Path -LiteralPath $testApps) { [IO.Directory]::Delete($testApps) }
    if (Test-Path -LiteralPath $testDrive) { [IO.Directory]::Delete($testDrive) }
}

if ($failures.Count -gt 0) { throw ($failures -join "`n") }
Write-Output 'Limited-access triage and performance regression checks passed.'
