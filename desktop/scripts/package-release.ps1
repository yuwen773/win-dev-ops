#requires -Version 7.0
<#
.SYNOPSIS
    Packages Win Dev Ops Desktop into NSIS installer + Portable ZIP with bundled skills/,
    optional Authenticode & Tauri updater signing hooks, SHA256SUMS, and size gate enforcement.
#>
[CmdletBinding()]
param(
    [string]$OutDir = (Join-Path $PSScriptRoot '..\release-artifacts'),
    [switch]$RequireSigned,
    [switch]$SkipNsis,
    [switch]$Offline
)

$ErrorActionPreference = 'Stop'
$desktopRoot = Split-Path -Path $PSScriptRoot -Parent
$repoRoot = Split-Path -Path $desktopRoot -Parent
$skillsSrc = Join-Path $repoRoot 'skills'

$hasAuthenticode = $env:CERT_THUMBPRINT -match '^[0-9a-fA-F]{40}$' -and
    (Test-Path -LiteralPath "Cert:\CurrentUser\My\$env:CERT_THUMBPRINT")
$hasUpdaterKey = -not [string]::IsNullOrWhiteSpace($env:TAURI_SIGNING_PRIVATE_KEY)
$hasUpdaterPubkey = -not [string]::IsNullOrWhiteSpace($env:TAURI_UPDATER_PUBKEY)
$isSigned = $hasAuthenticode -and $hasUpdaterKey -and $hasUpdaterPubkey

if ($RequireSigned -and -not $isSigned) {
    [Console]::Error.WriteLine("BLOCKED_CREDENTIALS: Official signed release requires CERT_THUMBPRINT, TAURI_SIGNING_PRIVATE_KEY, and TAURI_UPDATER_PUBKEY.")
    exit 10
}
if ($RequireSigned -and [string]::IsNullOrWhiteSpace($env:TAURI_SIGNING_PRIVATE_KEY_PASSWORD)) {
    [Console]::Error.WriteLine("BLOCKED_CREDENTIALS: TAURI_SIGNING_PRIVATE_KEY_PASSWORD is required for the updater signing key.")
    exit 10
}

function Find-SignTool {
    $cmd = Get-Command signtool.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $kits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
    if (Test-Path -LiteralPath $kits) {
        $candidate = Get-ChildItem -LiteralPath $kits -Directory -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending |
            ForEach-Object { Join-Path $_.FullName 'x64\signtool.exe' } |
            Where-Object { Test-Path -LiteralPath $_ } |
            Select-Object -First 1
        if ($candidate) { return $candidate }
    }
    throw 'SIGNTOOL_NOT_FOUND: Install the Windows SDK signing tools to produce signed releases.'
}

function Invoke-AuthenticodeSign([string]$FilePath) {
    if (-not $hasAuthenticode) { return }
    $signTool = Find-SignTool
    & $signTool sign /fd SHA256 /sha1 $env:CERT_THUMBPRINT /tr 'http://timestamp.digicert.com' /td SHA256 $FilePath
    if ($LASTEXITCODE -ne 0) { throw "Authenticode signing failed for $FilePath" }
    $sig = Get-AuthenticodeSignature -LiteralPath $FilePath
    if ($sig.Status -ne 'Valid') { throw "Authenticode signature is not valid for $FilePath ($($sig.Status))" }
}

$previousToolchain = $env:RUSTUP_TOOLCHAIN
if ($Offline -and -not $previousToolchain) { $env:RUSTUP_TOOLCHAIN = 'stable-x86_64-pc-windows-gnu' }
$OutDir = [IO.Path]::GetFullPath($OutDir)
$config = Get-Content -LiteralPath (Join-Path $desktopRoot 'src-tauri/tauri.conf.json') -Raw | ConvertFrom-Json
$installerName = "$($config.productName)_$($config.version)_x64-setup.exe"

New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

Push-Location $desktopRoot
try {
    & npm run verify
    if ($LASTEXITCODE -ne 0) { throw "Frontend verify gate failed" }

    # Build release binary first so GNU toolchain emits WebView2Loader.dll if dynamically linked
    Push-Location (Join-Path $desktopRoot 'src-tauri')
    try {
        $hostLine = (& rustc -vV | Where-Object { $_ -like 'host: *' })
        if ($LASTEXITCODE -ne 0 -or $hostLine -notmatch '^host: x86_64-pc-windows-(gnu|msvc)$') { throw 'Expected a Windows x64 Rust toolchain.' }
        $requiresLoader = $Matches[1] -eq 'gnu'
        $cargoArgs = @('build', '--release', '--locked', '-p', 'win-dev-ops-desktop')
        if ($Offline) { $cargoArgs += '--offline' }
        & cargo @cargoArgs
        if ($LASTEXITCODE -ne 0) { throw "Cargo release build failed" }
    } finally { Pop-Location }

    $releaseDir = Join-Path $desktopRoot 'src-tauri\target\release'
    $exePath = Join-Path $releaseDir 'win-dev-ops-desktop.exe'
    $wv2Dll = Join-Path $releaseDir 'WebView2Loader.dll'
    if ($requiresLoader -and -not (Test-Path -LiteralPath $wv2Dll -PathType Leaf)) { throw 'GNU build is missing WebView2Loader.dll.' }
    $installer = Join-Path $releaseDir "bundle/nsis/$installerName"

    if ($hasAuthenticode) {
        Invoke-AuthenticodeSign $exePath
        if ($requiresLoader) { Invoke-AuthenticodeSign $wv2Dll }
    }

    if (-not $SkipNsis) {
        $tauriArgs = @('tauri', 'build', '--bundles', 'nsis')
        $bundlePatch = @{ createUpdaterArtifacts = $isSigned }
        if ($isSigned) {
            $endpoints = if ($env:TAURI_UPDATER_ENDPOINTS) {
                @($env:TAURI_UPDATER_ENDPOINTS -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            } else {
                @('https://github.com/yuwen773/win-dev-ops/releases/latest/download/latest.json')
            }
            $updaterPatch = @{ pubkey = $env:TAURI_UPDATER_PUBKEY; endpoints = $endpoints }
        }
        if ($requiresLoader) {
            $bundlePatch['resources'] = @{
                '../../skills' = 'skills'
                'target/release/WebView2Loader.dll' = 'WebView2Loader.dll'
            }
        }
        if ($bundlePatch.Count -gt 0) {
            $patchRoot = @{ bundle = $bundlePatch }
            if ($isSigned) { $patchRoot['plugins'] = @{ updater = $updaterPatch } }
            $patchJson = ($patchRoot | ConvertTo-Json -Depth 6 -Compress)
            $tauriArgs += @('--config', $patchJson)
        }
        $tauriArgs += @('--', '--locked')
        if ($Offline) { $tauriArgs += '--offline' }
        if (Test-Path -LiteralPath $installer) { Remove-Item -LiteralPath $installer -Force }
        & npx @tauriArgs
        if ($LASTEXITCODE -ne 0) { throw "Tauri NSIS build failed" }
        if ($hasAuthenticode) { Invoke-AuthenticodeSign $installer }
        & node (Join-Path $PSScriptRoot 'check-bundle-size.mjs') --installer $installer
        if ($LASTEXITCODE -ne 0) { throw "Installer gate failed for $installerName" }
    }

    if (-not (Test-Path -LiteralPath $exePath -PathType Leaf)) {
        throw "Release executable not found: $exePath"
    }

    # Build Portable ZIP with bundled skills/ (and WebView2Loader.dll when dynamically linked)
    $portableStage = Join-Path $OutDir ('.portable-stage-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $portableStage -Force | Out-Null
    Copy-Item -LiteralPath $exePath -Destination (Join-Path $portableStage 'win-dev-ops-desktop.exe') -Force
    if ($requiresLoader) {
        Copy-Item -LiteralPath $wv2Dll -Destination (Join-Path $portableStage 'WebView2Loader.dll') -Force
    }
    Copy-Item -LiteralPath $skillsSrc -Destination (Join-Path $portableStage 'skills') -Recurse -Force

    $zipPath = Join-Path $OutDir 'win-dev-ops-desktop-portable-x64.zip'
    if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
    Compress-Archive -Path (Join-Path $portableStage '*') -DestinationPath $zipPath -CompressionLevel Optimal
    $assets = @($zipPath)
    if (-not $SkipNsis) {
        $dst = Join-Path $OutDir $installerName
        Copy-Item -LiteralPath $installer -Destination $dst -Force
        $assets += $dst
        if ($isSigned) {
            $bundleRoot = Join-Path $releaseDir 'bundle'
            $sigFile = Get-ChildItem -LiteralPath $bundleRoot -Recurse -File -Filter "$installerName.sig" -ErrorAction SilentlyContinue | Select-Object -First 1
            if (-not $sigFile) {
                $sigFile = Get-ChildItem -LiteralPath $bundleRoot -Recurse -File -Filter '*.sig' -ErrorAction SilentlyContinue | Select-Object -First 1
            }
            if (-not $sigFile) { throw 'Signed release is missing the Tauri updater signature (.sig).' }
            $sigDst = Join-Path $OutDir "$installerName.sig"
            Copy-Item -LiteralPath $sigFile.FullName -Destination $sigDst -Force
            $assets += $sigDst
            $urlBase = if ($env:TAURI_UPDATER_URL_BASE) { $env:TAURI_UPDATER_URL_BASE.TrimEnd('/') } else { "https://github.com/yuwen773/win-dev-ops/releases/download/desktop-v$($config.version)" }
            $latest = [ordered]@{
                version = [string]$config.version
                notes = if ($env:TAURI_UPDATER_NOTES) { [string]$env:TAURI_UPDATER_NOTES } else { '' }
                pub_date = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
                platforms = [ordered]@{
                    'windows-x86_64' = [ordered]@{
                        signature = (Get-Content -LiteralPath $sigDst -Raw).Trim()
                        url = "$urlBase/$installerName"
                    }
                }
            }
            $latestPath = Join-Path $OutDir 'latest.json'
            [IO.File]::WriteAllText($latestPath, ($latest | ConvertTo-Json -Depth 5), [Text.UTF8Encoding]::new($false))
            $assets += $latestPath
        }
    }

    # Write SHA256SUMS.txt
    $hashes = @($assets | Sort-Object | ForEach-Object {
        $h = (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash.ToLowerInvariant()
        "$h  $([IO.Path]::GetFileName($_))"
    })
    [IO.File]::WriteAllText((Join-Path $OutDir 'SHA256SUMS.txt'), ($hashes -join "`n") + "`n", [Text.UTF8Encoding]::new($false))
    if ($isSigned) {
        Write-Output "Packaged signed release artifacts with Authenticode + Tauri updater signature in $OutDir"
    } else {
        Write-Output "Packaged unsigned preview artifacts in $OutDir"
    }
} finally {
    if ($portableStage -and (Test-Path -LiteralPath $portableStage)) {
        $stageItem = Get-Item -LiteralPath $portableStage -Force
        if ($stageItem.Parent.FullName -eq $OutDir.TrimEnd('\') -and -not ($stageItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            Remove-Item -LiteralPath $stageItem.FullName -Recurse -Force
        }
    }
    Pop-Location
    $env:RUSTUP_TOOLCHAIN = $previousToolchain
}
