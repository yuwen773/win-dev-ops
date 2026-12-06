#requires -Version 7.0
<#
.SYNOPSIS
    Deterministic regression for the perf audit -> plan-from-audit -> Dry-Run loop and
    the parameter-level safety guards added to Test-ActionIsSafe.
#>
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$perfDir = Join-Path $repo 'skills\windows-perf-ops\scripts'
$temp = (Resolve-Path -LiteralPath $env:TEMP).Path
$scratch = Join-Path $temp ('win-dev-ops-plan-' + [guid]::NewGuid().ToString('N'))
$failures = New-Object System.Collections.Generic.List[string]
function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { $failures.Add($Message) }
}
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$null = New-Item -ItemType Directory -Path $scratch

try {
    $auditPath = Join-Path $scratch 'audit.json'
    $planPath = Join-Path $scratch 'plan.json'
    $audit = [ordered]@{
        schema_version = 1
        tool           = 'windows-perf-ops'
        captured_at    = '2026-01-01T00:00:00Z'
        is_admin       = $false
        structured_findings = @(
            [ordered]@{
                code = 'P0_AC_POWER_OVERLAY_EFFICIENCY'; severity = 'P0'; title = 'AC efficiency'
                remediation_class = 'automatic'; evidence = @{}
                suggested_actions = @([ordered]@{ type = 'set_power_overlay'; power_source = 'AC'; target_overlay = 'best_performance' })
                candidates = @()
            },
            [ordered]@{
                code = 'P1_MOUSE_WAKE_ARMED_IN_S0IX'; severity = 'P1'; title = 'Mouse wake'
                remediation_class = 'automatic'; evidence = @{}
                suggested_actions = @([ordered]@{ type = 'disable_wake_device'; device_name = 'HID-compliant mouse' })
                candidates = @()
            },
            [ordered]@{
                code = 'INFO_NON_ADMIN_DEEP_SLEEPSTUDY_REQUIRES_UAC'; severity = 'INFO'; title = 'Deep audit'
                remediation_class = 'automatic'; evidence = @{}
                suggested_actions = @([ordered]@{ type = 'admin_deep_audit' })
                candidates = @()
            },
            [ordered]@{
                code = 'P0_HIGH_RAM_PRESSURE'; severity = 'P0'; title = 'RAM pressure'
                remediation_class = 'manual'; evidence = @{}
                suggested_actions = @()
                candidates = @([ordered]@{ process_group = 'Example'; private_gb = 1.0 })
            }
        )
    }
    [System.IO.File]::WriteAllText($auditPath, ($audit | ConvertTo-Json -Depth 10), $utf8NoBom)

    $generate = @(& pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $perfDir 'plan-from-audit.ps1') `
            -AuditPath $auditPath -OutPlan $planPath -Quiet 2>&1)
    Assert-True ($LASTEXITCODE -eq 0) "plan-from-audit failed: $($generate -join ' ')"

    $plan = ([System.IO.File]::ReadAllText($planPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
    $types = @($plan.actions | ForEach-Object { $_.type })
    Assert-True ($types.Count -eq 3) "Expected 3 automatic actions, got: $($types -join ', ')"
    Assert-True ($types -contains 'set_power_overlay' -and $types -contains 'disable_wake_device' -and $types -contains 'admin_deep_audit') 'Generated plan is missing an expected automatic action.'
    Assert-True ($types -notcontains 'set_service_manual') 'Manual candidates must never become automatic actions.'
    Assert-True (@($plan.skipped_findings | Where-Object { $_.code -eq 'P0_HIGH_RAM_PRESSURE' }).Count -eq 1) 'Manual finding was not reported as skipped.'

    $dryRun = @(& pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $perfDir 'invoke-perf-plan.ps1') -PlanPath $planPath 2>&1)
    Assert-True ($LASTEXITCODE -eq 0) 'Generated plan failed the Dry-Run preview.'
    Assert-True (($dryRun -join "`n") -match 'DRY-RUN COMPLETE') 'Dry-Run did not confirm zero changes.'

    $manualOnlyPath = Join-Path $scratch 'manual-only.json'
    $manualOnlyPlan = Join-Path $scratch 'manual-only-plan.json'
    $manualOnly = [ordered]@{ schema_version = 1; tool = 'windows-perf-ops'; captured_at = '2026-01-01T00:00:00Z'; structured_findings = @($audit.structured_findings[3]) }
    [System.IO.File]::WriteAllText($manualOnlyPath, ($manualOnly | ConvertTo-Json -Depth 10), $utf8NoBom)
    $null = @(& pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $perfDir 'plan-from-audit.ps1') `
            -AuditPath $manualOnlyPath -OutPlan $manualOnlyPlan -Quiet 2>&1)
    Assert-True ($LASTEXITCODE -eq 3) 'A manual-only audit must exit 3 instead of writing an empty plan.'
    Assert-True (-not (Test-Path -LiteralPath $manualOnlyPlan)) 'A manual-only audit must not leave an empty plan file.'

    $unsafeCases = @(
        @{ name = 'idle-seconds'; action = [ordered]@{ type = 'set_power_idle_timeout'; subgroup = 'SUB_SLEEP'; setting = 'STANDBYIDLE'; seconds = 999999 } },
        @{ name = 'protected-service'; action = [ordered]@{ type = 'set_service_manual'; service_name = 'WinDefend' } },
        @{ name = 'bad-task-path'; action = [ordered]@{ type = 'disable_scheduled_task'; task_path = 'C:\evil'; task_name = 'x' } },
        @{ name = 'bad-subgroup'; action = [ordered]@{ type = 'set_power_idle_timeout'; subgroup = "SUB_SLEEP'; evil"; setting = 'STANDBYIDLE'; seconds = 0 } }
    )
    foreach ($case in $unsafeCases) {
        $badPath = Join-Path $scratch ("bad-$($case.name).json")
        $badPlan = [ordered]@{ plan_name = 'bad'; actions = @($case.action) }
        [System.IO.File]::WriteAllText($badPath, ($badPlan | ConvertTo-Json -Depth 8), $utf8NoBom)
        $null = @(& pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $perfDir 'invoke-perf-plan.ps1') -PlanPath $badPath 2>&1)
        Assert-True ($LASTEXITCODE -ne 0) "Unsafe action '$($case.name)' was not rejected before Dry-Run."
    }
} finally {
    if ((Test-Path -LiteralPath $scratch) -and (Resolve-Path -LiteralPath $scratch).Path -eq $scratch -and
        (Split-Path -Parent $scratch) -eq $temp) {
        Remove-Item -LiteralPath $scratch -Recurse -Force
    }
}

if ($failures.Count -gt 0) {
    throw ($failures -join "`n")
}
Write-Output 'Perf audit -> plan generation -> Dry-Run and parameter safety guards passed.'
