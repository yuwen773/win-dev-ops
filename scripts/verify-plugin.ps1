#requires -Version 7.0
<#
.SYNOPSIS
    Automated local & CI verification gate for the win-dev-ops multi-runtime plugin suite.
    Validates Antigravity, OpenAI Codex, and Claude Code manifests, rules/AGENTS.md
    context budget, all 6 SKILL.md frontmatters, PowerShell 5.1 AST syntax, privacy
    hygiene, and live read-only 5-pillar workstation-triage.ps1 execution.
#>
param([switch]$RequireImageOcr, [ValidateRange(0, 5)][int]$MinMeasuredPillars = 4)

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
    @{ path = '.claude-plugin\marketplace.json'; label = 'Claude marketplace.json';         req = @('name', 'owner', 'metadata', 'plugins') },
    @{ path = 'sync-manifest.json';             label = 'Skill sync manifest';              req = @('suite', 'version', 'specialists') }
)
$changelog = Get-Content -LiteralPath (Join-Path $repoRoot 'CHANGELOG.md') -Raw
$release = [regex]::Match($changelog, '(?m)^## \[(\d+\.\d+\.\d+)\](?:\s|$)')
if (-not $release.Success) { Fail 'CHANGELOG.md has no versioned release heading' }
$releaseVersion = $release.Groups[1].Value
foreach ($m in $manifests) {
    $full = Join-Path $repoRoot $m.path
    if (-not (Test-Path -LiteralPath $full)) {
        Fail "Missing manifest: $($m.path)"
        continue
    }
    try {
        $obj = ([System.IO.File]::ReadAllText($full, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
        $missing = @($m.req | Where-Object { $null -eq $obj.$_ })
        $versions = if ($m.path -eq '.claude-plugin\marketplace.json') {
            @($obj.metadata.version) + @($obj.plugins.version)
        } else { @($obj.version) }
        if ($missing.Count -gt 0) {
            Fail "$($m.label) missing fields: $($missing -join ', ')"
        } elseif (@($versions | Where-Object { [string]::IsNullOrWhiteSpace($_) -or $_ -cne $releaseVersion }).Count -gt 0) {
            Fail "$($m.label) version must match CHANGELOG.md ($releaseVersion)"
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
    $skillRoot = Split-Path -Parent $skMd
    $markdown = Get-Content -LiteralPath $skMd -Raw
    foreach ($link in [regex]::Matches($markdown, '\]\(<?([^\s)>]+)>?(?:\s+"[^"]*")?\)')) {
        $reference = ($link.Groups[1].Value -split '[?#]', 2)[0]
        if (-not $reference -or $reference -match '^(?:[a-z][a-z0-9+.-]*:|//)') { continue }
        $target = Join-Path $skillRoot ([uri]::UnescapeDataString($reference))
        if (-not (Test-Path -LiteralPath $target)) { Fail "Missing relative link in skills/$sk/SKILL.md: $reference" }
    }
}

# 5. PowerShell AST syntax check on suite and bundled skill scripts
$psFiles = @(
    Get-ChildItem -Path (Join-Path $repoRoot 'scripts') -Filter '*.ps1' -File
    Get-ChildItem -Path (Join-Path $repoRoot 'skills') -Filter '*.ps1' -Recurse -File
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

# 6. Scan the installable package and report finding locations without values.
$privacyArgs = @((Join-Path $repoRoot 'tests/verify-release-privacy.py'), $repoRoot)
if ($RequireImageOcr) { $privacyArgs += '--require-image-ocr' }
& python @privacyArgs
if ($LASTEXITCODE -ne 0) { Fail 'Installable package privacy scan' }
else { Pass 'Installable package content scan' }

try {
    & (Join-Path $repoRoot 'tests/verify-network-log-privacy.ps1')
    Pass 'Network log credential redaction'
} catch {
    Fail "Network log redaction regression: $($_.Exception.Message)"
}

# 7. Simulated restricted shell regression test
try {
    & (Join-Path $repoRoot 'tests/verify-limited-access.ps1')
    Pass 'Limited-access triage and performance regression checks'
} catch {
    Fail "Limited-access regression: $($_.Exception.Message)"
}

# 8. Fault injection for recoverable execution.
try {
    & (Join-Path $repoRoot 'tests/verify-execution-recovery.ps1')
    Pass 'Execution failure and rollback regression checks'
} catch {
    Fail "Execution recovery regression: $($_.Exception.Message)"
}

# 8b. Structured audit -> plan generation -> Dry-Run loop and parameter guards.
try {
    & (Join-Path $repoRoot 'tests/verify-plan-from-audit.ps1')
    Pass 'Audit-to-plan generation, Dry-Run and parameter-safety checks'
} catch {
    Fail "Audit-to-plan regression: $($_.Exception.Message)"
}

try {
    & (Join-Path $repoRoot 'tests/verify-release-operation-guards.ps1')
    Pass 'Storage deletion and Network launcher guards'
} catch {
    Fail "Storage deletion or Network launcher guard: $($_.Exception.Message)"
}

# 9. Live read-only workstation-triage.ps1 smoke test
$tmpJson = Join-Path $env:TEMP ("win_dev_ops_triage_verify_{0}.json" -f $PID)
try {
    & pwsh.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot 'skills\win-dev-triage\scripts\workstation-triage.ps1') -OutJson $tmpJson -Quiet
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $tmpJson)) {
        Fail "workstation-triage.ps1 failed (exit=$LASTEXITCODE)"
    } else {
        $tj = ([System.IO.File]::ReadAllText($tmpJson, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
        $allowedStatus = @('RED', 'YELLOW', 'GREEN', 'UNKNOWN', 'SKIPPED')
        $allowedCoverage = @('measured', 'partial', 'unavailable', 'skipped')
        $pillars = @($tj.pillars)
        $badPillar = @($pillars | Where-Object {
            $allowedStatus -notcontains $_.status -or $allowedCoverage -notcontains $_.coverage -or
            ($_.status -eq 'UNKNOWN' -and $_.coverage -eq 'measured')
        })
        $measured = @($pillars | Where-Object { $_.coverage -eq 'measured' }).Count
        if ($tj.schema_version -ne 2) {
            Fail "Triage JSON schema_version is $($tj.schema_version), expected 2"
        } elseif ($pillars.Count -ne 5 -or $tj.read_only -ne $true) {
            Fail 'Invalid triage JSON output schema'
        } elseif ($badPillar.Count -gt 0) {
            Fail "Triage pillar status/coverage inconsistent: $(@($badPillar | ForEach-Object { $_.pillar }) -join ', ')"
        } elseif ($null -eq $tj.coverage_summary -or $tj.coverage_summary.total -ne 5 -or
            ($tj.coverage_summary.measured + $tj.coverage_summary.partial + $tj.coverage_summary.unavailable + $tj.coverage_summary.skipped) -ne 5) {
            Fail 'Triage coverage_summary is missing or inconsistent'
        } elseif ($measured -lt $MinMeasuredPillars) {
            Fail "Triage measured only $measured/5 pillars (minimum $MinMeasuredPillars); available checks must not be silently skipped"
        } elseif ($null -eq $tj.budget_seconds -or $tj.elapsed_seconds -gt ($tj.budget_seconds + 30)) {
            Fail "Triage elapsed $($tj.elapsed_seconds)s exceeded budget $($tj.budget_seconds)s + 30s slack"
        } else {
            Pass "workstation-triage.ps1 live read-only 5-pillar scorecard OK ($($tj.elapsed_seconds)s, coverage $measured/5 measured)"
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
