#requires -Version 5.1
<#
.SYNOPSIS
    Automated local & CI verification gate for windows-perf-ops.
    Tests frontmatter, PowerShell 5.1 AST syntax, privacy hygiene, live read-only
    perf-audit.ps1 + compare-perf.ps1, anti-snake-oil & protected-service guards,
    dual-switch auth gate, and isolated sandbox Dry-Run -> Execute -> LIFO Undo.
#>
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$skillDir = Split-Path -Path $PSScriptRoot -Parent
$failures = New-Object System.Collections.Generic.List[string]

function Pass([string]$Msg) { Write-Host "[PASS] $Msg" -ForegroundColor Green }
function Fail([string]$Msg) { $failures.Add($Msg); Write-Host "[FAIL] $Msg" -ForegroundColor Red }

Write-Output "============================================================"
Write-Output " Windows Perf Ops - Skill Verification Gate"
Write-Output " Skill Dir: $skillDir"
Write-Output "============================================================"

# 1. Frontmatter validation
try {
    $fmOut = python (Join-Path $skillDir 'tests\validate_frontmatter.py') (Join-Path $skillDir 'SKILL.md') 2>&1
    if ($LASTEXITCODE -ne 0) { throw ($fmOut -join "`n") }
    Pass "validate_frontmatter.py OK"
} catch {
    Fail "validate_frontmatter.py failed: $($_.Exception.Message)"
}

# 2. PowerShell 5.1 AST syntax check on every script
$psFiles = @(Get-ChildItem -Path (Join-Path $skillDir 'scripts') -Filter '*.ps1' | Sort-Object Name)
foreach ($f in $psFiles) {
    $tokens = $null
    $errs = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errs)
    if ($errs -and $errs.Count -gt 0) {
        Fail "AST syntax error in $($f.Name): $($errs[0].Message)"
    } else {
        Pass "AST syntax OK: $($f.Name)"
    }
}

# 3. Privacy & personal-path hygiene scan
$scanFiles = @(Get-ChildItem -Path $skillDir -Recurse -File | Where-Object {
    $_.FullName -notmatch '\\\.git\\|\\dist\\|\\__pycache__\\' -and $_.Name -ne 'verify-skill.ps1'
})
$bannedRegex = 'C:\\Users\\yuwen|D:\\programe|MECHREVO|AutoNetGuard|WpsUpdateTask_yuwen|ghp_[A-Za-z0-9]{20,}'
$leaks = @()
foreach ($sf in $scanFiles) {
    $txt = [System.IO.File]::ReadAllText($sf.FullName, [System.Text.Encoding]::UTF8)
    if ($txt -match $bannedRegex) {
        $leaks += "$($sf.FullName.Replace($skillDir + '\', '')) matched '$($Matches[0])'"
    }
}
if ($leaks.Count -gt 0) {
    Fail ("Private path/secret leak found: " + ($leaks -join '; '))
} else {
    Pass "No private path / username / secret across $($scanFiles.Count) repo files"
}

# 4. Read-only perf-audit.ps1 + compare-perf.ps1 smoke test
$tmpRoot = Join-Path $env:TEMP ("win_perf_ops_verify_{0}" -f $PID)
$null = New-Item -ItemType Directory -Path $tmpRoot -Force
$sandboxReg = "HKCU:\Software\WindowsPerfOpsVerifySandbox_$PID"

try {
    $snapA = Join-Path $tmpRoot 'snap_a.json'
    $snapB = Join-Path $tmpRoot 'snap_b.json'
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $skillDir 'scripts\perf-audit.ps1') -OutJson $snapA -SkipBatteryXml | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $snapA)) {
        throw "perf-audit.ps1 failed to produce $snapA"
    }
    $jA = ([System.IO.File]::ReadAllText($snapA, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
    if ($jA.schema_version -ne 1 -or $jA.metrics.ram_total_gb -le 0) {
        throw "Invalid snapshot schema or ram_total_gb <= 0"
    }
    Pass "perf-audit.ps1 read-only snapshot OK (RAM=$($jA.metrics.ram_total_gb)GB, PoolTags=$(@($jA.top_pool_tags).Count))"

    Copy-Item -LiteralPath $snapA -Destination $snapB -Force
    $cmpOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $skillDir 'scripts\compare-perf.ps1') -BeforeJson $snapA -AfterJson $snapB 2>&1
    if ($LASTEXITCODE -ne 0 -or (($cmpOut -join "`n") -notmatch 'AC Power Mode Overlay')) {
        throw "compare-perf.ps1 failed"
    }
    Pass "compare-perf.ps1 12-metric table OK"

function Invoke-ChildPsExitCode([string[]]$ArgList) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $null = & powershell.exe -NoProfile -ExecutionPolicy Bypass @ArgList 2>&1
        return $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }
}

    # 5. Anti-Snake-Oil guard test
    $snakePlan = Join-Path $tmpRoot 'snake_oil.json'
    '{"plan_name":"snake","actions":[{"type":"disable_paging_executive"}]}' | Set-Content -Path $snakePlan -Encoding UTF8
    $rcSnake = Invoke-ChildPsExitCode @('-File', (Join-Path $skillDir 'scripts\invoke-perf-plan.ps1'), '-PlanPath', $snakePlan)
    if ($rcSnake -eq 0) {
        Fail "Anti-Snake-Oil guard failed to reject disable_paging_executive"
    } else {
        Pass "Anti-Snake-Oil guard rejected disable_paging_executive (exit=$rcSnake)"
    }

    # 6. Protected Service guard test
    $protPlan = Join-Path $tmpRoot 'protected_svc.json'
    '{"plan_name":"prot","actions":[{"type":"set_service_manual","service_name":"WinDefend"}]}' | Set-Content -Path $protPlan -Encoding UTF8
    $rcProt = Invoke-ChildPsExitCode @('-File', (Join-Path $skillDir 'scripts\invoke-perf-plan.ps1'), '-PlanPath', $protPlan)
    if ($rcProt -eq 0) {
        Fail "Protected Service guard failed to reject WinDefend"
    } else {
        Pass "Protected Service guard rejected WinDefend (exit=$rcProt)"
    }

    # 7. Isolated Sandbox setup (HKCU sandbox registry + temp .wslconfig)
    $null = New-Item -Path $sandboxReg -Force
    $origBytes = [byte[]]@(2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    Set-ItemProperty -LiteralPath $sandboxReg -Name 'FakeUpdater' -Type Binary -Value $origBytes
    $sandboxWsl = Join-Path $tmpRoot '.wslconfig'
    "[wsl2]`nmemory=8GB`n" | Set-Content -Path $sandboxWsl -Encoding UTF8

    $sbPlanPath = Join-Path $tmpRoot 'sandbox_plan.json'
    $sbPlanObj = @{
        plan_name = 'sandbox_test'
        actions   = @(
            @{ type = 'disable_startup_hkcu'; entry_name = 'FakeUpdater'; registry_root = $sandboxReg },
            @{ type = 'set_wslconfig'; wslconfig_path = $sandboxWsl; content = "[wsl2]`nmemory=4GB`n" }
        )
    }
    [System.IO.File]::WriteAllText($sbPlanPath, ($sbPlanObj | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
    $sbRuns = Join-Path $tmpRoot 'runs'

    # 8. Auth Gate: -Execute without -ConfirmedByUser MUST exit 2 with 0 mutations
    $rcGate = Invoke-ChildPsExitCode @('-File', (Join-Path $skillDir 'scripts\invoke-perf-plan.ps1'), '-PlanPath', $sbPlanPath, '-Execute', '-RunsRoot', $sbRuns)
    $bAfterGate = [byte[]](Get-ItemProperty -LiteralPath $sandboxReg -Name 'FakeUpdater').FakeUpdater
    if ($rcGate -ne 2 -or $bAfterGate[0] -ne 2) {
        Fail "Auth Gate failed (exit=$rcGate, byte0=$($bAfterGate[0]))"
    } else {
        Pass "Auth Gate blocked unconfirmed -Execute (exit=2, 0 mutations)"
    }

    # 9. Sandbox Dry-Run (0 mutations)
    $rcDry = Invoke-ChildPsExitCode @('-File', (Join-Path $skillDir 'scripts\invoke-perf-plan.ps1'), '-PlanPath', $sbPlanPath, '-RunsRoot', $sbRuns)
    $bAfterDry = [byte[]](Get-ItemProperty -LiteralPath $sandboxReg -Name 'FakeUpdater').FakeUpdater
    if ($rcDry -ne 0 -or $bAfterDry[0] -ne 2) {
        Fail "Sandbox Dry-Run failed or mutated state (exit=$rcDry)"
    } else {
        Pass "Sandbox Dry-Run preview OK (0 mutations)"
    }

    # 10. Sandbox Authorized Execute
    $rcExec = Invoke-ChildPsExitCode @('-File', (Join-Path $skillDir 'scripts\invoke-perf-plan.ps1'), '-PlanPath', $sbPlanPath, '-Execute', '-ConfirmedByUser', '-RunsRoot', $sbRuns)
    $bAfterExec = [byte[]](Get-ItemProperty -LiteralPath $sandboxReg -Name 'FakeUpdater').FakeUpdater
    $wslAfterExec = Get-Content -LiteralPath $sandboxWsl -Raw
    if ($rcExec -ne 0 -or $bAfterExec[0] -ne 3 -or ($wslAfterExec -notmatch 'memory=4GB')) {
        Fail "Sandbox Authorized Execute did not apply expected changes (exit=$rcExec)"
    } else {
        Pass "Sandbox Authorized Execute applied HKCU StartupApproved (0x03) & .wslconfig"
    }

    # 11. Sandbox LIFO Undo verification
    $undoScript = @(Get-ChildItem -Path $sbRuns -Recurse -Filter 'undo.ps1' | Select-Object -First 1)
    if ($undoScript.Count -eq 0) { throw "undo.ps1 not generated in sandbox run" }
    $rcUndo = Invoke-ChildPsExitCode @('-File', $undoScript[0].FullName)
    $bAfterUndo = [byte[]](Get-ItemProperty -LiteralPath $sandboxReg -Name 'FakeUpdater').FakeUpdater
    $wslAfterUndo = Get-Content -LiteralPath $sandboxWsl -Raw
    if ($rcUndo -ne 0 -or $bAfterUndo[0] -ne 2 -or ($wslAfterUndo -notmatch 'memory=8GB')) {
        Fail "Sandbox LIFO undo.ps1 failed to restore exact original state (exit=$rcUndo)"
    } else {
        Pass "Sandbox LIFO undo.ps1 restored HKCU binary bytes (0x02) & .wslconfig 100%"
    }
} finally {
    if (Test-Path -LiteralPath $sandboxReg) { Remove-Item -LiteralPath $sandboxReg -Recurse -Force -ErrorAction SilentlyContinue }
    if (Test-Path -LiteralPath $tmpRoot) { Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue }
}

Write-Output ""
Write-Output "============================================================"
if ($failures.Count -gt 0) {
    Write-Host ("VERIFICATION FAILED (" + $failures.Count + " failures)") -ForegroundColor Red
    exit 1
} else {
    Write-Host "ALL VERIFICATION GATES PASSED!" -ForegroundColor Green
    exit 0
}
