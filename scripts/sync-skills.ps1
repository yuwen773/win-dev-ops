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
      -Check             : Verifies synced payloads match the pinned sources plus suite adaptations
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

$payloadItems = @('SKILL.md', 'scripts', 'references', 'examples', 'tests')
$skillsDir = Join-Path $repoRoot 'skills'

function Get-TreeHashMap([string]$RootDir) {
    $map = [ordered]@{}
    foreach ($p in $payloadItems) {
        $full = Join-Path $RootDir $p
        if (Test-Path -LiteralPath $full -PathType Leaf) {
            $map[$p] = (Get-FileHash -LiteralPath $full -Algorithm SHA256).Hash
        } elseif (Test-Path -LiteralPath $full -PathType Container) {
            # Use provider-relative names, including when the root was opened through an 8.3 alias.
            $files = @(Get-ChildItem -LiteralPath $full -Recurse -File -Name | Where-Object {
                $_ -notmatch '(?:^|[\\/])__pycache__[\\/]' -and [IO.Path]::GetExtension($_) -notin @('.pyc', '.pyo')
            } | Sort-Object)
            foreach ($file in $files) {
                $rel = $p + '/' + $file.Replace('\', '/')
                $map[$rel] = (Get-FileHash -LiteralPath (Join-Path $full $file) -Algorithm SHA256).Hash
            }
        }
    }
    return $map
}

function Copy-SkillPayload([string]$Source, [string]$Destination) {
    $null = New-Item -ItemType Directory -Path $Destination -Force
    Copy-Item -LiteralPath (Join-Path $Source 'SKILL.md') -Destination $Destination -Force
    foreach ($sub in ($payloadItems | Where-Object { $_ -ne 'SKILL.md' })) {
        $subSrc = Join-Path $Source $sub
        if (Test-Path -LiteralPath $subSrc) {
            $subDst = Join-Path $Destination $sub
            $null = & robocopy $subSrc $subDst /E /XD __pycache__ /XF *.pyc *.pyo /NFL /NDL /NJH /NJS
            if ($LASTEXITCODE -gt 7) { throw "robocopy failed for $subSrc (exit=$LASTEXITCODE)" }
        }
    }
}

function Protect-UpstreamPayload([string]$Payload) {
    # Normalise personal path segments and legacy banned-regex literals in the
    # upstream snapshot before applying the scrubbed suite patch, so public
    # patch files never carry personal data (audit K-D5).
    foreach ($file in Get-ChildItem -LiteralPath $Payload -Recurse -File -Include '*.ps1', '*.md', '*.json') {
        $original = [System.IO.File]::ReadAllText($file.FullName)
        $updated = $original -replace '(?i)([A-Za-z]:\\+Users\\+)(?!(?:Public|DevUser|Example)\b)[A-Za-z0-9._-]+', '${1}DevUser'
        $updated = [regex]::Replace($updated, '(?m)^(\s*\$bannedRegex = ).*', '$1''REDACTED_UPSTREAM''')
        if ($updated -cne $original) {
            $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
            $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191
            [System.IO.File]::WriteAllText($file.FullName, $updated, [System.Text.UTF8Encoding]::new($hasBom))
        }
    }
}

function Update-SuitePayload([string]$Payload, [string]$Name) {
    $patch = Join-Path $PSScriptRoot "patches/$Name.patch"
    if (Test-Path -LiteralPath $patch) {
        Protect-UpstreamPayload $Payload
        & git -c core.autocrlf=false -C $Payload apply --ignore-space-change --whitespace=nowarn $patch
        if ($LASTEXITCODE -ne 0) { throw "Failed to apply the suite patch to $Name" }
    }

    if ($Name -in @('windows-app-migrate', 'windows-env-ops', 'windows-network-ops', 'windows-perf-ops', 'windows-storage-ops')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'plan-journal.ps1') -Destination (Join-Path $Payload 'scripts/plan-journal.ps1')
    }
    if ($Name -in @('windows-perf-ops', 'windows-storage-ops')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'desktop-run.ps1') -Destination (Join-Path $Payload 'scripts/desktop-run.ps1')
    }
    $legacy = '\bpowershell(?:\.exe)?(?= -NoProfile)|(?<=Start-Process )powershell\.exe(?= -Verb RunAs)|(?<=-FilePath ")powershell\.exe(?=" -Verb RunAs)'
    foreach ($file in Get-ChildItem -LiteralPath $Payload -Recurse -File -Include '*.ps1', '*.md') {
        $original = [System.IO.File]::ReadAllText($file.FullName)
        $updated = $original -creplace $legacy, 'pwsh.exe'
        if ($updated -cne $original) {
            $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
            $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191
            [System.IO.File]::WriteAllText($file.FullName, $updated, [System.Text.UTF8Encoding]::new($hasBom))
        }
    }
}

function Compare-SkillPayload([string]$Expected, [string]$Actual) {
    $expectedMap = Get-TreeHashMap $Expected
    $actualMap = Get-TreeHashMap $Actual
    $keys = @(@($expectedMap.Keys) + @($actualMap.Keys) | Sort-Object -Unique)
    foreach ($key in $keys) {
        if (-not $expectedMap.Contains($key) -or -not $actualMap.Contains($key) -or $expectedMap[$key] -ne $actualMap[$key]) {
            $key
        }
    }
}

$tempParent = if ($Check) { (Resolve-Path -LiteralPath $env:TEMP).Path } else { $repoRoot }
$scratch = Join-Path $tempParent ('.skills-sync-' + [guid]::NewGuid().ToString('N'))
$staged = Join-Path $scratch 'new-skills'
$backup = Join-Path $repoRoot '.skills-sync-backup'
$lock = $null
$lockPath = Join-Path $repoRoot '.skills-sync.lock'
$driftCount = 0

try {
    if (-not $Check) {
        $lock = [IO.File]::Open($lockPath, 'OpenOrCreate', 'ReadWrite', 'None')
        if (Test-Path -LiteralPath $backup) {
            if (Test-Path -LiteralPath $skillsDir) { throw "Previous sync backup remains at $backup. Preserve or remove it before another replacement." }
            [IO.Directory]::Move($backup, $skillsDir)
        }
    }
    $null = New-Item -ItemType Directory -Path $scratch
    if (-not $Check) {
        Copy-SkillPayload -Source (Join-Path $skillsDir 'win-dev-triage') -Destination (Join-Path $staged 'win-dev-triage')
    }
    foreach ($spec in $manifest.specialists) {
        $name = [string]$spec.name
        $tag = [string]$spec.tag
        $commit = [string]$spec.commit
        if ($name -notmatch '^windows-[a-z-]+$' -or $commit -notmatch '^[0-9a-f]{40}$') {
            throw 'Every specialist must specify a valid name and a full commit SHA.'
        }
        if ($tag -notmatch '^v\d+\.\d+\.\d+$' -or
            $spec.repo -notmatch '^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\.git$') {
            throw 'Every specialist must specify an https GitHub repository URL and a vX.Y.Z tag.'
        }
        $dstDir = Join-Path $skillsDir $name
        if ($SourceMode -eq 'Local') {
            $srcDir = Join-Path $LocalParentDir $name
            if (-not (Test-Path -LiteralPath $srcDir)) { throw "Missing local source for $name." }
        } else {
            $srcDir = Join-Path $scratch $name
            & git -c protocol.allow=never -c protocol.https.allow=always -c core.autocrlf=false clone --depth 1 --branch $tag -- $spec.repo $srcDir 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "Failed to fetch $name at $tag." }
        }
        $head = (& git -C $srcDir rev-parse --verify HEAD 2>$null)
        $tagCommit = (& git -C $srcDir rev-parse --verify "refs/tags/$tag^{commit}" 2>$null)
        if ($head -cne $commit -or $tagCommit -cne $commit) {
            throw "$name HEAD and release tag must both match the pinned commit $commit."
        }

        $archive = Join-Path $scratch "$name.zip"
        & git -c core.autocrlf=false -C $srcDir archive --format=zip --output=$archive $commit -- @payloadItems
        if ($LASTEXITCODE -ne 0) { throw "Could not export pinned payload for $name." }
        $payload = Join-Path $scratch "payload-$name"
        Expand-Archive -LiteralPath $archive -DestinationPath $payload
        Update-SuitePayload -Payload $payload -Name $name

        $comparePath = $dstDir
        if (-not $Check) {
            $comparePath = Join-Path $staged $name
            Copy-SkillPayload -Source $payload -Destination $comparePath
        }
        $diffs = @(Compare-SkillPayload -Expected $payload -Actual $comparePath)
        if ($diffs.Count -gt 0) {
            Write-Host "[DRIFT] $name ($($diffs.Count) file(s)): $($diffs -join ', ')" -ForegroundColor Red
            $driftCount++
        } else {
            $count = (Get-TreeHashMap $payload).Count
            Write-Host "[MATCH] $name @ $tag ($commit, $count adapted payload files SHA256 verified)" -ForegroundColor Green
        }
    }
    if ($driftCount -gt 0) { throw "Sync verification failed for $driftCount specialist(s)." }

    if (-not $Check) {
        if ((Split-Path -Parent (Resolve-Path -LiteralPath $skillsDir).Path) -ne $repoRoot -or
            (Split-Path -Parent (Resolve-Path -LiteralPath $staged).Path) -ne $scratch) {
            throw 'Unexpected skill replacement paths.'
        }
        [IO.Directory]::Move($skillsDir, $backup)
        try {
            [IO.Directory]::Move($staged, $skillsDir)
        } catch {
            [IO.Directory]::Move($backup, $skillsDir)
            throw
        }
        $resolvedBackup = (Resolve-Path -LiteralPath $backup).Path
        if ($resolvedBackup -eq $backup -and (Split-Path -Parent $resolvedBackup) -eq $repoRoot) {
            Remove-Item -LiteralPath $resolvedBackup -Recurse -Force
        }
    }
} finally {
    if ($lock) { $lock.Dispose() }
    if (Test-Path -LiteralPath $scratch) {
        $resolved = (Resolve-Path -LiteralPath $scratch).Path
        if ($resolved -eq $scratch -and (Split-Path -Parent $resolved) -eq $tempParent) {
            Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
exit 0
