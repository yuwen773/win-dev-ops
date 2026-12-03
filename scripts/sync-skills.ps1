#requires -Version 5.1
<#
.SYNOPSIS
    Tag-pinned synchronization & drift check for the 5 canonical Windows Ops
    specialist repos into win-dev-ops/skills/<name>.
.DESCRIPTION
    Keeps the 5 standalone GitHub repositories as the single source of truth.
    Supports:
      -SourceMode Local  : Syncs from local sibling repos (default: parent dir of win-dev-ops)
      -SourceMode Remote : Shallow-clones exact pinned tags from GitHub
      -Check             : Verifies synced skills/<name>/SKILL.md + scripts match source SHA256
#>
param(
    [ValidateSet('Local', 'Remote')][string]$SourceMode = 'Local',
    [string]$LocalParentDir,
    [switch]$Check
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$repoRoot = Split-Path -Path $PSScriptRoot -Parent
$manifestPath = Join-Path $repoRoot 'sync-manifest.json'
$manifest = ([System.IO.File]::ReadAllText($manifestPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)

if (-not $LocalParentDir) {
    $LocalParentDir = Split-Path -Path $repoRoot -Parent
}

$payloadItems = @('SKILL.md', 'scripts', 'references')
$skillsDir = Join-Path $repoRoot 'skills'
if (-not (Test-Path -LiteralPath $skillsDir)) {
    $null = New-Item -ItemType Directory -Path $skillsDir -Force
}

function Get-TreeHashMap([string]$RootDir) {
    $map = [ordered]@{}
    foreach ($p in $payloadItems) {
        $full = Join-Path $RootDir $p
        if (Test-Path -LiteralPath $full -PathType Leaf) {
            $map[$p] = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash
        } elseif (Test-Path -LiteralPath $full -PathType Container) {
            $files = @(Get-ChildItem -LiteralPath $full -Recurse -File | Where-Object {
                $_.FullName -notmatch '\\__pycache__\\' -and $_.Extension -notin @('.pyc', '.pyo')
            } | Sort-Object FullName)
            foreach ($f in $files) {
                $rel = $f.FullName.Substring($RootDir.Length + 1).Replace('\', '/')
                $map[$rel] = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash
            }
        }
    }
    return $map
}

$tmpCloneRoot = $null
$driftCount = 0

try {
    if ($SourceMode -eq 'Remote') {
        $tmpCloneRoot = Join-Path $env:TEMP ("win_dev_ops_sync_{0}" -f $PID)
        $null = New-Item -ItemType Directory -Path $tmpCloneRoot -Force
    }

    foreach ($spec in $manifest.specialists) {
        $name = [string]$spec.name
        $tag = [string]$spec.tag
        $dstDir = Join-Path $skillsDir $name

        $srcDir = $null
        if ($SourceMode -eq 'Local') {
            $srcDir = Join-Path $LocalParentDir $name
            if (-not (Test-Path -LiteralPath $srcDir)) {
                throw "Local source repo not found: $srcDir (use -SourceMode Remote to fetch from GitHub)"
            }
            $actualTag = (& git -C $srcDir describe --tags --exact-match 2>$null)
            if ($actualTag -ne $tag) {
                Write-Warning "$name local HEAD tag is '$actualTag' (manifest pins '$tag')"
            }
        } else {
            $srcDir = Join-Path $tmpCloneRoot $name
            & git clone --depth 1 --branch $tag $spec.repo $srcDir 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "Failed to clone $($spec.repo) at tag $tag" }
        }

        if ($Check) {
            if (-not (Test-Path -LiteralPath $dstDir)) {
                Write-Host "[DRIFT] Missing synced directory: skills/$name" -ForegroundColor Red
                $driftCount++
                continue
            }
            $srcMap = Get-TreeHashMap $srcDir
            $dstMap = Get-TreeHashMap $dstDir
            $allKeys = @((@($srcMap.Keys) + @($dstMap.Keys)) | Select-Object -Unique | Sort-Object)
            $diffs = @()
            foreach ($k in $allKeys) {
                if (-not $srcMap.Contains($k) -or -not $dstMap.Contains($k) -or $srcMap[$k] -ne $dstMap[$k]) {
                    $diffs += $k
                }
            }
            if ($diffs.Count -gt 0) {
                Write-Host "[DRIFT] $name ($($diffs.Count) file(s)): $($diffs -join ', ')" -ForegroundColor Red
                $driftCount++
            } else {
                Write-Host "[MATCH] $name @ $tag ($($srcMap.Count) payload files SHA256 verified)" -ForegroundColor Green
            }
            continue
        }

        if (Test-Path -LiteralPath $dstDir) {
            Remove-Item -LiteralPath $dstDir -Recurse -Force
        }
        $null = New-Item -ItemType Directory -Path $dstDir -Force

        Copy-Item -LiteralPath (Join-Path $srcDir 'SKILL.md') -Destination (Join-Path $dstDir 'SKILL.md') -Force
        foreach ($sub in @('scripts', 'references')) {
            $subSrc = Join-Path $srcDir $sub
            if (Test-Path -LiteralPath $subSrc) {
                $subDst = Join-Path $dstDir $sub
                $null = New-Item -ItemType Directory -Path $subDst -Force
                $null = & robocopy $subSrc $subDst /E /XD __pycache__ /XF *.pyc *.pyo /NFL /NDL /NJH /NJS
                if ($LASTEXITCODE -gt 7) { throw "robocopy failed for $name/$sub (exit=$LASTEXITCODE)" }
            }
        }

        $syncedCount = (Get-TreeHashMap $dstDir).Count
        Write-Host "[SYNCED] $name @ $tag -> skills/$name ($syncedCount files)" -ForegroundColor Green
    }

    if ($Check -and $driftCount -gt 0) {
        Write-Error "Sync drift detected in $driftCount specialist(s). Run scripts/sync-skills.ps1 to update."
        exit 1
    }
} finally {
    if ($tmpCloneRoot -and (Test-Path -LiteralPath $tmpCloneRoot)) {
        Remove-Item -LiteralPath $tmpCloneRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
