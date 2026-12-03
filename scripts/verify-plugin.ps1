#requires -Version 5.1
<#
.SYNOPSIS
    Automated local & CI verification gate for the win-dev-ops multi-runtime plugin suite.
    Validates Antigravity, OpenAI Codex, and Claude Code manifests, rules/AGENTS.md
    context budget, all 6 SKILL.md frontmatters, PowerShell 5.1 AST syntax, privacy
    hygiene, and live read-only 5-pillar workstation-triage.ps1 execution.
#>
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$repoRoot = Split-Path -Path $PSScriptRoot -Parent
$failures = New-Object System.Collections.Generic.List[string]

function Pass([string]$Msg) { Write-Host "[PASS] $Msg" -ForegroundColor Green }
function Fail([string]$Msg) { $failures.Add($Msg); Write-Host "[FAIL] $Msg" -ForegroundColor Red }

Write-Output "=================================================================="
Write-Output " Win Dev Ops Suite - Multi-Runtime Plugin Verification Gate"
Write-Output " Repo Root: $repoRoot"
Write-Output "=================================================================="

# 1. Validate all 4 multi-runtime JSON manifests
$manifests = @(
    @{ path = 'plugin.json';                     label = 'Antigravity plugin.json';         req = @('name', 'displayName', 'description', 'logo', 'suggestedPrompts') },
    @{ path = '.codex-plugin\plugin.json';       label = 'Codex .codex-plugin/plugin.json'; req = @('name', 'version', 'description', 'skills', 'interface') },
    @{ path = '.claude-plugin\plugin.json';      label = 'Claude .claude-plugin/plugin.json'; req = @('name', 'version', 'description', 'skills') },
    @{ path = '.claude-plugin\marketplace.json'; label = 'Claude marketplace.json';         req = @('name', 'owner', 'plugins') }
)
foreach ($m in $manifests) {
    $full = Join-Path $repoRoot $m.path
    if (-not (Test-Path -LiteralPath $full)) {
        Fail "Missing manifest: $($m.path)"
        continue
    }
    try {
        $obj = ([System.IO.File]::ReadAllText($full, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
        $missing = @($m.req | Where-Object { $null -eq $obj.$_ })
        if ($missing.Count -gt 0) {
            Fail "$($m.label) missing fields: $($missing -join ', ')"
        } else {
            Pass "$($m.label) valid"
        }
    } catch {
        Fail "$($m.label) invalid JSON: $($_.Exception.Message)"
    }
}

# 2. Verify logo asset exists & matches relative path
$logoPath = Join-Path $repoRoot 'assets\logo.svg'
if (Test-Path -LiteralPath $logoPath) { Pass "Plugin logo asset exists: assets/logo.svg" }
else { Fail "Missing assets/logo.svg" }

# 3. Verify rules/AGENTS.md exists and respects lean context budget (<= 45 lines)
$rulesPath = Join-Path $repoRoot 'rules\AGENTS.md'
if (Test-Path -LiteralPath $rulesPath) {
    $ruleLines = @(Get-Content -LiteralPath $rulesPath -Encoding UTF8)
    if ($ruleLines.Count -gt 45) {
        Fail "rules/AGENTS.md exceeds 45-line context budget ($($ruleLines.Count) lines)"
    } else {
        Pass "rules/AGENTS.md lean context budget OK ($($ruleLines.Count) lines)"
    }
} else {
    Fail "Missing rules/AGENTS.md"
}

# 4. Validate all 6 SKILL.md frontmatters
$expectedSkills = @(
    'win-dev-triage',
    'windows-storage-ops',
    'windows-network-ops',
    'windows-app-migrate',
    'windows-perf-ops',
    'windows-env-ops'
)
$validator = Join-Path $repoRoot 'tests\validate_frontmatter.py'
foreach ($sk in $expectedSkills) {
    $skMd = Join-Path $repoRoot "skills\$sk\SKILL.md"
    if (-not (Test-Path -LiteralPath $skMd)) {
        Fail "Missing skill: skills/$sk/SKILL.md"
        continue
    }
    $out = & python $validator $skMd 2>&1
    if ($LASTEXITCODE -ne 0) {
        Fail "Frontmatter failed for $sk : $($out -join ' ')"
    } else {
        Pass "Frontmatter OK: skills/$sk/SKILL.md"
    }
}

# 5. PowerShell 5.1 AST syntax check on suite & triage scripts
$psFiles = @(
    Get-ChildItem -Path (Join-Path $repoRoot 'scripts') -Filter '*.ps1' -File
    Get-ChildItem -Path (Join-Path $repoRoot 'skills\win-dev-triage\scripts') -Filter '*.ps1' -File
)
foreach ($f in $psFiles) {
    $tokens = $null; $errs = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errs)
    if ($errs -and $errs.Count -gt 0) {
        Fail "AST syntax error in $($f.Name): $($errs[0].Message)"
    } else {
        Pass "AST syntax OK: $($f.Name)"
    }
}

# 6. Privacy hygiene scan across suite-owned files
$scanFiles = @(Get-ChildItem -Path $repoRoot -Recurse -File | Where-Object {
    $_.FullName -notmatch '\\\.git\\|\\dist\\|\\__pycache__\\|\\skills\\windows-' -and
    $_.Name -ne 'verify-plugin.ps1' -and
    $_.Extension -notin @('.gif', '.png', '.jpg', '.svg', '.skill')
})
$bannedRegex = 'C:\\Users\\yuwen|D:\\programe|CSUST_PASSWORD|DASHSCOPE_API_KEY|MSTP2026_HZ_PASS|钰玟|MECHREVO|ghp_[A-Za-z0-9]{20,}|sk-[A-Za-z0-9_-]{20,}'
$leaks = @()
foreach ($sf in $scanFiles) {
    $txt = [System.IO.File]::ReadAllText($sf.FullName, [System.Text.Encoding]::UTF8)
    if ($txt -match $bannedRegex) {
        $leaks += "$($sf.FullName.Replace($repoRoot + '\', '')) matched '$($Matches[0])'"
    }
}
if ($leaks.Count -gt 0) {
    Fail ("Privacy leak detected: " + ($leaks -join '; '))
} else {
    Pass "No private path / username / secret across $($scanFiles.Count) suite files"
}

# 7. Live read-only workstation-triage.ps1 smoke test
$tmpJson = Join-Path $env:TEMP ("win_dev_ops_triage_verify_{0}.json" -f $PID)
try {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'skills\win-dev-triage\scripts\workstation-triage.ps1') -OutJson $tmpJson -Quiet
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $tmpJson)) {
        Fail "workstation-triage.ps1 failed (exit=$LASTEXITCODE)"
    } else {
        $tj = ([System.IO.File]::ReadAllText($tmpJson, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
        if ($tj.schema_version -ne 1 -or @($tj.pillars).Count -ne 5 -or $tj.read_only -ne $true) {
            Fail "Invalid triage JSON output schema"
        } else {
            Pass "workstation-triage.ps1 live read-only 5-pillar scorecard OK ($($tj.elapsed_seconds)s)"
        }
    }
} finally {
    if (Test-Path -LiteralPath $tmpJson) { Remove-Item -LiteralPath $tmpJson -Force -ErrorAction SilentlyContinue }
}

Write-Output ""
if ($failures.Count -gt 0) {
    Write-Output "PLUGIN VERIFICATION FAILED ($($failures.Count) issue(s)):"
    foreach ($msg in $failures) { Write-Output "  - $msg" }
    exit 1
}
Write-Output "ALL PLUGIN VERIFICATION GATES PASSED."
exit 0
