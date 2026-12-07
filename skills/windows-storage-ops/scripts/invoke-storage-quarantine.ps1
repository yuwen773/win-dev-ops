#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$RunId,
    [Parameter(Mandatory)][string]$ItemId,
    [Parameter(Mandatory)][ValidateSet('Restore', 'Purge')][string]$Action,
    [Parameter(Mandatory)][string]$OutJson,
    [string]$LogDir = (Join-Path $env:LOCALAPPDATA 'windows-storage-ops\logs'),
    [switch]$ConfirmedByUser
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'plan-journal.ps1')
. (Join-Path $PSScriptRoot 'storage-contract.ps1')

function Get-AvailableBytes([string]$Path) {
    try { return [IO.DriveInfo]::new([IO.Path]::GetPathRoot($Path)).AvailableFreeSpace } catch { return $null }
}

function Remove-HeldCacheDirectory([string]$Directory, [string]$Root, $Expected) {
    Assert-StoragePlainPath $Directory
    foreach ($entry in [IO.Directory]::GetFileSystemEntries($Directory)) {
        Assert-StoragePlainPath $entry
        $relative = [IO.Path]::GetRelativePath($Root, $entry)
        if (-not $Expected.ContainsKey($relative)) { throw 'QUARANTINE_CHANGED' }
        $recorded = $Expected[$relative]
        if ([IO.File]::GetAttributes($entry) -band [IO.FileAttributes]::Directory) {
            if ($recorded.kind -cne 'dir' -or (Get-StorageObjectIdentity $entry) -cne $recorded.identity) {
                throw 'QUARANTINE_CHANGED'
            }
            Remove-HeldCacheDirectory $entry $Root $Expected
        } else {
            $state = Get-StorageFileState $entry
            if ($recorded.kind -cne 'file' -or $state.size_bytes -ne $recorded.size_bytes -or
                $state.sha256 -cne $recorded.sha256 -or (Get-StorageObjectIdentity $entry) -cne $recorded.identity) {
                throw 'QUARANTINE_CHANGED'
            }
            [IO.File]::Delete($entry)
        }
    }
    Assert-StoragePlainPath $Directory
    [IO.Directory]::Delete($Directory, $false)
}

function Get-HeldByteCount([string]$Path, [bool]$IsDirectory) {
    if (-not (Test-Path -LiteralPath $Path)) { return [long]0 }
    if (-not $IsDirectory) { return [long]([IO.FileInfo]::new($Path).Length) }
    Assert-StoragePlainPath $Path
    $total = [long]0
    $stack = [Collections.Generic.Stack[string]]::new()
    $stack.Push($Path)
    while ($stack.Count -gt 0) {
        $current = $stack.Pop()
        Assert-StoragePlainPath $current
        foreach ($sub in [IO.Directory]::EnumerateDirectories($current)) { $stack.Push($sub) }
        foreach ($file in [IO.Directory]::EnumerateFiles($current)) {
            $fileInfo = [IO.FileInfo]::new($file)
            if ($fileInfo.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline)) {
                throw 'REPARSE_POINT'
            }
            $total += $fileInfo.Length
        }
    }
    return $total
}

function Invoke-QuarantineAction {
    Assert-StorageResultDestination $OutJson
    $run = New-StorageRun $RunId '' 'RUN_UNAVAILABLE'
    $lock = $null
    $mutationLock = $null
    try {
        if (-not $ConfirmedByUser) { throw 'CONFIRMATION_REQUIRED' }
        if ($RunId -cnotmatch '^[0-9a-f]{32}$' -or $ItemId -cnotmatch '^[0-9a-f]{32}$') { throw 'INVALID_QUARANTINE_ID' }
        $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
        if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'USER_CONTEXT_REQUIRED' }

        $files = Get-DesktopRunFiles $LogDir $RunId
        $manifest = $files.manifest
        $mutationLock = Open-StorageMutationLock $LogDir
        $recordedRun = Read-DesktopRunJson $manifest
        $lock = Open-DesktopWriteLock (Get-DesktopRunLockPath $files $recordedRun) -Existing
        $recordedRun = Read-DesktopRunJson $manifest
        Assert-DesktopRecordedRun $files $recordedRun 'storage' $RunId
        if ($recordedRun.status -notin @('SUCCEEDED', 'PARTIAL', 'FAILED', 'INTERRUPTED')) { throw 'RUN_RECORD_INVALID' }
        $run = $recordedRun
        $items = @($run.quarantine_items | Where-Object id -ceq $ItemId)
        if ($items.Count -ne 1 -or $items[0].state -notin @('held', 'purge_interrupted')) { throw 'QUARANTINE_ITEM_UNAVAILABLE' }
        $item = $items[0]
        $indices = @(for ($i = 0; $i -lt $run.steps.Count; $i++) { if ($run.steps[$i].step_id -ceq $item.step_id) { $i } })
        if ($indices.Count -ne 1) { throw 'UNDO_RECORD_INVALID' }
        $index = $indices[0]
        $step = $run.steps[$index]
        $evidence = Get-StorageUndoEvidence $run $index $manifest $LogDir
        $isDir = $evidence.directory
        $original = $evidence.original
        $held = $evidence.held
        $availableBefore = Get-AvailableBytes $original
        $reconciled = $false

        if ($Action -eq 'Purge') {
            if ($step.status -notin @('APPLIED', 'UNDO_CONFLICT', 'IRREVERSIBLE_STARTED')) { throw 'QUARANTINE_ITEM_UNAVAILABLE' }
            $purgeInProgress = $step.status -ceq 'IRREVERSIBLE_STARTED' -or $item.state -eq 'purge_interrupted'
            if ($step.status -ceq 'IRREVERSIBLE_STARTED' -and -not (Test-Path -LiteralPath $held)) {
                $reconciled = $true
            } else {
                if (-not $purgeInProgress) {
                    Assert-StorageHeldState $evidence $held
                    if ($isDir) {
                        $item.purge_identity = Get-StorageObjectIdentity $held
                        $item.purge_inventory = @(Get-HeldCacheDirectoryInventory $held)
                    }
                } elseif ($isDir) {
                    if (-not $item.Contains('purge_identity') -or -not $item.Contains('purge_inventory')) {
                        throw 'PURGE_EVIDENCE_MISSING'
                    }
                    Assert-HeldCacheDirectoryInventory $held $item.purge_identity $item.purge_inventory
                } else {
                    Assert-StorageHeldState $evidence $held
                }
                $step.status = 'IRREVERSIBLE_STARTED'
                Save-StorageRun $manifest $run $step
                if ($isDir) {
                    $expectedInventory = Get-HeldCacheInventoryMap $item.purge_inventory
                    try { Remove-HeldCacheDirectory $held $held $expectedInventory }
                    catch {
                        $reason = if ($_.Exception.Message -cmatch '^[A-Z_]+$') {
                            $_.Exception.Message
                        } else {
                            'PURGE_RECONCILIATION_REQUIRED'
                        }
                        $remainingBytes = $null
                        try { $remainingBytes = Get-HeldByteCount $held $isDir } catch {}
                        if ($null -ne $remainingBytes) {
                            $item.purged_bytes = [Math]::Max([long]0, [long]$item.size_bytes - $remainingBytes)
                            $item.residual_size_bytes = $remainingBytes
                        }
                        $item.state = 'purge_interrupted'
                        Set-DesktopRunUnverified $run
                        $run.last_quarantine_action = @{ item_id = $ItemId; action = 'purge'; status = 'INTERRUPTED'; reason_code = $reason }
                        Save-StorageRun $manifest $run $step
                        return Save-StorageResult $OutJson $run 1
                    }
                } else {
                    Assert-StoragePlainPath $held
                    [IO.File]::Delete($held)
                }
            }
            $step.status = 'IRREVERSIBLE'
            $item.state = 'purged'
            $item.purged_bytes = [long]$item.size_bytes
            $item.residual_size_bytes = 0
        } else {
            Set-DesktopRunStopped $run
            Update-StorageRecoveredSteps $run $manifest $LogDir
            $laterSteps = if ($index + 1 -lt $run.steps.Count) {
                @($run.steps[($index + 1)..($run.steps.Count - 1)])
            } else {
                @()
            }
            if (@($laterSteps | Where-Object {
                        $_.status -in @('PREPARED', 'APPLIED', 'IRREVERSIBLE_STARTED', 'IRREVERSIBLE', 'UNDO_PREPARED', 'UNDO_CONFLICT')
                    }).Count) {
                throw 'UNDO_ORDER_VIOLATION'
            }
            if ($step.status -ceq 'UNDO_CONFLICT') { throw 'RESTORE_TARGET_OCCUPIED' }
            if ($run.rollback.availability -eq 'unknown') { throw 'RUN_STATE_UNVERIFIED' }
            if ($step.status -notin @('APPLIED', 'UNDO_CONFLICT', 'UNDO_PREPARED')) { throw 'QUARANTINE_ITEM_UNAVAILABLE' }
            $origPresent = if ($isDir) { [IO.Directory]::Exists($original) } else { [IO.File]::Exists($original) }
            if ($step.status -ceq 'UNDO_PREPARED' -and -not (Test-Path -LiteralPath $held) -and $origPresent) {
                try {
                    Assert-StorageHeldState $evidence $original
                    $reconciled = $true
                } catch {}
            }
            if (-not $reconciled) {
                if (Test-Path -LiteralPath $original) { throw 'RESTORE_TARGET_OCCUPIED' }
                Assert-StorageHeldState $evidence $held
                $step.status = 'UNDO_PREPARED'
                Save-StorageRun $manifest $run $step
                Assert-StoragePlainPath $held
                Assert-StoragePlainPath $original
                Move-StorageObject $held $original $isDir
                try { Assert-StorageHeldState $evidence $original }
                catch {
                    Undo-StorageMoveIfVerified $original $held $evidence.item $evidence.item.identity $isDir
                    throw
                }
            }
            $step.status = 'UNDONE'
            $item.state = 'restored'
        }

        $availableAfter = Get-AvailableBytes $original
        $delta = if (-not $reconciled -and $null -ne $availableBefore -and $null -ne $availableAfter) { $availableAfter - $availableBefore } else { $null }
        $null = $step.Remove('undo_reason_code')
        $run.last_quarantine_action = @{ item_id = $ItemId; action = $Action.ToLowerInvariant(); measured_free_bytes_delta = $delta; status = 'SUCCEEDED' }
        Save-StorageRun $manifest $run $step
        return Save-StorageResult $OutJson $run 0
    } catch {
        $reason = if ($_.Exception.Message -cmatch '^[A-Z_]+$') { $_.Exception.Message } else { 'QUARANTINE_ACTION_FAILED' }
        $run.last_quarantine_action = @{ item_id = $ItemId; action = $Action.ToLowerInvariant(); status = 'REJECTED'; reason_code = $reason }
        return Save-StorageResult $OutJson $run 2
    } finally {
        if ($lock) { $lock.Dispose() }
        if ($mutationLock) { $mutationLock.Dispose() }
    }
}

exit (Invoke-QuarantineAction)
