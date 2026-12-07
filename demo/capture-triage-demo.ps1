#requires -Version 5.1
<#
.SYNOPSIS
    Captures an anonymized 3-scene live replay of the win-dev-ops plugin suite
    (5-pillar triage, tag-pinned SHA256 sync check, and multi-runtime verification)
    into a temporary file for local review. The checked-in demo uses synthetic data.
#>
param(
    [ValidateSet('Local', 'Remote')][string]$SourceMode = 'Local',
    [string]$OutputPath = (Join-Path $env:TEMP "win-dev-ops-captured-triage-$PID.json")
)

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
    $s = $s -replace '(?i)\b(?:DNS|WinINET)=[^|]+' , '<redacted network setting> '
    return $s
}

function Run-Ps([string[]]$ArgList) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & pwsh.exe -NoProfile -ExecutionPolicy Bypass @ArgList 2>&1 | ForEach-Object { Sanitize-Line ([string]$_) }
        return [PSCustomObject]@{ ExitCode = $LASTEXITCODE; Lines = @($out) }
    } finally {
        $ErrorActionPreference = $prev
    }
}

$s1 = Run-Ps @('-File', (Join-Path $repoRoot 'skills\win-dev-triage\scripts\workstation-triage.ps1'))
$s2 = Run-Ps @('-File', (Join-Path $repoRoot 'scripts\sync-skills.ps1'), '-SourceMode', $SourceMode, '-Check')
$s3 = Run-Ps @('-File', (Join-Path $repoRoot 'scripts/verify-plugin.ps1'))
$payload = [ordered]@{
    captured_at = (Get-Date).ToString('o')
    scenes      = @(
        [ordered]@{
            pill     = '1. 5-Pillar Triage'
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
            lines    = $s2.Lines
        },
        [ordered]@{
            pill     = '3. Live verification'
            title    = 'Package, syntax, and rollback verification'
            command  = './scripts/verify-plugin.ps1'
            exitCode = $s3.ExitCode
            lines    = $s3.Lines
        }
    )
}

[System.IO.File]::WriteAllText([IO.Path]::GetFullPath($OutputPath), ($payload | ConvertTo-Json -Depth 6), [Text.UTF8Encoding]::new($false))
Write-Output "Captured anonymized suite demo to: $OutputPath"

$failed = @(@($s1, $s2, $s3) | Where-Object ExitCode -ne 0)
if ($failed.Count -gt 0) { exit 1 }
