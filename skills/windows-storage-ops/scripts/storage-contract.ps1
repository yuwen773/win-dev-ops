#requires -Version 7.0
# The structured Desktop contract has its own allowlist. The legacy CLI preserves its existing input and behavior.

function Read-StorageJson([string]$Path) {
    return [IO.File]::ReadAllText($Path) | ConvertFrom-Json -AsHashtable
}

function Get-StorageContractPath([string]$Path, [string]$LogDir) {
    if ($Path -notmatch '^[A-Za-z]:\\' -or $Path.Substring(2) -match '[:*?"<>|/\x00-\x1f]' -or
        $Path -match '(?i)(?:^|\\)(?:CON|CONIN\$|CONOUT\$|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|\\|$)|\.win-dev-ops-quarantine-') {
        throw 'INVALID_PATH'
    }
    foreach ($segment in $Path.Substring(3).Split('\')) {
        if (-not $segment -or $segment.EndsWith('.') -or $segment.EndsWith(' ')) { throw 'INVALID_PATH' }
    }
    $full = [IO.Path]::GetFullPath($Path)
    $profile = [IO.Path]::GetFullPath($env:USERPROFILE).TrimEnd('\')
    $temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
    $inTemp = $temp.StartsWith("$profile\", 'OrdinalIgnoreCase') -and $full.StartsWith("$temp\", 'OrdinalIgnoreCase')
    $inProfile = $full.StartsWith("$profile\", 'OrdinalIgnoreCase')
    if (-not $inProfile -or (-not $inTemp -and $full.Substring($profile.Length + 1) -match '(?i)^AppData\\|^NTUSER\.') -or
        ($inProfile -and $full.Substring($profile.Length + 1) -match '(?:^|\\)\.')) {
        throw 'PROTECTED_TARGET'
    }
    foreach ($root in @($LogDir, $PSScriptRoot)) {
        if ($full.StartsWith(([IO.Path]::GetFullPath($root).TrimEnd('\') + '\'), 'OrdinalIgnoreCase')) {
            throw 'PROTECTED_TARGET'
        }
    }
    Assert-StoragePlainPath $full
    return $full
}

function Assert-StoragePlainPath([string]$Path) {
    for ($part = $Path; $part; $part = [IO.Path]::GetDirectoryName($part)) {
        $item = Get-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
        if ($null -ne $item -and ($item.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline))) {
            throw 'REPARSE_POINT'
        }
    }
}

function Get-StorageFileState([string]$Path) {
    if (-not [IO.File]::Exists($Path)) { throw 'FILE_UNAVAILABLE' }
    $item = [IO.FileInfo]::new($Path)
    if ($item.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline)) {
        throw 'REPARSE_POINT'
    }
    try {
        return [ordered]@{
            state = 'present'
            size_bytes = $item.Length
            modified_ticks = $item.LastWriteTimeUtc.Ticks
            sha256 = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
        }
    } catch { throw 'FILE_UNAVAILABLE' }
}

function Save-StorageResult([string]$OutJson, $Result, [int]$Code) {
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($OutJson)))
    Write-AtomicPlanJson -Path $OutJson -Value $Result -NoClobber
    return $Code
}

function Assert-StorageResultDestination([string]$Path) {
    $destination = [IO.Path]::GetFullPath($Path)
    if (Test-Path -LiteralPath $destination) { throw 'The structured result requires a new output file.' }
    Assert-StoragePlainPath $destination
}

function New-StoragePreview([string]$Id, [string]$Hash, [string]$Reason = '') {
    return [ordered]@{
        schema_version = 1; domain = 'storage'; preview_id = $Id; plan_sha256 = $Hash
        approvable = $false; reason_code = $Reason; actions = @()
    }
}

function Get-StoragePreviewActions($Plan, [string]$LogDir) {
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    for ($i = 0; $i -lt $Plan.actions.Count; $i++) {
        $item = $Plan.actions[$i]
        $action = [ordered]@{
            step_id = [string]($i + 1); type = ''; target = ''; before = @{ state = 'unknown' }
            after = @{ state = 'unknown' }; scope = 'user'; risk = 'unknown'; reversible = $false
            requires_permanent_confirmation = $false; preconditions = @(); status = 'BLOCKED'; reason_code = ''
        }
        try {
            if ($item -isnot [Collections.IDictionary]) { throw 'INVALID_ACTION' }
            if ($item.type -is [string]) { $action.type = $item.type }
            if ($item.path -is [string]) { $action.target = $item.path }
            if (($item.scope -isnot [string] -or $item.scope -cne 'user') -and $item.Contains('scope')) {
                if ($item.scope -in @('admin', 'machine')) { $action.scope = 'admin'; throw 'ADMIN_UNAVAILABLE' }
                throw 'INVALID_SCOPE'
            }
            if ($item.type -isnot [string] -or $item.type -cne 'remove_file') { throw 'UNSUPPORTED_ACTION' }
            if ($item.path -isnot [string] -or
                ($item.Contains('description') -and $item.description -isnot [string]) -or
                ($item.Contains('disposition') -and ($item.disposition -isnot [string] -or $item.disposition -cnotin @('quarantine', 'permanent'))) -or
                @($item.Keys | Where-Object { $_ -cnotin @('type', 'path', 'scope', 'disposition', 'description') }).Count) {
                throw 'INVALID_ACTION'
            }
            $action.target = Get-StorageContractPath $item.path $LogDir
            if (-not $seen.Add($action.target)) { throw 'DUPLICATE_TARGET' }
            $action.before = Get-StorageFileState $action.target
            $permanent = $item.disposition -ceq 'permanent'
            $action.after = @{ state = if ($permanent) { 'deleted' } else { 'quarantined' } }
            $action.risk = if ($permanent) { 'permanent' } else { 'reversible' }
            $action.reversible = -not $permanent
            $action.requires_permanent_confirmation = $permanent
            $action.preconditions = @(@{ code = 'FILE_FINGERPRINT'; passed = $true })
            $action.status = 'READY'
        } catch {
            $action.reason_code = if ($_.Exception.Message -cmatch '^[A-Z_]+$') { $_.Exception.Message } else { 'TARGET_UNAVAILABLE' }
            $action.preconditions = @(@{ code = $action.reason_code; passed = $false })
        }
        $action
    }
}

function Invoke-StoragePreview([string]$PlanPath, [string]$LogDir, [string]$OutJson, [switch]$Execute) {
    Assert-StorageResultDestination $OutJson
    $id = [guid]::NewGuid().ToString('N')
    $result = New-StoragePreview $id ''
    if ($Execute) {
        $result.reason_code = 'SNAPSHOT_REQUIRED'
        return Save-StorageResult $OutJson $result 2
    }
    try {
        if ([IO.FileInfo]::new($PlanPath).Length -gt 1MB) { throw 'PLAN_TOO_LARGE' }
        $bytes = [IO.File]::ReadAllBytes($PlanPath)
        if ($bytes.Length -gt 1MB) { throw 'PLAN_TOO_LARGE' }
        $result.plan_sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
        $raw = [Text.UTF8Encoding]::new($false, $true).GetString($bytes).TrimStart([char]0xFEFF)
        $plan = ConvertFrom-Json -InputObject $raw -AsHashtable
        if ($plan -isnot [Collections.IDictionary] -or $plan.schema_version -isnot [long]) { throw 'INVALID_PLAN' }
        if ($plan.schema_version -ne 1) { throw 'UNSUPPORTED_PLAN_VERSION' }
        if ($plan.actions -isnot [array] -or $plan.actions.Count -lt 1 -or $plan.actions.Count -gt 100) { throw 'INVALID_PLAN' }
        $result.actions = @(Get-StoragePreviewActions $plan $LogDir)
        $result.approvable = @($result.actions | Where-Object status -ne 'READY').Count -eq 0
        if (-not $result.approvable) { throw 'PREFLIGHT_BLOCKED' }
        $dir = Join-Path $LogDir "desktop-previews/$id"
        $null = [IO.Directory]::CreateDirectory($dir)
        [IO.File]::WriteAllBytes((Join-Path $dir 'plan.json'), $bytes)
        Write-AtomicPlanJson (Join-Path $dir 'preview.json') $result
        return Save-StorageResult $OutJson $result 0
    } catch {
        $result.approvable = $false
        $result.reason_code = if ($_.Exception.Message -cmatch '^[A-Z_]+$') { $_.Exception.Message } else { 'INVALID_PLAN' }
        return Save-StorageResult $OutJson $result 2
    }
}

function New-StorageRun([string]$Id, [string]$Hash, [string]$Reason, [string]$Status = 'REJECTED') {
    return [ordered]@{
        schema_version = 1; run_id = $Id; domain = 'storage'; preview_id = $Id; plan_sha256 = $Hash
        created_at = [DateTime]::UtcNow.ToString('o'); status = $Status; reason_code = $Reason
        phases = @([ordered]@{ scope = 'user'; status = 'NOT_RUN' }); steps = @()
        quarantine_items = @(); rollback = [ordered]@{ availability = 'none' }
        summary = [ordered]@{ quarantined_bytes = 0; purged_item_bytes = 0 }
    }
}

function Set-StorageRollback($Run) {
    if (@($Run.steps | Where-Object status -in @('PREPARED', 'UNDO_PREPARED', 'IRREVERSIBLE_STARTED')).Count) {
        $Run.rollback.availability = 'unknown'
        return
    }
    $reversible = @($Run.steps | Where-Object status -in @('APPLIED', 'UNDO_CONFLICT')).Count
    $irreversible = @($Run.steps | Where-Object status -eq 'IRREVERSIBLE').Count
    $Run.rollback.availability = if (-not $reversible) { 'none' } elseif ($irreversible) { 'partial' } else { 'full' }
}

function Save-StorageRun([string]$Path, $Run, $Step = $null) {
    Set-StorageRollback $Run
    Write-AtomicPlanJson $Path $Run
    if ($null -ne $Step) {
        [Console]::Out.WriteLine('WIN_DEV_OPS_STEP ' + (@{
            run_id = $Run.run_id; step_id = $Step.step_id; status = $Step.status
        } | ConvertTo-Json -Compress))
        [Console]::Out.Flush()
    }
}

function Assert-StorageFingerprint($Action, [string]$LogDir) {
    $path = Get-StorageContractPath $Action.target $LogDir
    $state = Get-StorageFileState $path
    if ($state.sha256 -cne $Action.before.sha256 -or $state.modified_ticks -ne $Action.before.modified_ticks -or
        $state.size_bytes -ne $Action.before.size_bytes) { throw 'TARGET_CHANGED' }
}

function Assert-StoragePreviewMatches($Recorded, $Fresh) {
    if ($Recorded.Count -ne $Fresh.Count) { throw 'TARGET_CHANGED' }
    for ($i = 0; $i -lt $Fresh.Count; $i++) {
        $a = $Recorded[$i]
        $b = $Fresh[$i]
        if ($a.status -cne 'READY' -or $b.status -cne 'READY' -or
            $a.step_id -cne $b.step_id -or $a.target -cne $b.target -or $a.type -cne $b.type -or
            $a.scope -cne $b.scope -or $a.risk -cne $b.risk -or $a.reversible -cne $b.reversible -or
            $a.requires_permanent_confirmation -cne $b.requires_permanent_confirmation -or $a.after.state -cne $b.after.state -or
            $a.before.state -cne $b.before.state -or $a.before.size_bytes -cne $b.before.size_bytes -or
            $a.before.modified_ticks -cne $b.before.modified_ticks -or $a.before.sha256 -cne $b.before.sha256) {
            throw 'TARGET_CHANGED'
        }
    }
}

function Invoke-StorageApprovedPlan(
    [string]$PreviewId, [string]$PlanSha256, [string]$LogDir, [string]$OutJson,
    [switch]$Execute, [switch]$ConfirmedByUser, [switch]$ConfirmPermanentDeletion
) {
    Assert-StorageResultDestination $OutJson
    $validId = $PreviewId -cmatch '^[0-9a-f]{32}$'
    $run = New-StorageRun $(if ($validId) { $PreviewId } else { '' }) '' 'APPROVAL_REQUIRED'
    if (-not $validId -or $PlanSha256 -cnotmatch '^[0-9a-f]{64}$' -or -not ($Execute -and $ConfirmedByUser)) {
        return Save-StorageResult $OutJson $run 2
    }
    $run.plan_sha256 = $PlanSha256
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        $run.reason_code = 'USER_CONTEXT_REQUIRED'
        return Save-StorageResult $OutJson $run 2
    }
    $dir = Join-Path $LogDir "desktop-previews/$PreviewId"
    $manifestPath = Join-Path $LogDir "desktop-runs/$PreviewId/run-manifest.json"
    $lock = $null
    try {
        $run.reason_code = 'PREVIEW_UNAVAILABLE'
        if (-not [IO.Directory]::Exists($dir)) { return Save-StorageResult $OutJson $run 2 }
        try { $lock = [IO.File]::Open((Join-Path $dir 'approval.lock'), 'OpenOrCreate', 'ReadWrite', 'None') }
        catch {
            $run.reason_code = 'RUN_ACTIVE'
            return Save-StorageResult $OutJson $run 2
        }
        if ([IO.File]::Exists($manifestPath)) {
            $run.reason_code = 'ALREADY_SUBMITTED'
            return Save-StorageResult $OutJson $run 2
        }
        $preview = Read-StorageJson (Join-Path $dir 'preview.json')
        if ($preview.schema_version -ne 1) { throw 'UNSUPPORTED_PREVIEW_VERSION' }
        $snapshotPath = Join-Path $dir 'plan.json'
        $bytes = [IO.File]::ReadAllBytes($snapshotPath)
        $actual = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
        if (-not $preview.approvable -or $preview.preview_id -cne $PreviewId -or
            $actual -cne $PlanSha256 -or $preview.plan_sha256 -cne $PlanSha256) { throw 'SNAPSHOT_MISMATCH' }
        $plan = [Text.UTF8Encoding]::new($false, $true).GetString($bytes).TrimStart([char]0xFEFF) | ConvertFrom-Json -AsHashtable
        $fresh = @(Get-StoragePreviewActions $plan $LogDir)
        Assert-StoragePreviewMatches $preview.actions $fresh
        if (-not $ConfirmPermanentDeletion -and @($fresh | Where-Object requires_permanent_confirmation).Count) {
            throw 'PERMANENT_CONFIRMATION_REQUIRED'
        }

        $run = New-StorageRun $PreviewId $PlanSha256 '' 'RUNNING'
        $run.approval = @{ preview_id = $PreviewId; plan_sha256 = $PlanSha256; permanent_confirmed = $ConfirmPermanentDeletion.IsPresent }
        $run.phases[0].status = 'RUNNING'
        $run.steps = @($fresh | ForEach-Object {
            [ordered]@{ step_id = $_.step_id; type = $_.type; scope = 'user'; status = 'NOT_RUN'; reversible = $_.reversible }
        })
        $runDir = [IO.Path]::GetDirectoryName($manifestPath)
        $null = [IO.Directory]::CreateDirectory((Join-Path $runDir 'undo'))
        Save-StorageRun $manifestPath $run
        for ($i = 0; $i -lt $fresh.Count; $i++) {
            $action = $fresh[$i]
            $step = $run.steps[$i]
            try { Assert-StorageFingerprint $action $LogDir }
            catch {
                $step.status = 'FAILED'; $step.reason_code = 'TARGET_CHANGED'
                Save-StorageRun $manifestPath $run $step
                break
            }
            $step.target = $action.target
            if ($action.reversible) {
                $id = [guid]::NewGuid().ToString('N')
                $hold = Join-Path ([IO.Path]::GetDirectoryName($action.target)) ".win-dev-ops-quarantine-$id"
                $item = [ordered]@{
                    id = $id; step_id = $step.step_id; size_bytes = $action.before.size_bytes
                    eligible_for_purge_at = [DateTime]::UtcNow.AddDays(7).ToString('o')
                    state = 'prepared'; original_path = $action.target; quarantine_path = $hold
                    sha256 = $action.before.sha256
                }
                $run.quarantine_items += $item
                $step.undo_ref = 'undo/step-{0:D4}.json' -f ($i + 1)
                Write-AtomicPlanJson (Join-Path $runDir $step.undo_ref) @{
                    schema_version = 1; run_id = $run.run_id; scope = 'user'; item = $item
                } -NoClobber
                $step.status = 'PREPARED'
            } else {
                $step.status = 'IRREVERSIBLE_STARTED'
            }
            Save-StorageRun $manifestPath $run $step
            try {
                if ($action.reversible) {
                    [IO.File]::Move($action.target, $hold)
                    $item.state = 'held'
                    $step.status = 'APPLIED'
                    $run.summary.quarantined_bytes += $item.size_bytes
                } else {
                    # Remove-Item fails on an absent file instead of recording a phantom deletion.
                    Remove-Item -LiteralPath $action.target -ErrorAction Stop
                    $step.status = 'IRREVERSIBLE'
                    $run.summary.purged_item_bytes += $action.before.size_bytes
                }
            } catch {
                $step.reason_code = 'WRITE_FAILED'
                if ([IO.File]::Exists($action.target) -and (-not $action.reversible -or -not [IO.File]::Exists($hold))) {
                    $step.status = 'FAILED'
                    if ($action.reversible) { $item.state = 'not_applied' }
                }
                Save-StorageRun $manifestPath $run $step
                break
            }
            Save-StorageRun $manifestPath $run $step
        }
        $finished = @($run.steps | Where-Object status -in @('APPLIED', 'IRREVERSIBLE')).Count
        if ($finished -eq $fresh.Count) {
            $run.phases[0].status = 'SUCCEEDED'
        } elseif ($run.rollback.availability -eq 'unknown') {
            $run.phases[0].status = 'INTERRUPTED'; $run.reason_code = 'RECONCILIATION_REQUIRED'
        } else {
            $run.phases[0].status = 'FAILED'
            $run.reason_code = 'STEP_FAILED'
        }
        $run.status = Get-PlanRunOutcome $run.phases $run.steps
        Save-StorageRun $manifestPath $run
        return Save-StorageResult $OutJson $run $(if ($run.status -eq 'SUCCEEDED') { 0 } else { 1 })
    } catch {
        if ($run.status -eq 'RUNNING') {
            $run.status = 'INTERRUPTED'; $run.reason_code = 'RECONCILIATION_REQUIRED'
            $run.phases[0].status = 'INTERRUPTED'
            Set-StorageRollback $run
        } else {
            $run.reason_code = if ($_.Exception.Message -cmatch '^[A-Z_]+$') { $_.Exception.Message } else { 'PREVIEW_UNAVAILABLE' }
        }
        return Save-StorageResult $OutJson $run 2
    } finally {
        if ($lock) { $lock.Dispose() }
    }
}

function Invoke-StorageRecordedUndo([string]$RunId, [string]$LogDir, [string]$OutJson, [switch]$ReadOnly) {
    Assert-StorageResultDestination $OutJson
    if ($RunId -cnotmatch '^[0-9a-f]{32}$') {
        return Save-StorageResult $OutJson (New-StorageRun '' '' 'INVALID_RUN_ID') 2
    }
    $path = Join-Path $LogDir "desktop-runs/$RunId/run-manifest.json"
    if (-not [IO.File]::Exists($path)) {
        return Save-StorageResult $OutJson (New-StorageRun $RunId '' 'RUN_UNAVAILABLE') 2
    }
    $lockPath = Join-Path $LogDir "desktop-previews/$RunId/approval.lock"
    $lock = $null
    try {
        try { $lock = [IO.File]::Open($lockPath, 'Open', 'ReadWrite', 'None') } catch {}
        $run = Read-StorageJson $path
        if ($run.schema_version -ne 1) {
            return Save-StorageResult $OutJson $run $(if ($ReadOnly) { 0 } else { 2 })
        }
        if ($run.run_id -cne $RunId -or $run.preview_id -cne $RunId -or $run.domain -cne 'storage') {
            return Save-StorageResult $OutJson (New-StorageRun $RunId '' 'RUN_RECORD_INVALID') 2
        }
        if (-not $lock) {
            if ($ReadOnly) {
                if ($run.status -eq 'RUNNING' -and -not [IO.File]::Exists($lockPath)) {
                    $run.status = 'INTERRUPTED'; $run.reason_code = 'RECONCILIATION_REQUIRED'
                    $run.phases[0].status = 'INTERRUPTED'
                    $run.rollback.availability = 'unknown'
                }
                return Save-StorageResult $OutJson $run 0
            }
            return Save-StorageResult $OutJson (New-StorageRun $RunId $run.plan_sha256 'RUN_ACTIVE_OR_LOCK_MISSING') 2
        }
        if ($run.status -eq 'RUNNING') {
            $run.status = 'INTERRUPTED'; $run.reason_code = 'RECONCILIATION_REQUIRED'
            $run.phases[0].status = 'INTERRUPTED'
        }
        if ($ReadOnly) { return Save-StorageResult $OutJson $run 0 }

        $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
        if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            return Save-StorageResult $OutJson (New-StorageRun $RunId $run.plan_sha256 'USER_CONTEXT_REQUIRED') 2
        }
        $conflicts = 0
        foreach ($i in @(Get-PlanUndoOrder $run.steps)) {
            $step = $run.steps[$i]
            if ($step.scope -cne 'user') { continue }
            $item = $run.quarantine_items | Where-Object step_id -eq $step.step_id | Select-Object -First 1
            $wasPrepared = $step.status -ceq 'UNDO_PREPARED'
            try {
                $reference = 'undo/step-{0:D4}.json' -f ($i + 1)
                if ($step.undo_ref -cne $reference) { throw 'UNDO_RECORD_INVALID' }
                $record = Read-StorageJson (Join-Path ([IO.Path]::GetDirectoryName($path)) $reference)
                if ($null -eq $item -or $item.id -cnotmatch '^[0-9a-f]{32}$') { throw 'UNDO_RECORD_INVALID' }
                if ($record.schema_version -ne 1 -or $record.run_id -cne $RunId -or $record.scope -cne 'user' -or
                    $record.item.step_id -cne $step.step_id -or $item.id -cne $record.item.id -or $item.sha256 -cne $record.item.sha256 -or
                    $item.original_path -cne $record.item.original_path -or $item.quarantine_path -cne $record.item.quarantine_path) {
                    throw 'UNDO_RECORD_INVALID'
                }
                $original = Get-StorageContractPath $item.original_path $LogDir
                $held = Join-Path ([IO.Path]::GetDirectoryName($original)) ".win-dev-ops-quarantine-$($item.id)"
                if ($held -cne $item.quarantine_path) { throw 'UNDO_RECORD_INVALID' }
                Assert-StoragePlainPath $held
                if ($wasPrepared -and -not [IO.File]::Exists($held) -and
                    (Get-StorageFileState $original).sha256 -ceq $item.sha256) {
                    $step.status = 'UNDONE'
                } else {
                    if (Test-Path -LiteralPath $original) { throw 'RESTORE_TARGET_OCCUPIED' }
                    if ((Get-StorageFileState $held).sha256 -cne $item.sha256) { throw 'QUARANTINE_CHANGED' }
                    $step.status = 'UNDO_PREPARED'
                    Save-StorageRun $path $run $step
                    [IO.File]::Move($held, $original)
                    $step.status = 'UNDONE'
                }
                $item.state = 'restored'
                $run.summary.quarantined_bytes -= $item.size_bytes
                $null = $step.Remove('undo_reason_code')
            } catch {
                if (-not $wasPrepared) { $step.status = 'UNDO_CONFLICT' }
                $step.undo_reason_code = if ($_.Exception.Message -cmatch '^[A-Z_]+$') { $_.Exception.Message } else { 'RESTORE_FAILED' }
                $conflicts++
            }
            Save-StorageRun $path $run $step
        }
        Set-StorageRollback $run
        $run.undo_status = if ($conflicts -or $run.rollback.availability -eq 'unknown') { 'NEEDS_ATTENTION' } else { 'SUCCEEDED' }
        Save-StorageRun $path $run
        return Save-StorageResult $OutJson $run $(if ($run.undo_status -eq 'SUCCEEDED') { 0 } else { 1 })
    } finally {
        if ($lock) { $lock.Dispose() }
    }
}
