#requires -Version 5.1
<#
.SYNOPSIS
    Generates a clean, zero-nested-quote UAC .cmd launcher + UTF-8 BOM runner .ps1
    for any elevated PowerShell step. Disables Console QuickEdit automatically.
#>
param(
    [Parameter(Mandatory = $true)][string]$TargetScript,
    [string[]]$ScriptArguments = @(),
    [Parameter(Mandatory = $true)][string]$OutputCmdPath,
    [string]$WindowTitle = "Windows Perf Ops (Administrator)"
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'plan-journal.ps1')
. (Join-Path $PSScriptRoot 'perf-common.ps1')

if (-not (Test-Path -LiteralPath $TargetScript)) {
    throw "Target script not found: $TargetScript"
}

$outDir = Split-Path -Path $OutputCmdPath -Parent
if ($outDir -and -not (Test-Path -LiteralPath $outDir)) {
    New-Item -ItemType Directory -Path $outDir -Force | Out-Null
}

$wrapperPs1 = [System.IO.Path]::ChangeExtension($OutputCmdPath, '.runner.ps1')
$argLine = ($ScriptArguments | ForEach-Object {
    if ($_ -match '^-') { $_ } else { "`"$_`"" }
}) -join ' '

$commonPath = Join-Path $PSScriptRoot 'perf-common.ps1'
$wrapperContent = @(
    '#requires -Version 5.1',
    ('. "' + $commonPath + '"'),
    'Disable-ConsoleQuickEdit',
    '$ErrorActionPreference = "Stop"',
    '$global:LASTEXITCODE = 0',
    ('& "' + $TargetScript + '" ' + $argLine).TrimEnd(),
    'exit $LASTEXITCODE'
) -join "`r`n"

Write-Utf8Bom -Path $wrapperPs1 -Text $wrapperContent

Write-PlanElevationLauncher -CmdPath $OutputCmdPath -RunnerPath $wrapperPs1 -Title $WindowTitle

Write-Host "Created UAC launcher: $OutputCmdPath" -ForegroundColor Green
Write-Host "Wrapper script      : $wrapperPs1" -ForegroundColor Cyan
