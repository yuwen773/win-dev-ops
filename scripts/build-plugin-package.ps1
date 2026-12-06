#requires -Version 7.0
param(
    [Parameter(Mandatory)][string]$OutputDirectory,
    [switch]$LocalTest
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$destination = [IO.Path]::GetFullPath($OutputDirectory)
if (Test-Path -LiteralPath $destination) { throw 'Package destination already exists.' }
$parent = (Resolve-Path -LiteralPath (Split-Path -Parent $destination)).Path
$stage = Join-Path $parent ('.win-dev-ops-package-' + [guid]::NewGuid().ToString('N'))
$names = @('.claude-plugin', '.codex-plugin', 'assets', 'rules', 'skills',
    'plugin.json', 'README.md', 'README.en.md', 'CHANGELOG.md', 'LICENSE', 'sync-manifest.json')

try {
    $null = New-Item -ItemType Directory -Path $stage
    foreach ($name in $names) {
        $source = Join-Path $repo $name
        $item = Get-Item -LiteralPath $source -Force
        $entries = @($item)
        if ($item.PSIsContainer) { $entries += @(Get-ChildItem -LiteralPath $source -Recurse -Force) }
        if (@($entries | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint }).Count -gt 0) {
            throw "Package contains a reparse point under $name."
        }
        Copy-Item -LiteralPath $source -Destination $stage -Recurse
    }
    $privacy = @((Join-Path $repo 'tests/verify-release-privacy.py'), $stage)
    if (-not $LocalTest) { $privacy += '--require-image-ocr' }
    & python @privacy
    if ($LASTEXITCODE -ne 0) { throw 'Package privacy verification failed.' }
    if ((Resolve-Path -LiteralPath $stage).Path -ne $stage -or (Split-Path -Parent $destination) -ne $parent) {
        throw 'Unexpected package staging paths.'
    }
    [IO.Directory]::Move($stage, $destination)
    Write-Output "Package staged at $destination"
} finally {
    if ((Test-Path -LiteralPath $stage) -and (Resolve-Path -LiteralPath $stage).Path -eq $stage -and
        (Split-Path -Parent $stage) -eq $parent) {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
}
