#requires -Version 7.0
<#
.SYNOPSIS
    Converts a perf-audit.ps1 structured snapshot into a draft invoke-perf-plan JSON plan.
    Strictly read-only with respect to the system: it writes one plan file and nothing else.
.DESCRIPTION
    Only findings whose remediation_class is 'automatic' become actions. Manual findings
    keep their review-only candidates in the audit snapshot and are listed as skipped.
    Every generated action still passes the invoke-perf-plan.ps1 safety validator and must
    be previewed with the default Dry-Run before any -Execute run.
#>
param(
    [Parameter(Mandatory = $true)][string]$AuditPath,
    [Parameter(Mandatory = $true)][string]$OutPlan,
    [string[]]$Include = @(),
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'perf-common.ps1')

if (-not (Test-Path -LiteralPath $AuditPath)) {
    throw "Audit JSON not found: $AuditPath"
}
$audit = Read-JsonFile -Path $AuditPath
$findings = @($audit.structured_findings)
if ($findings.Count -eq 0) {
    throw "Audit JSON has no structured_findings. Re-run perf-audit.ps1 with the current version."
}

$supportedTypes = @(
    'disable_startup_hkcu',
    'set_wslconfig',
    'set_power_overlay',
    'set_power_idle_timeout',
    'disable_wake_device',
    'set_service_manual',
    'disable_scheduled_task',
    'admin_deep_audit'
)

$actions = New-Object System.Collections.Generic.List[object]
$skipped = New-Object System.Collections.Generic.List[object]
$seen = New-Object System.Collections.Generic.HashSet[string]

foreach ($finding in $findings) {
    $code = [string]$finding.code
    if ($Include.Count -gt 0 -and $Include -notcontains $code) { continue }
    if ([string]$finding.remediation_class -ne 'automatic') {
        $skipped.Add([ordered]@{
            code     = $code
            severity = [string]$finding.severity
            reason   = "requires manual review ($([string]$finding.remediation_class))"
        })
        continue
    }
    foreach ($candidate in @($finding.suggested_actions)) {
        if ($null -eq $candidate -or -not $candidate.type) { continue }
        $actionType = [string]$candidate.type
        if ($supportedTypes -notcontains $actionType) {
            $skipped.Add([ordered]@{ code = $code; severity = [string]$finding.severity; reason = "unsupported action type '$actionType'" })
            continue
        }
        Test-ActionIsSafe -Action $candidate
        $key = ($candidate | ConvertTo-Json -Compress -Depth 5)
        if (-not $seen.Add($key)) { continue }
        $actions.Add($candidate)
    }
}

if ($actions.Count -eq 0) {
    Write-Output "No automatic remediation actions were derived from $AuditPath."
    foreach ($s in $skipped) { Write-Output ("  SKIP [{0}] {1}: {2}" -f $s.severity, $s.code, $s.reason) }
    Write-Output "Manual findings stay in the audit JSON; choose candidates explicitly and build a plan by hand."
    exit 3
}

$plan = [ordered]@{
    plan_name          = 'perf_from_audit'
    description        = "Draft plan generated from perf audit captured at $($audit.captured_at)"
    source_audit       = [ordered]@{
        path           = [System.IO.Path]::GetFullPath($AuditPath)
        captured_at    = $audit.captured_at
        schema_version = $audit.schema_version
    }
    generated_by       = 'windows-perf-ops/plan-from-audit.ps1'
    generated_at       = (Get-Date).ToString('o')
    actions            = $actions.ToArray()
    skipped_findings   = $skipped.ToArray()
}

Write-Utf8NoBom -Path $OutPlan -Text ($plan | ConvertTo-Json -Depth 8)

if (-not $Quiet) {
    Write-Output "================================================================"
    Write-Output "  Perf Plan Draft (read-only generation, 0 system changes)"
    Write-Output "  Source: $AuditPath"
    Write-Output "  Output: $OutPlan"
    Write-Output "================================================================"
    $index = 0
    foreach ($action in $actions) {
        $index++
        Write-Output ("  [{0:D2}] {1}" -f $index, ($action | ConvertTo-Json -Compress -Depth 5))
    }
    foreach ($s in $skipped) {
        Write-Output ("  SKIP [{0}] {1}: {2}" -f $s.severity, $s.code, $s.reason)
    }
    Write-Output "----------------------------------------------------------------"
    Write-Output " Next: preview with invoke-perf-plan.ps1 -PlanPath <plan> (default Dry-Run)."
    Write-Output " Execute only after explicit approval: -Execute -ConfirmedByUser"
}
