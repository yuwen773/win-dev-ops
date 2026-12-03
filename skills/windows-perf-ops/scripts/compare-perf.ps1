#requires -Version 5.1
<#
.SYNOPSIS
    Compares two perf-audit.ps1 JSON snapshots (Before vs After) and prints a
    quantified 12-metric comparison table.
#>
param(
    [Parameter(Mandatory = $true)][string]$BeforeJson,
    [Parameter(Mandatory = $true)][string]$AfterJson
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'perf-common.ps1')

$b = (Read-JsonFile -Path $BeforeJson).metrics
$a = (Read-JsonFile -Path $AfterJson).metrics

function Format-NumDelta($beforeVal, $afterVal, [string]$Unit = '') {
    if ($null -eq $beforeVal -or $null -eq $afterVal) { return 'N/A' }
    $d = [math]::Round(([double]$afterVal - [double]$beforeVal), 2)
    $sign = if ($d -gt 0) { '+' } else { '' }
    return "$sign$d$Unit"
}

$rows = @(
    [PSCustomObject]@{ Metric = 'AC Power Mode Overlay';     Before = $b.ac_overlay_label;          After = $a.ac_overlay_label;          Delta = $(if ($b.ac_overlay_label -ne $a.ac_overlay_label) { 'CHANGED' } else { 'unchanged' }) },
    [PSCustomObject]@{ Metric = 'AC Sleep Timeout (sec)';    Before = $b.ac_sleep_idle_sec;         After = $a.ac_sleep_idle_sec;         Delta = Format-NumDelta $b.ac_sleep_idle_sec $a.ac_sleep_idle_sec 's' },
    [PSCustomObject]@{ Metric = 'Wake-Armed Devices';        Before = $b.wake_armed_count;          After = $a.wake_armed_count;          Delta = Format-NumDelta $b.wake_armed_count $a.wake_armed_count '' },
    [PSCustomObject]@{ Metric = '3rd-Party Running Services';Before = $b.running_services_3p;       After = $a.running_services_3p;       Delta = Format-NumDelta $b.running_services_3p $a.running_services_3p '' },
    [PSCustomObject]@{ Metric = 'Total Running Services';    Before = $b.running_services_total;    After = $a.running_services_total;    Delta = Format-NumDelta $b.running_services_total $a.running_services_total '' },
    [PSCustomObject]@{ Metric = 'HKCU Enabled Startup Items';Before = $b.hkcu_startup_enabled;      After = $a.hkcu_startup_enabled;      Delta = Format-NumDelta $b.hkcu_startup_enabled $a.hkcu_startup_enabled '' },
    [PSCustomObject]@{ Metric = 'Non-MS Enabled Tasks';      Before = $b.non_ms_tasks_enabled;      After = $a.non_ms_tasks_enabled;      Delta = Format-NumDelta $b.non_ms_tasks_enabled $a.non_ms_tasks_enabled '' },
    [PSCustomObject]@{ Metric = 'Physical RAM In Use (GB)';  Before = "$($b.ram_in_use_gb) ($($b.ram_in_use_pct)%)"; After = "$($a.ram_in_use_gb) ($($a.ram_in_use_pct)%)"; Delta = Format-NumDelta $b.ram_in_use_gb $a.ram_in_use_gb ' GB' },
    [PSCustomObject]@{ Metric = 'Physical RAM Available (GB)';Before = $b.ram_available_gb;         After = $a.ram_available_gb;          Delta = Format-NumDelta $b.ram_available_gb $a.ram_available_gb ' GB' },
    [PSCustomObject]@{ Metric = 'Commit Charge Total (GB)';  Before = $b.commit_total_gb;           After = $a.commit_total_gb;           Delta = Format-NumDelta $b.commit_total_gb $a.commit_total_gb ' GB' },
    [PSCustomObject]@{ Metric = 'Kernel Non-Paged Pool (GB)';Before = $b.kernel_nonpaged_gb;        After = $a.kernel_nonpaged_gb;        Delta = Format-NumDelta $b.kernel_nonpaged_gb $a.kernel_nonpaged_gb ' GB' },
    [PSCustomObject]@{ Metric = 'OS Total Handles';          Before = $b.handle_count;              After = $a.handle_count;              Delta = Format-NumDelta $b.handle_count $a.handle_count '' }
)

Write-Output "================================================================"
Write-Output "  Windows Perf Ops - Before / After Quantified Comparison"
Write-Output "================================================================"
$rows | Format-Table -AutoSize | Out-String | Write-Output
