#requires -Version 7.0

function Get-PerfDesktopTarget($Action) {
    if ($Action.type -ceq 'set_wslconfig') {
        if (-not $script:AllowFixtureTargets -and $Action.wslconfig_path) { throw 'FIXTURE_TARGET_FORBIDDEN' }
        $path = if ($Action.wslconfig_path) { [string]$Action.wslconfig_path } else { Join-Path $env:USERPROFILE '.wslconfig' }
        if (-not [IO.Path]::IsPathFullyQualified($path)) { throw 'INVALID_PATH' }
        return @{ path = [IO.Path]::GetFullPath($path); name = '' }
    }
    if ($Action.type -cne 'disable_startup_hkcu') { throw 'UNDO_RECORD_INVALID' }
    if (-not $script:AllowFixtureTargets -and $Action.registry_root) { throw 'FIXTURE_TARGET_FORBIDDEN' }
    $key = if ($Action.registry_root) { [string]$Action.registry_root } else { 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run' }
    if (-not $key.StartsWith('HKCU:\', 'OrdinalIgnoreCase') -or -not $Action.entry_name) { throw 'INVALID_STARTUP_TARGET' }
    return @{ path = $key.Substring(6); name = [string]$Action.entry_name }
}

function Get-PerfBytesHash([byte[]]$Bytes) {
    return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}

function Get-PerfDesktopState($Target) {
    if (-not $Target.name) {
        Assert-DesktopRunPath $Target.path
        try {
            $stream = [IO.File]::Open($Target.path, 'Open', 'Read', 'Read')
            try {
                $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream)).ToLowerInvariant()
                return [ordered]@{ state = 'present'; sha256 = $hash; size_bytes = $stream.Length }
            } finally { $stream.Dispose() }
        } catch [IO.FileNotFoundException] { return [ordered]@{ state = 'absent' } }
    }
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($Target.path)
    try {
        if ($key -and $key.GetValueNames() -icontains $Target.name) {
            if ($key.GetValueKind($Target.name) -ne [Microsoft.Win32.RegistryValueKind]::Binary) { throw 'STARTUP_VALUE_KIND_CHANGED' }
            $bytes = [byte[]]$key.GetValue($Target.name)
            return [ordered]@{ state = 'present'; sha256 = (Get-PerfBytesHash $bytes); binary = [Convert]::ToBase64String($bytes) }
        }
        return [ordered]@{ state = 'absent' }
    } finally { if ($key) { $key.Dispose() } }
}

function Test-PerfDesktopState($Current, $Expected) {
    return $Current.state -ceq $Expected.state -and $Current.sha256 -ceq $Expected.sha256
}

function Get-PerfUndoArtifacts($Run, [int]$Index, $Target) {
    if ($Target.name) { return @{} }
    $suffix = ".wdo-undo-$($Run.run_id)-$('{0:D4}' -f $Index)"
    return @{
        claim = $Target.path + $suffix + '.claim'
        temporary = $Target.path + $suffix + '.tmp'
    }
}

function Get-PerfDesktopAfter($Action) {
    $bytes = if ($Action.type -ceq 'set_wslconfig') { [Text.Encoding]::UTF8.GetBytes([string]$Action.content) }
        else { [byte[]]@(3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0) }
    return @{ state = 'present'; sha256 = Get-PerfBytesHash $bytes }
}

function Get-PerfUndoBackup([string]$Directory, [int]$Index, $Before) {
    $path = Join-Path $Directory "backup/wslconfig-$Index.bak"
    $state = Get-PerfDesktopState @{ path = $path; name = '' }
    if (-not (Test-PerfDesktopState $state $Before)) { throw 'UNDO_RECORD_INVALID' }
    return $path
}

function Save-PerfDesktopStep($Context, [int]$Index, [string]$Status, $Action, [string]$NativeDir) {
    $step = $Context.run.steps[$Index - 1]
    $target = Get-PerfDesktopTarget $Action
    $state = Get-PerfDesktopState $target
    $after = Get-PerfDesktopAfter $Action
    if ($Status -ceq 'PREPARED') {
        $key = "$($Action.type)|$($target.path)|$($target.name)"
        $before = if ($Context.expected.ContainsKey($key)) { $Context.expected[$key] } else { $Context.preview.actions[$Index - 1].before }
        if (-not (Test-PerfDesktopState $state $before)) { throw 'TARGET_CHANGED' }
        if (-not $target.name) { $null = Get-PerfUndoBackup $NativeDir $Index $state }
        $file = 'desktop-undo-step-{0:D4}.json' -f $Index
        $ref = "native/$([IO.Path]::GetFileName($NativeDir))/$file"
        Write-AtomicPlanJson (Join-Path $NativeDir $file) @{
            schema_version = 1; run_id = $Context.run.run_id; plan_sha256 = $Context.run.plan_sha256
            index = $Index; type = $Action.type; target = $target; before = $state; after = $after
        } -NoClobber
        $step.undo_ref = $ref
        $Context.expected[$key] = $after
    } elseif (-not (Test-PerfDesktopState $state $after)) { throw 'TARGET_CHANGED' }
    $step.status = $Status
    $Context.run.rollback.availability = Get-DesktopRollbackAvailability $Context.run.steps
    Write-AtomicPlanJson $Context.files.manifest $Context.run
    [Console]::Out.WriteLine('WIN_DEV_OPS_STEP ' + (@{ run_id = $Context.run.run_id; step_id = $step.step_id; status = $Status } | ConvertTo-Json -Compress))
    [Console]::Out.Flush()
}

function Get-PerfUndoEvidence($Run, [int]$Index, $Files) {
    $step = $Run.steps[$Index - 1]
    $new = $Run.Contains('desktop_run_version')
    $expectedRef = if ($new) { 'desktop-undo-step-{0:D4}\.json' -f $Index } else { 'undo\.ps1' }
    if ($step.scope -cne 'user' -or $step.undo_ref -cnotmatch "^native/[a-zA-Z0-9_-]+/$expectedRef$") { throw 'UNDO_RECORD_INVALID' }
    $ref = Join-Path ([IO.Path]::GetDirectoryName($Files.manifest)) $step.undo_ref
    $directory = [IO.Path]::GetDirectoryName($ref)
    $planPath = Join-Path $directory 'plan.json'
    Assert-DesktopRunPath $planPath
    $bytes = [IO.File]::ReadAllBytes($planPath)
    if ((Get-PerfBytesHash $bytes) -cne $Run.plan_sha256) { throw 'UNDO_RECORD_INVALID' }
    $plan = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF) | ConvertFrom-Json
    $action = $plan.actions[$Index - 1]
    if ($action.type -cne $step.type) { throw 'UNDO_RECORD_INVALID' }
    $target = Get-PerfDesktopTarget $action
    $after = Get-PerfDesktopAfter $action
    try { $marker = Read-DesktopRunJson (Join-Path $directory ('step-{0:D4}.json' -f $Index)) }
    catch [IO.FileNotFoundException] {
        if (-not $new -or $step.status -cne 'PREPARED') { throw }
        $marker = @{ index = $Index; type = $step.type; status = 'PREPARED' }
    }
    if ($marker.index -ne $Index -or $marker.type -cne $step.type -or $marker.status -cnotin @('PREPARED', 'APPLIED')) { throw 'UNDO_RECORD_INVALID' }

    if ($new) {
        $record = Read-DesktopRunJson $ref
        if ($record.schema_version -ne 1 -or $record.run_id -cne $Run.run_id -or $record.plan_sha256 -cne $Run.plan_sha256 -or
            $record.index -ne $Index -or $record.type -cne $step.type -or $record.target.path -cne $target.path -or
            $record.target.name -cne $target.name -or -not (Test-PerfDesktopState $record.after $after)) { throw 'UNDO_RECORD_INVALID' }
        $before = $record.before
    } else {
        if ($step.type -cne 'set_wslconfig' -or $marker.status -cne 'APPLIED') { throw 'LEGACY_UNDO_UNVERIFIED' }
        $before = Get-PerfDesktopState @{ path = (Join-Path $directory "backup/wslconfig-$Index.bak"); name = '' }
        $preview = Read-DesktopRunJson (Join-Path ([IO.Path]::GetDirectoryName($Files.legacyLock)) 'preview.json')
        $approved = $preview.actions[$Index - 1]
        if ($preview.schema_version -ne 1 -or $preview.domain -cne 'perf' -or -not $preview.approvable -or
            $preview.plan_sha256 -cne $Run.plan_sha256 -or $preview.preview_id -cne $Run.run_id -or
            $approved.type -cne $step.type -or $approved.target -cne $target.path -or $approved.before.state -cne $before.state -or
            ($before.state -eq 'present' -and ($approved.before.size_bytes -ne $before.size_bytes -or
                $approved.before.sha256 -cne $before.sha256))) { throw 'LEGACY_UNDO_UNVERIFIED' }
    }
    if ($before.state -cnotin @('absent', 'present')) { throw 'UNDO_RECORD_INVALID' }
    $backup = if (-not $target.name) { Get-PerfUndoBackup $directory $Index $before }
    if ($target.name -and $before.state -eq 'present' -and
        (Get-PerfBytesHash ([Convert]::FromBase64String($before.binary))) -cne $before.sha256) { throw 'UNDO_RECORD_INVALID' }
    $artifacts = Get-PerfUndoArtifacts $Run $Index $target
    return @{
        target = $target; before = $before; after = $after; backup = $backup
        applied = $marker.status -ceq 'APPLIED'
        claim = $artifacts.claim
        temporary = $artifacts.temporary
    }
}

function Get-PerfUndoCheckpoint($Evidence) {
    $current = Get-PerfDesktopState $Evidence.target
    if (Test-PerfDesktopState $current $Evidence.after) {
        if (-not $Evidence.claim) { return 'applied' }
        if (-not (Test-Path -LiteralPath $Evidence.claim)) {
            if (-not (Test-Path -LiteralPath $Evidence.temporary)) { return 'applied' }
            $temporary = Get-PerfDesktopState @{ path = $Evidence.temporary; name = '' }
            if ($Evidence.before.state -ne 'absent' -and (Test-PerfDesktopState $temporary $Evidence.before)) {
                return 'recoverable'
            }
        }
        return 'unknown'
    }
    if ($Evidence.claim -and (Test-Path -LiteralPath $Evidence.claim)) {
        $claim = Get-PerfDesktopState @{ path = $Evidence.claim; name = '' }
        if (Test-PerfDesktopState $claim $Evidence.after) {
            $temporary = Get-PerfDesktopState @{ path = $Evidence.temporary; name = '' }
            if ($current.state -ceq 'absent' -and $Evidence.before.state -ceq 'absent' -and
                $temporary.state -ceq 'absent') {
                return 'recoverable'
            }
            if ($current.state -ceq 'absent' -and
                (Test-PerfDesktopState $temporary $Evidence.before)) {
                return 'recoverable'
            }
            if ((Test-PerfDesktopState $current $Evidence.before) -and $temporary.state -ceq 'absent') {
                return 'recoverable'
            }
        }
        return 'unknown'
    }
    if ((Test-PerfDesktopState $current $Evidence.before) -and
        (-not $Evidence.temporary -or -not (Test-Path -LiteralPath $Evidence.temporary))) {
        return 'restored'
    }
    return 'unknown'
}

function Update-PerfRecoveredSteps($Run, $Files) {
    $unverified = $false
    for ($i = 0; $i -lt $Run.steps.Count; $i++) {
        $step = $Run.steps[$i]
        if ($step.status -cnotin @('PREPARED', 'UNDO_PREPARED', 'APPLIED', 'UNDO_CONFLICT') -or -not $step.reversible) { continue }
        try {
            $evidence = Get-PerfUndoEvidence $Run ($i + 1) $Files
            if ($step.status -in @('APPLIED', 'UNDO_CONFLICT', 'UNDO_PREPARED') -and -not $evidence.applied) {
                throw 'UNDO_RECORD_INVALID'
            }
            if ($step.status -in @('APPLIED', 'UNDO_CONFLICT', 'UNDO_PREPARED')) {
                $checkpoint = Get-PerfUndoCheckpoint $evidence
                if ($checkpoint -in @('applied', 'recoverable')) {
                    $step.status = 'APPLIED'
                    $null = $step.Remove('undo_reason_code')
                } elseif ($checkpoint -ceq 'restored' -and $step.status -cne 'APPLIED') {
                    $step.status = 'UNDONE'
                    $null = $step.Remove('undo_reason_code')
                } else {
                    $step.status = 'UNDO_CONFLICT'
                    $step.undo_reason_code = 'UNDO_TARGET_CHANGED'
                    $unverified = $true
                }
                continue
            }
            if ($step.status -cne 'PREPARED') { continue }
            $current = Get-PerfDesktopState $evidence.target
            if ($evidence.applied -and (Test-PerfDesktopState $current $evidence.after)) { $step.status = 'APPLIED' }
            elseif (-not $evidence.applied -and (Test-PerfDesktopState $current $evidence.before)) { $step.status = 'FAILED' }
        } catch { $unverified = $true }
    }
    if (-not $Run.Contains('desktop_run_version') -and $Run.status -eq 'INTERRUPTED' -and
        @($Run.steps | Where-Object status -eq 'NOT_RUN').Count) { $unverified = $true }
    $Run.rollback.availability = Get-DesktopRollbackAvailability $Run.steps
    if ($unverified) {
        Set-DesktopRunUnverified $Run
    } elseif ($Run.Contains('observation')) {
        $null = $Run.Remove('observation')
    }
}

function Restore-PerfDesktopStep($Evidence) {
    $target = $Evidence.target
    if ($target.name) {
        if (-not (Test-PerfDesktopState (Get-PerfDesktopState $target) $Evidence.after)) { throw 'UNDO_TARGET_CHANGED' }
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($target.path, $true)
        if (-not $key) { throw 'UNDO_TARGET_CHANGED' }
        try {
            if ($Evidence.before.state -eq 'absent') { $key.DeleteValue($target.name, $true) }
            else { $key.SetValue($target.name, [Convert]::FromBase64String($Evidence.before.binary), [Microsoft.Win32.RegistryValueKind]::Binary) }
        } finally { $key.Dispose() }
        return
    }

    $current = Get-PerfDesktopState $target
    $claimExists = [IO.File]::Exists($Evidence.claim)
    $temporaryExists = [IO.File]::Exists($Evidence.temporary)
    if (-not $claimExists -and -not $temporaryExists) {
        if (-not (Test-PerfDesktopState $current $Evidence.after)) { throw 'UNDO_TARGET_CHANGED' }
        if ($Evidence.before.state -ne 'absent') {
            [IO.File]::Copy($Evidence.backup, $Evidence.temporary, $false)
            $temporaryExists = $true
        }
        [IO.File]::Move($target.path, $Evidence.claim, $false)
        $claimExists = $true
    } elseif (-not $claimExists -and $Evidence.before.state -ne 'absent') {
        if (-not (Test-PerfDesktopState $current $Evidence.after)) { throw 'UNDO_TARGET_CHANGED' }
        $temporary = Get-PerfDesktopState @{ path = $Evidence.temporary; name = '' }
        if (-not (Test-PerfDesktopState $temporary $Evidence.before)) { throw 'UNDO_TARGET_CHANGED' }
        [IO.File]::Move($target.path, $Evidence.claim, $false)
        $claimExists = $true
    }

    if (-not $claimExists) { throw 'UNDO_TARGET_CHANGED' }
    $claim = Get-PerfDesktopState @{ path = $Evidence.claim; name = '' }
    if (-not (Test-PerfDesktopState $claim $Evidence.after)) { throw 'UNDO_TARGET_CHANGED' }
    $current = Get-PerfDesktopState $target

    if ($Evidence.before.state -eq 'absent') {
        if ([IO.File]::Exists($target.path)) { throw 'UNDO_TARGET_CHANGED' }
        [IO.File]::Delete($Evidence.claim)
    } else {
        if ($current.state -ceq 'absent') {
            if (-not $temporaryExists) { throw 'UNDO_TARGET_CHANGED' }
            $temporary = Get-PerfDesktopState @{ path = $Evidence.temporary; name = '' }
            if (-not (Test-PerfDesktopState $temporary $Evidence.before)) { throw 'UNDO_TARGET_CHANGED' }
            [IO.File]::Move($Evidence.temporary, $target.path, $false)
            $temporaryExists = $false
        }
        if (-not (Test-PerfDesktopState (Get-PerfDesktopState $target) $Evidence.before) -or
            -not (Test-PerfDesktopState (Get-PerfDesktopState @{ path = $Evidence.claim; name = '' }) $Evidence.after)) {
            throw 'UNDO_TARGET_CHANGED'
        }
        [IO.File]::Delete($Evidence.claim)
        if ($temporaryExists) { [IO.File]::Delete($Evidence.temporary) }
    }
}
