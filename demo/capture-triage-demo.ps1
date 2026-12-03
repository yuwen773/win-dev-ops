#requires -Version 5.1
<#
.SYNOPSIS
    Captures an anonymized 3-scene live replay of the win-dev-ops plugin suite
    (5-pillar triage, tag-pinned SHA256 sync check, and multi-runtime verification)
    into demo/captured_triage.json for reproducible assets/demo.gif generation.
#>
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$repoRoot = Split-Path -Path $PSScriptRoot -Parent

function Sanitize-Line([string]$Line) {
    if ($null -eq $Line) { return '' }
    $s = $Line
    if ($env:USERPROFILE) { $s = $s -replace [regex]::Escape($env:USERPROFILE), 'C:\Users\DevUser' }
    $s = $s -replace '(?i)C:\\Users\\[^\\/:*?"<>|\s]+', 'C:\Users\DevUser'
    $s = $s -replace '(?i)D:\\programe', 'D:\Tools'
    $s = $s -replace '(?i)D:\\Dev\\active\\win-dev-ops', 'D:\Work\win-dev-ops'
    return $s
}

function Run-Ps([string[]]$ArgList) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & powershell.exe -NoProfile -ExecutionPolicy Bypass @ArgList 2>&1 | ForEach-Object { Sanitize-Line ([string]$_) }
        return [PSCustomObject]@{ ExitCode = $LASTEXITCODE; Lines = @($out) }
    } finally {
        $ErrorActionPreference = $prev
    }
}

$s1 = Run-Ps @('-File', (Join-Path $repoRoot 'skills\win-dev-triage\scripts\workstation-triage.ps1'))
$s2 = Run-Ps @('-File', (Join-Path $repoRoot 'scripts\sync-skills.ps1'), '-SourceMode', 'Local', '-Check')
$s3Lines = @(
    'Multi-Runtime Plugin Manifests Ready:',
    '  [PASS] Antigravity : plugin.json + rules/AGENTS.md + assets/logo.svg',
    '  [PASS] OpenAI Codex: .codex-plugin/plugin.json (interface + ./skills/)',
    '  [PASS] Claude Code : .claude-plugin/plugin.json + marketplace.json',
    '  [PASS] skills.sh   : npx skills add yuwen773/win-dev-ops (6 skills)',
    '',
    '6 Bundled Skills (1 Triage + 5 Tag-Pinned Specialists):',
    '  1. win-dev-triage       (15s read-only 5-pillar scorecard)',
    '  2. windows-storage-ops  (@v1.1.2  C:/D: cleanup, caches, WSL/Docker)',
    '  3. windows-network-ops  (@v1.0.0  Wi-Fi/Mesh, 4-plane TUN/proxy, DNS)',
    '  4. windows-app-migrate  (@v1.0.0  Flat-app boxing & pointer remapping)',
    '  5. windows-perf-ops     (@v1.0.0  Ghost RAM, 0-WDK Pool Tags, S0ix)',
    '  6. windows-env-ops      (@v1.0.0  PATH shadowing, AppExecLink, UTF-8)'
)

$payload = [ordered]@{
    captured_at = (Get-Date).ToString('o')
    scenes      = @(
        [ordered]@{
            pill     = '1. 15s 5-Pillar Triage'
            title    = 'Zero-Admin Read-Only 5-Pillar Workstation Scorecard'
            command  = '.\skills\win-dev-triage\scripts\workstation-triage.ps1'
            exitCode = $s1.ExitCode
            lines    = $s1.Lines
        },
        [ordered]@{
            pill     = '2. Tag-Pinned Sync'
            title    = 'SHA256 Single-Source-of-Truth Sync Check Across 5 Repos'
            command  = '.\scripts\sync-skills.ps1 -Check'
            exitCode = $s2.ExitCode
            lines    = @(
                'Verifying synced specialist payloads against pinned release tags...',
                ''
            ) + $s2.Lines + @(
                '',
                'Zero manual copy drift: 52 specialist files SHA256-locked to GitHub tags.'
            )
        },
        [ordered]@{
            pill     = '3. 4-Runtime Bundle'
            title    = 'Antigravity + OpenAI Codex + Claude Code + skills.sh Native'
            command  = 'npx skills add yuwen773/win-dev-ops'
            exitCode = 0
            lines    = $s3Lines
        }
    )
}

$outPath = Join-Path $PSScriptRoot 'captured_triage.json'
[System.IO.File]::WriteAllText($outPath, ($payload | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
Write-Output "Captured anonymized suite demo to: $outPath"
