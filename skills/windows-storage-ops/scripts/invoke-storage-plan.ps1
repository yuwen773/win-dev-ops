#requires -Version 5.1
<#
.SYNOPSIS
    Plan-driven, logged, authorization-gated Windows cleanup & migration executor.
    - Defaults to Dry-Run preview (zero modifications).
    - Requires BOTH -Execute and -ConfirmedByUser to mutate disk/env state.
    - Records full Start-Transcript log + JSON summary + auto-generated undo_<ts>.ps1 rollback script.
    - Uses safe-fs.ps1 atomic primitives and rstrtmgr.dll lock diagnostics on any access failure.
#>
[CmdletBinding(DefaultParameterSetName = 'Legacy')]
param(
    [Parameter(Mandatory, Position = 0, ParameterSetName = 'Legacy')]
    [Parameter(Mandatory, ParameterSetName = 'Preview')][string]$PlanPath,
    [Parameter(Mandatory, ParameterSetName = 'Apply')][string]$PreviewId,
    [Parameter(ParameterSetName = 'Apply')][string]$PlanSha256,
    [Parameter(Mandatory, ParameterSetName = 'Preview')]
    [Parameter(Mandatory, ParameterSetName = 'Apply')][string]$OutJson,
    [switch]$Execute,
    [switch]$ConfirmedByUser,
    [switch]$ConfirmPermanentDeletion,
    [string]$LogDir = (Join-Path $env:LOCALAPPDATA "windows-storage-ops\logs")
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot "safe-fs.ps1")
. (Join-Path $PSScriptRoot "plan-journal.ps1")
if ($PSCmdlet.ParameterSetName -ne 'Legacy') {
    . (Join-Path $PSScriptRoot 'storage-contract.ps1')
    if ($PSCmdlet.ParameterSetName -eq 'Preview') {
        exit (Invoke-StoragePreview -PlanPath $PlanPath -LogDir $LogDir -OutJson $OutJson -Execute:$Execute)
    }
    exit (Invoke-StorageApprovedPlan -PreviewId $PreviewId -PlanSha256 $PlanSha256 -LogDir $LogDir -OutJson $OutJson `
        -Execute:$Execute -ConfirmedByUser:$ConfirmedByUser -ConfirmPermanentDeletion:$ConfirmPermanentDeletion)
}
Disable-ConsoleQuickEdit

function ConvertTo-PsLiteral {
    param([AllowNull()][string]$Text)
    if ($null -eq $Text) { return '$null' }
    return "'" + ($Text -replace "'", "''") + "'"
}

if (-not (Test-Path -LiteralPath $PlanPath)) {
    throw "Plan JSON file not found: $PlanPath"
}

$plan = [System.IO.File]::ReadAllText($PlanPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
$actions = @($plan.actions)
if ($actions.Count -eq 0) {
    Write-Host "Plan contains 0 actions. Nothing to do." -ForegroundColor Yellow
    exit 0
}

# Hard Authorization Gate
$isRealRun = ($Execute.IsPresent -and $ConfirmedByUser.IsPresent)
if ($Execute.IsPresent -and -not $ConfirmedByUser.IsPresent) {
    [Console]::Error.WriteLine("AUTHORIZATION GATE BLOCKED: -Execute requires explicit -ConfirmedByUser.")
    exit 2
}
if ($isRealRun -and -not $ConfirmPermanentDeletion -and
    @($actions | Where-Object { $_.disposition -eq 'permanent' }).Count -gt 0) {
    [Console]::Error.WriteLine('Permanent deletion requires -ConfirmPermanentDeletion. No plan actions were executed.')
    exit 2
}

foreach ($action in $actions) {
    if ($action.type -in @('remove_longpath_dir', 'clean_cache_best_effort', 'remove_file')) {
        $action.path = Assert-StorageDeletionPath ([string]$action.path)
    }
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$ts = '{0}_{1}' -f (Get-Date -Format 'yyyyMMdd_HHmmss'), [guid]::NewGuid().ToString('N').Substring(0, 8)
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null

$logFile    = Join-Path $LogDir "run_${ts}.log"
$resultFile = Join-Path $LogDir "result_${ts}.json"
$undoFile   = Join-Path $LogDir "undo_${ts}.ps1"

$modeLabel = if ($isRealRun) { "EXECUTE (AUTHORIZED)" } else { "DRY-RUN PREVIEW (NO CHANGES)" }
Start-Transcript -Path $logFile -Force | Out-Null

$undoHeader = @(
    '#requires -Version 7.0'
    '$ErrorActionPreference = "Stop"'
    ". $(ConvertTo-PsLiteral (Join-Path $PSScriptRoot 'safe-fs.ps1'))"
    '# Permanent deletions, when separately authorized, are not included.'
)
$undoSteps = [System.Collections.Generic.List[string]]::new()
function Protect-StorageStep([string]$Undo) {
    $undoSteps.Add($Undo)
    Save-PlanUndo -Path $undoFile -Header $undoHeader -Steps $undoSteps.ToArray()
    Write-PlanStepStatus -Directory $stepLogDir -Index $idx -Type $type -Status 'PREPARED'
}

function Get-QuarantinePath([string]$Path) {
    $parent = [IO.Path]::GetDirectoryName($Path)
    if (-not $parent) { throw 'A drive root cannot be quarantined or deleted.' }
    return Join-Path $parent ('.win-dev-ops-quarantine-' + [guid]::NewGuid().ToString('N'))
}

function Get-FixedDriveFreeMap {
    $map = [ordered]@{}
    Get-Volume -ErrorAction SilentlyContinue |
        Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' -and $_.Size -gt 1GB } |
        Sort-Object DriveLetter | ForEach-Object {
            $map[[string]$_.DriveLetter] = [math]::Round($_.SizeRemaining / 1GB, 3)
        }
    return $map
}

try {
    Write-Host "================ STORAGE PLAN EXECUTOR : $modeLabel ================" -ForegroundColor Cyan
    Write-Host "Plan     : $($plan.name) ($PlanPath)"
    Write-Host "Actions  : $($actions.Count)"
    Write-Host "IS_ADMIN : $isAdmin"
    Write-Host "Log File : $logFile"

    $beforeFree = Get-FixedDriveFreeMap
    $results = @()
    $idx = 0
    $stepLogDir = Join-Path $LogDir "steps_$ts"
    if ($isRealRun) { $null = New-Item -ItemType Directory -Path $stepLogDir }

    foreach ($act in $actions) {
        $idx++
        $type = [string]$act.type
        $desc = if ($act.description) { [string]$act.description } else { $type }
        Write-Host "`n[$idx/$($actions.Count)] [$type] $desc" -ForegroundColor Yellow

        if (-not $isRealRun) {
            # Dry-run validation
            $previewDetail = ""
            $disposition = if ($act.disposition -eq 'permanent') { 'IRREVERSIBLE PERMANENT DELETE (separate confirmation required)' } else { 'RECOVERABLE QUARANTINE' }
            switch ($type) {
                'move_dir_atomic'       { $previewDetail = "$($act.source) -> $($act.destination) (SrcExists=$(Test-Path -LiteralPath $act.source), DstExists=$(Test-Path -LiteralPath $act.destination))" }
                'move_dir_cross_volume' { $previewDetail = "$($act.source) -> $($act.destination) (SrcExists=$(Test-Path -LiteralPath $act.source))" }
                'remove_longpath_dir'   { $previewDetail = "$disposition directory $($act.path) (Exists=$(Test-Path -LiteralPath $act.path))" }
                'clean_cache_best_effort' { $previewDetail = "$disposition cache $($act.path) (Exists=$(Test-Path -LiteralPath $act.path))" }
                'remove_file'           { $previewDetail = "$disposition file $($act.path) (Exists=$(Test-Path -LiteralPath $act.path))" }
                'set_env_var'           { $previewDetail = "ENV [$($act.scope)] $($act.name) = '$($act.value)'" }
                'update_path_replace'   { $previewDetail = "PATH [$($act.scope)] replace '$($act.oldPattern)' -> '$($act.newValue)'" }
                'update_text_replace'   { $previewDetail = "CONFIG $($act.path): '$($act.find)' -> '$($act.replace)' (Exists=$(Test-Path -LiteralPath $act.path))" }
                'repair_git_worktrees'  { $previewDetail = "GIT REPAIR $($act.repo) ($((@($act.worktrees)).Count) worktree(s))" }
                default                 { $previewDetail = "UNKNOWN action type: $type" }
            }
            Write-Host "  [DRY-RUN] $previewDetail" -ForegroundColor Gray
            $results += [PSCustomObject]@{ Index = $idx; Type = $type; Status = 'DRY_RUN'; Detail = $previewDetail }
            continue
        }

        # Real Authorized Execution
        $status = 'OK'; $detail = ''
        try {
            switch ($type) {
                'move_dir_atomic' {
                    if (-not (Test-Path -LiteralPath $act.source -PathType Container) -or (Test-Path -LiteralPath $act.destination)) {
                        throw 'Atomic move requires an existing source directory and an unused destination.'
                    }
                    $src = ConvertTo-PsLiteral $act.source
                    $dst = ConvertTo-PsLiteral $act.destination
                    Protect-StorageStep "if (Test-Path -LiteralPath $dst) { `$r = Move-DirAtomic -Source $dst -Destination $src; if (-not `$r.Ok) { throw `$r.Message } }"
                    $parent = Split-Path -Path $act.destination -Parent
                    if ($parent -and -not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
                    $r = Move-DirAtomic -Source $act.source -Destination $act.destination
                    if ($r.Ok) {
                        $detail = $r.Message
                    } else {
                        $status = 'FAILED'
                        $sampleFiles = @(Get-ChildItem -LiteralPath $act.source -Recurse -Depth 2 -File -Force -ErrorAction SilentlyContinue | Select-Object -First 80 -ExpandProperty FullName)
                        $lockers = @(Find-FileLockers -FilePaths $sampleFiles)
                        $lockHint = if ($lockers.Count -gt 0) { " | Lockers: $($lockers -join ', ')" } else { "" }
                        $detail = "$($r.Status): $($r.Message)$lockHint"
                    }
                }
                'move_dir_cross_volume' {
                    if (-not (Test-Path -LiteralPath $act.source -PathType Container) -or (Test-Path -LiteralPath $act.destination)) {
                        throw 'Cross-volume move requires an existing source directory and an unused destination.'
                    }
                    $sourcePath = [IO.Path]::GetFullPath($act.source).TrimEnd('\')
                    $destinationPath = [IO.Path]::GetFullPath($act.destination).TrimEnd('\')
                    $sourceHold = Get-QuarantinePath $sourcePath
                    $copyStage = Get-QuarantinePath $destinationPath
                    $destinationHold = Get-QuarantinePath $destinationPath
                    $src = ConvertTo-PsLiteral $sourcePath
                    $hold = ConvertTo-PsLiteral $sourceHold
                    $dst = ConvertTo-PsLiteral $destinationPath
                    $dstHold = ConvertTo-PsLiteral $destinationHold
                    $ownerMarker = ".win-dev-ops-move-$ts-$idx"
                    $resultMarker = ConvertTo-PsLiteral (Join-Path $destinationPath $ownerMarker)
                    Protect-StorageStep "if (Test-Path -LiteralPath $hold) { [IO.Directory]::Move($hold, $src) }; if (Test-Path -LiteralPath $resultMarker) { [IO.Directory]::Move($dst, $dstHold) }"
                    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $destinationPath) -Force
                    robocopy $sourcePath $copyStage /E /XJ /R:1 /W:1 /MT:8 /NFL /NDL /NJH /NJS /NP | Out-Null
                    $rc = $LASTEXITCODE
                    if ($rc -ge 8) { throw "robocopy failed (exit=$rc); partial copy left in $copyStage" }
                    Write-AtomicPlanText -Path (Join-Path $copyStage $ownerMarker) -Text $ts
                    [IO.Directory]::Move($sourcePath, $sourceHold)
                    [IO.Directory]::Move($copyStage, $destinationPath)
                    $detail = "Copied to $destinationPath; original retained at $sourceHold"
                }
                { $_ -in 'remove_longpath_dir', 'clean_cache_best_effort', 'remove_file' } {
                    $act.path = Assert-StorageDeletionPath $act.path
                    if (-not (Test-Path -LiteralPath $act.path)) {
                        $status = 'SKIPPED'; $detail = "Already absent: $($act.path)"
                        break
                    }
                    $item = Get-Item -LiteralPath $act.path -Force
                    if ($item.PSIsContainer -ne ($type -ne 'remove_file')) { throw 'Target type does not match the plan action.' }
                    $sourcePath = $item.FullName
                    $hold = Get-QuarantinePath $sourcePath
                    if ($act.disposition -eq 'permanent') {
                        Write-PlanStepStatus -Directory $stepLogDir -Index $idx -Type $type -Status 'IRREVERSIBLE_STARTED'
                        if ($type -eq 'clean_cache_best_effort') {
                            $sweep = Remove-FilesBestEffort -Directory $sourcePath
                            $status = 'IRREVERSIBLE'
                            $detail = "Permanently swept $sourcePath (Deleted=$($sweep.Deleted), LockedSkipped=$($sweep.Locked))"
                            break
                        }
                        if ($item.PSIsContainer) {
                            if (-not (Remove-LongPathDir -Path $sourcePath)) { throw 'Permanent directory deletion was incomplete.' }
                        } else {
                            Remove-Item -LiteralPath $sourcePath -Force
                        }
                        $status = 'IRREVERSIBLE'
                        $detail = "Permanently deleted $sourcePath (no rollback)"
                        break
                    }
                    $src = ConvertTo-PsLiteral $sourcePath
                    $dst = ConvertTo-PsLiteral $hold
                    $ioType = if ($item.PSIsContainer) { '[IO.Directory]' } else { '[IO.File]' }
                    $removeEmptyCache = if ($type -eq 'clean_cache_best_effort') {
                        "if ([IO.Directory]::Exists($src)) { [IO.Directory]::Delete($src, `$false) }; "
                    } else { '' }
                    Protect-StorageStep "if (Test-Path -LiteralPath $dst) { $removeEmptyCache$($ioType)::Move($dst, $src) }"
                    try {
                        if ($item.PSIsContainer) { [IO.Directory]::Move($sourcePath, $hold) } else { [IO.File]::Move($sourcePath, $hold) }
                    } catch {
                        if ($type -eq 'clean_cache_best_effort') {
                            throw "Quarantine move failed for active cache '$sourcePath' ($($_.Exception.Message)). For live-locked caches such as AppData\Local\Temp, use `"disposition`": `"permanent`" with -ConfirmPermanentDeletion to sweep unlocked files while skipping active locks."
                        }
                        throw
                    }
                    if ($type -eq 'clean_cache_best_effort') {
                        $null = [IO.Directory]::CreateDirectory($sourcePath)
                    }
                    $detail = "Quarantined to $hold"
                }
                'set_env_var' {
                    $scope = if ($act.scope) { [string]$act.scope } else { 'User' }
                    if ($scope -eq 'Machine' -and -not $isAdmin) { throw "Machine env var requires Administrator privileges." }
                    $prev = [Environment]::GetEnvironmentVariable($act.name, $scope)
                    $prevEsc = ConvertTo-PsLiteral $prev
                    Protect-StorageStep "Set-EnvVarIdempotent -Name $(ConvertTo-PsLiteral $act.name) -Value $prevEsc -Scope $(ConvertTo-PsLiteral $scope)"
                    $r = Set-EnvVarIdempotent -Name $act.name -Value $act.value -Scope $scope
                    $detail = "Scope=$scope Changed=$($r.Changed)"
                }
                'update_path_replace' {
                    $scope = if ($act.scope) { [string]$act.scope } else { 'User' }
                    if ($scope -eq 'Machine' -and -not $isAdmin) { throw "Machine PATH update requires Administrator privileges." }
                    $raw = [Environment]::GetEnvironmentVariable('Path', $scope)
                    $bakFile = Join-Path $LogDir "path_backup_${scope}_${ts}_$idx.txt"
                    [System.IO.File]::WriteAllText($bakFile, [string]$raw, (New-Object System.Text.UTF8Encoding($false)))
                    $parts = @($raw -split ';' | Where-Object { $_ -and $_.Trim() -ne '' })
                    $newParts = New-Object System.Collections.Generic.List[string]
                    $seen = @{}
                    foreach ($p in $parts) {
                        $entry = $p
                        if ($act.oldPattern -and $entry -match $act.oldPattern) {
                            if ($act.newValue) { $entry = [string]$act.newValue } else { continue }
                        }
                        $norm = $entry.Trim().TrimEnd('\').ToLower()
                        if (-not $seen.ContainsKey($norm)) { $newParts.Add($entry); $seen[$norm] = $true }
                    }
                    if ($act.newValue) {
                        $normNew = ([string]$act.newValue).Trim().TrimEnd('\').ToLower()
                        if (-not $seen.ContainsKey($normNew)) { $newParts.Add([string]$act.newValue) }
                    }
                    $joined = $newParts -join ';'
                    if ($joined -ne $raw) {
                        Protect-StorageStep "[Environment]::SetEnvironmentVariable('Path', [System.IO.File]::ReadAllText($(ConvertTo-PsLiteral $bakFile), [System.Text.Encoding]::UTF8), $(ConvertTo-PsLiteral $scope))"
                        [Environment]::SetEnvironmentVariable('Path', $joined, $scope)
                        Sync-ProcessEnv
                        $detail = "Updated $scope PATH (backup: $bakFile)"
                    } else {
                        $detail = "No change needed in $scope PATH"
                    }
                }
                'update_text_replace' {
                    if (-not (Test-Path -LiteralPath $act.path)) { throw "Config file not found: $($act.path)" }
                    $bak = "$($act.path).bak_${ts}_$idx"
                    Copy-Item -LiteralPath $act.path -Destination $bak -Force
                    $origBytes = [System.IO.File]::ReadAllBytes($act.path)
                    $hasBom = ($origBytes.Length -ge 3 -and $origBytes[0] -eq 0xEF -and $origBytes[1] -eq 0xBB -and $origBytes[2] -eq 0xBF)
                    $raw = [System.IO.File]::ReadAllText($act.path, [System.Text.Encoding]::UTF8)
                    $updated = $raw.Replace([string]$act.find, [string]$act.replace)
                    Protect-StorageStep "Copy-Item -LiteralPath $(ConvertTo-PsLiteral $bak) -Destination $(ConvertTo-PsLiteral $act.path) -Force"
                    [System.IO.File]::WriteAllText($act.path, $updated, (New-Object System.Text.UTF8Encoding($hasBom)))
                    $detail = "Updated $($act.path) (backup: $bak)"
                }
                'repair_git_worktrees' {
                    throw 'Git worktree repair is preview-only in this executor until its pointer changes can be rolled back.'
                }
                default {
                    $status = 'FAILED'; $detail = "Unsupported action type: $type"
                }
            }
        } catch {
            $status = 'FAILED'
            $detail = $_.Exception.Message
        }

        $color = if ($status -eq 'OK') { 'Green' } elseif ($status -eq 'SKIPPED' -or $status -eq 'WARN') { 'Yellow' } else { 'Red' }
        Write-Host "  [$status] $detail" -ForegroundColor $color
        $results += [PSCustomObject]@{ Index = $idx; Type = $type; Status = $status; Detail = $detail }
        Write-PlanStepStatus -Directory $stepLogDir -Index $idx -Type $type -Status $status
    }

    $afterFree = Get-FixedDriveFreeMap
    $deltas = [ordered]@{}
    foreach ($dl in $beforeFree.Keys) {
        if ($afterFree.Contains($dl)) {
            $deltas[$dl] = [math]::Round($afterFree[$dl] - $beforeFree[$dl], 3)
        }
    }

    $failed = @($results | Where-Object Status -eq 'FAILED').Count
    $completed = @($results | Where-Object Status -in @('OK', 'IRREVERSIBLE')).Count
    $overallStatus = if (-not $isRealRun) { 'DRY_RUN' } elseif ($failed -eq 0) { 'SUCCESS' } elseif ($completed -gt 0) { 'PARTIAL_FAILURE' } else { 'FAILED' }

    $summary = [PSCustomObject]@{
        Timestamp   = $ts
        Mode        = $modeLabel
        PlanName    = $plan.name
        Status      = $overallStatus
        LogFile     = $logFile
        UndoScript  = $(if ($isRealRun -and (Test-Path -LiteralPath $undoFile)) { $undoFile } else { $null })
        BeforeFreeGB = $beforeFree
        AfterFreeGB  = $afterFree
        DeltaGB      = $deltas
        Results      = $results
    }
    [System.IO.File]::WriteAllText($resultFile, ($summary | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding($false)))

    Write-Host "`n================ SUMMARY ================" -ForegroundColor Cyan
    foreach ($dl in $deltas.Keys) {
        Write-Host ("  Drive ${dl}:  $($beforeFree[$dl]) GB -> $($afterFree[$dl]) GB  (Delta: $($deltas[$dl]) GB)")
    }
    Write-Host "  JSON Report : $resultFile"
    Write-Host "  Full Log    : $logFile"
    Write-Host "`n=== $overallStatus ===" -ForegroundColor $(if ($failed -gt 0) { 'Red' } else { 'Green' })
    if ($failed -gt 0) { exit 1 }
} finally {
    Stop-Transcript | Out-Null
}
