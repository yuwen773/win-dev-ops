#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Preview', 'Execute', 'Query', 'Undo')][string]$Mode,
    [string]$PlanPath,
    [string]$RunId,
    [string]$PlanSha256,
    [string]$OutJson,
    [string]$LogDir = (Join-Path $env:LOCALAPPDATA 'windows-perf-ops\logs'),
    [switch]$ConfirmedByUser,
    [switch]$AllowFixtureTargets
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'perf-common.ps1')
. (Join-Path $PSScriptRoot 'plan-journal.ps1')
. (Join-Path $PSScriptRoot 'desktop-run.ps1')
. (Join-Path $PSScriptRoot 'perf-desktop-evidence.ps1')
$script:AllowFixtureTargets = $AllowFixtureTargets.IsPresent

$script:SupportedTypes = @(
    'disable_startup_hkcu',
    'set_wslconfig',
    'set_power_overlay',
    'set_power_idle_timeout',
    'disable_wake_device',
    'set_service_manual',
    'disable_scheduled_task',
    'admin_deep_audit'
)
$script:UserTypes = @('disable_startup_hkcu', 'set_wslconfig')

function Assert-PlainPath([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { throw 'INVALID_PATH' }
    $full = [IO.Path]::GetFullPath($Path)
    $current = $full
    while ($current) {
        if (Test-Path -LiteralPath $current) {
            $attr = [IO.File]::GetAttributes($current)
            if (($attr -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'REPARSE_PATH_BLOCKED' }
        }
        $parent = Split-Path -Path $current -Parent
        if (-not $parent -or $parent -eq $current) { break }
        $current = $parent
    }
}

function Save-Result([string]$Path, $Payload, [int]$Code) {
    Assert-DesktopRunPath $Path
    $parent = Split-Path -Path $Path -Parent
    if ($parent) { $null = [IO.Directory]::CreateDirectory($parent) }
    Write-AtomicPlanJson $Path $Payload -NoClobber
    return $Code
}

function Get-FailureCode($Err, [string]$Fallback) {
    if ($Err.Exception.Message -cmatch '^[A-Z0-9_]+$') { return $Err.Exception.Message }
    return $Fallback
}

function Inspect-PerfAction($Action, [int]$Index) {
    $t = [string]$Action.type
    $scope = if ($script:UserTypes -contains $t) { 'user' } else { 'admin' }
    $reversible = ($t -ne 'admin_deep_audit')
    $entry = [ordered]@{
        step_id                         = [string]$Index
        type                            = $t
        target                          = $t
        before                          = [ordered]@{ state = 'unknown' }
        after                           = [ordered]@{ state = 'unknown' }
        scope                           = $scope
        risk                            = 'reversible'
        reversible                      = $reversible
        requires_permanent_confirmation = $false
        preconditions                   = @()
        status                          = 'READY'
        reason_code                     = ''
    }
    try {
        Test-ActionIsSafe -Action $Action
    } catch {
        $entry.status = 'BLOCKED'
        $entry.reason_code = 'ANTI_SNAKE_OIL_OR_PROTECTED_BLOCKED'
        $entry.preconditions = @([ordered]@{ code = 'SAFETY_GUARD'; passed = $false })
        return $entry
    }
    if ($script:SupportedTypes -notcontains $t) {
        $entry.status = 'BLOCKED'
        $entry.reason_code = 'UNSUPPORTED_ACTION_TYPE'
        $entry.preconditions = @([ordered]@{ code = 'SUPPORTED_ACTION'; passed = $false })
        return $entry
    }

    switch ($t) {
        'disable_startup_hkcu' {
            $name = [string]$Action.entry_name
            if ([string]::IsNullOrWhiteSpace($name)) {
                $entry.status = 'BLOCKED'; $entry.reason_code = 'MISSING_ENTRY_NAME'
                $entry.preconditions = @([ordered]@{ code = 'ENTRY_NAME_REQUIRED'; passed = $false })
                return $entry
            }
            $target = Get-PerfDesktopTarget $Action
            $entry.target = "HKCU:\$($target.path)::$name"
            $entry.before = Get-PerfDesktopState $target
            $null = $entry.before.Remove('binary')
            $entry.after = [ordered]@{ state = 'disabled' }
            $entry.preconditions = @([ordered]@{ code = 'SAFETY_GUARD'; passed = $true })
        }
        'set_wslconfig' {
            $target = Get-PerfDesktopTarget $Action
            $entry.target = $target.path
            $entry.before = Get-PerfDesktopState $target
            $entry.after = [ordered]@{ state = 'present'; size_bytes = [int64]([Text.Encoding]::UTF8.GetByteCount([string]$Action.content)) }
            $entry.preconditions = @([ordered]@{ code = 'SAFETY_GUARD'; passed = $true })
        }
        'set_power_overlay' {
            $guid = Resolve-OverlayGuid ([string]$Action.target_overlay)
            $psScope = if ($Action.power_source) { ([string]$Action.power_source).ToUpperInvariant() } else { 'AC' }
            $cur = Get-ActivePowerOverlayGuid
            $entry.target = "PowerOverlay:$psScope"
            $entry.before = [ordered]@{ state = 'present'; overlay = (Resolve-OverlayLabel $cur); guid = $cur }
            $entry.after = [ordered]@{ state = 'present'; overlay = (Resolve-OverlayLabel $guid); guid = $guid }
            $entry.preconditions = @([ordered]@{ code = 'SAFETY_GUARD'; passed = $true })
        }
        'set_power_idle_timeout' {
            $psScope = if ($Action.power_source) { ([string]$Action.power_source).ToUpperInvariant() } else { 'AC' }
            $entry.target = "$($Action.subgroup)/$($Action.setting) ($psScope)"
            $entry.before = [ordered]@{ state = 'present' }
            $entry.after = [ordered]@{ state = 'present'; seconds = [int]$Action.seconds }
            $entry.preconditions = @([ordered]@{ code = 'SAFETY_GUARD'; passed = $true })
        }
        'disable_wake_device' {
            $dev = [string]$Action.device_name
            $entry.target = $dev
            $armed = @(& powercfg.exe /devicequery wake_armed 2>$null | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '^NONE$' })
            $isArmed = $armed -contains $dev
            $entry.before = [ordered]@{ state = $(if ($isArmed) { 'present' } else { 'unknown' }) }
            $entry.after = [ordered]@{ state = 'disabled' }
            $entry.preconditions = @([ordered]@{ code = 'SAFETY_GUARD'; passed = $true })
        }
        'set_service_manual' {
            $svcName = [string]$Action.service_name
            $svc = Get-CimInstance Win32_Service -Filter ("Name='" + $svcName.Replace("'", "''") + "'") -ErrorAction SilentlyContinue
            $entry.target = "Service:$svcName"
            if (-not $svc) {
                $entry.status = 'BLOCKED'; $entry.reason_code = 'SERVICE_NOT_FOUND'
                $entry.preconditions = @([ordered]@{ code = 'SERVICE_EXISTS'; passed = $false })
                return $entry
            }
            $entry.before = [ordered]@{ state = 'present'; start_mode = [string]$svc.StartMode; service_state = [string]$svc.State }
            $entry.after = [ordered]@{ state = 'present'; start_mode = 'Manual' }
            $entry.preconditions = @([ordered]@{ code = 'SERVICE_EXISTS'; passed = $true })
        }
        'disable_scheduled_task' {
            $tp = [string]$Action.task_path
            $tn = [string]$Action.task_name
            $task = Get-ScheduledTask -TaskPath $tp -TaskName $tn -ErrorAction SilentlyContinue
            $entry.target = "Task:$tp$tn"
            if (-not $task) {
                $entry.status = 'BLOCKED'; $entry.reason_code = 'TASK_NOT_FOUND'
                $entry.preconditions = @([ordered]@{ code = 'TASK_EXISTS'; passed = $false })
                return $entry
            }
            $entry.before = [ordered]@{ state = 'present'; task_state = [string]$task.State }
            $entry.after = [ordered]@{ state = 'disabled' }
            $entry.preconditions = @([ordered]@{ code = 'TASK_EXISTS'; passed = $true })
        }
        'admin_deep_audit' {
            $entry.target = 'powercfg /sleepstudy + /requests + /waketimers + thermals'
            $entry.before = [ordered]@{ state = 'unknown' }
            $entry.after = [ordered]@{ state = 'present' }
            $entry.preconditions = @([ordered]@{ code = 'READ_ONLY_ELEVATED_AUDIT'; passed = $true })
        }
    }
    return $entry
}

function New-PerfDesktopRun([string]$Id, [string]$Hash, [string]$Reason, [string]$Status = 'REJECTED') {
    return [ordered]@{
        schema_version = 1; domain = 'perf'; run_id = $Id; preview_id = $Id; plan_sha256 = $Hash
        created_at = [DateTime]::UtcNow.ToString('o'); status = $Status; reason_code = $Reason
        phases = @(); steps = @(); rollback = [ordered]@{ availability = 'none' }
        quarantine_items = @(); summary = [ordered]@{ quarantined_bytes = 0; purged_item_bytes = 0 }
    }
}

if ($Mode -ne 'Preview' -and $RunId -cnotmatch '^[0-9a-f]{32}$') { throw 'INVALID_RUN_ID' }
Assert-DesktopRunPath $OutJson
if (Test-Path -LiteralPath $OutJson -ErrorAction Stop) { throw 'RESULT_ALREADY_EXISTS' }
if ($Mode -in @('Execute', 'Undo')) {
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'USER_CONTEXT_REQUIRED' }
}

if ($Mode -eq 'Preview') {
    $id = [guid]::NewGuid().ToString('N')
    $preview = [ordered]@{
        schema_version = 1
        domain         = 'perf'
        preview_id     = $id
        plan_sha256    = ''
        approvable     = $false
        reason_code    = ''
        actions        = @()
    }
    try {
        Assert-PlainPath $PlanPath
        $bytes = [IO.File]::ReadAllBytes($PlanPath)
        $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
        $preview.plan_sha256 = $hash
        $plan = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
        $rawActions = @($plan.actions)
        if ($rawActions.Count -eq 0) { throw 'EMPTY_PLAN' }
        $inspected = @()
        $idx = 0
        foreach ($act in $rawActions) {
            $idx++
            $inspected += Inspect-PerfAction $act $idx
        }
        foreach ($action in $inspected) {
            if ($action.scope -eq 'admin' -and $action.status -eq 'READY') {
                $action.status = 'BLOCKED'
                $action.reason_code = 'TRUSTED_ADMIN_ENTRY_REQUIRED'
            }
        }
        $preview.actions = $inspected
        $blocked = @($inspected | Where-Object { $_.status -ne 'READY' })
        if ($blocked.Count -gt 0) {
            $preview.approvable = $false
            $preview.reason_code = [string]$blocked[0].reason_code
            exit (Save-Result $OutJson $preview 2)
        }
        $dir = Join-Path $LogDir "desktop-previews/$id"
        $null = [IO.Directory]::CreateDirectory($dir)
        [IO.File]::WriteAllBytes((Join-Path $dir 'plan.json'), $bytes)
        $preview.approvable = $true
        Write-AtomicPlanJson (Join-Path $dir 'preview.json') $preview -NoClobber
        exit (Save-Result $OutJson $preview 0)
    } catch {
        $preview.reason_code = Get-FailureCode $_ 'PERF_PREVIEW_FAILED'
        exit (Save-Result $OutJson $preview 2)
    }
}

$files = Get-DesktopRunFiles $LogDir $RunId
if ($Mode -eq 'Query') {
    try {
        $view = Get-DesktopRunView $files 'perf' $RunId ${function:New-PerfDesktopRun} {
            param($Run, $Manifest)
            Update-PerfRecoveredSteps $Run $files
        }
        exit (Save-Result $OutJson $view 0)
    } catch {
        $reason = Get-FailureCode $_ 'RUN_UNAVAILABLE'
        $observation = if ($reason -ceq 'RUN_ACTIVE') { 'ACTIVE' } else { 'NEEDS_VERIFICATION' }
        $view = New-DesktopRunFallback $files 'perf' $RunId ${function:New-PerfDesktopRun} $reason $observation
        exit (Save-Result $OutJson $view 0)
    }
}

$lock = $null
$mutationLock = $null
$snapshot = $null
$run = New-PerfDesktopRun $RunId $PlanSha256 ''
try {
    if ($Mode -eq 'Execute') {
        if (-not $ConfirmedByUser) { throw 'CONFIRMATION_REQUIRED' }
        $prevDir = [IO.Path]::GetDirectoryName($files.lock)
        $planFile = Join-Path $prevDir 'plan.json'
        $mutationLock = Open-DesktopWriteLock (Join-Path $LogDir 'desktop-perf-mutation.lock')
        $lock = Open-DesktopWriteLock $files.lock
        Assert-DesktopApprovalUnused $files
        Assert-DesktopRunPath $planFile
        $snapshot = [IO.File]::Open($planFile, 'Open', 'Read', 'Read')
        $buffer = [IO.MemoryStream]::new()
        try { $snapshot.CopyTo($buffer); $bytes = $buffer.ToArray() }
        finally { $buffer.Dispose() }
        $hash = Get-PerfBytesHash $bytes
        $preview = Read-DesktopRunJson (Join-Path $prevDir 'preview.json')
        if ($preview.schema_version -ne 1 -or $preview.domain -cne 'perf' -or $preview.preview_id -cne $RunId -or
            -not $preview.approvable -or $preview.plan_sha256 -cne $hash -or $PlanSha256 -cne $hash) { throw 'PREVIEW_CHANGED' }

        $plan = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF) | ConvertFrom-Json
        $fresh = @(for ($i = 0; $i -lt $plan.actions.Count; $i++) { Inspect-PerfAction $plan.actions[$i] ($i + 1) })
        if (@($fresh | Where-Object scope -eq 'admin').Count) { throw 'TRUSTED_ADMIN_ENTRY_REQUIRED' }
        if (-not $fresh.Count -or @($fresh | Where-Object status -ne 'READY').Count -or
            (ConvertTo-Json -InputObject $fresh -Depth 16 -Compress) -cne (ConvertTo-Json -InputObject $preview.actions -Depth 16 -Compress)) {
            throw 'TARGET_CHANGED'
        }

        $run.status = 'RUNNING'
        $run.approval = @{ preview_id = $RunId; plan_sha256 = $PlanSha256; permanent_confirmed = $false }
        $run.phases = @([ordered]@{ scope = 'user'; status = 'RUNNING' })
        $run.steps = @($fresh | ForEach-Object {
            [ordered]@{ step_id = $_.step_id; type = $_.type; target = $_.target; scope = 'user'; status = 'NOT_RUN'; reversible = $_.reversible }
        })
        Start-DesktopRun $files $run
        $context = @{ run = $run; files = $files; preview = $preview; expected = @{} }
        $nativeRoot = Join-Path ([IO.Path]::GetDirectoryName($files.manifest)) 'native'
        $nativeFailed = $false
        try {
            & (Join-Path $PSScriptRoot 'invoke-perf-plan.ps1') -PlanPath $planFile -Execute -ConfirmedByUser -RunsRoot $nativeRoot -AllowFixtureTargets:$AllowFixtureTargets -OnDesktopUserStep {
                param($Index, $Status, $Action, $NativeDir)
                Save-PerfDesktopStep $context $Index $Status $Action $NativeDir
            } | Out-Null
        } catch {
            $nativeFailed = $true
            $run.reason_code = Get-FailureCode $_ 'NATIVE_STEP_FAILED'
        }
        if ($nativeFailed) {
            Update-PerfRecoveredSteps $run $files
            $run.phases[0].status = if ($run.rollback.availability -eq 'unknown') { 'INTERRUPTED' } else { 'FAILED' }
        } else { $run.phases[0].status = 'SUCCEEDED' }
        $run.status = Get-PlanRunOutcome $run.phases $run.steps
        Write-AtomicPlanJson $files.manifest $run
        exit (Save-Result $OutJson $run $(if ($run.status -eq 'SUCCEEDED') { 0 } else { 1 }))
    }

    $mutationLock = Open-DesktopWriteLock (Join-Path $LogDir 'desktop-perf-mutation.lock')
    $run = Read-DesktopRunJson $files.manifest
    if ($run.schema_version -ne 1) { exit (Save-Result $OutJson $run 2) }
    $lock = Open-DesktopWriteLock (Get-DesktopRunLockPath $files $run) -Existing
    $run = Read-DesktopRunJson $files.manifest
    Assert-DesktopRecordedRun $files $run 'perf' $RunId
    if (@($run.steps | Where-Object scope -ne 'user').Count) { throw 'TRUSTED_ADMIN_ENTRY_REQUIRED' }
    Set-DesktopRunStopped $run
    Update-PerfRecoveredSteps $run $files
    if ($run.rollback.availability -eq 'unknown') {
        $run.undo_status = 'NEEDS_ATTENTION'
        exit (Save-Result $OutJson $run 1)
    }
    $run.undo_status = 'RUNNING'
    Write-AtomicPlanJson $files.manifest $run
    $conflict = $false
    foreach ($i in @(Get-PlanUndoOrder $run.steps)) {
        $step = $run.steps[$i]
        try {
            $evidence = Get-PerfUndoEvidence $run ($i + 1) $files
            $checkpoint = Get-PerfUndoCheckpoint $evidence
            if ($checkpoint -notin @('applied', 'recoverable')) { throw 'UNDO_TARGET_CHANGED' }
            $step.status = 'UNDO_PREPARED'
            Write-AtomicPlanJson $files.manifest $run
            Restore-PerfDesktopStep $evidence
            $step.status = 'UNDONE'
            $null = $step.Remove('undo_reason_code')
        } catch {
            if ($step.status -ne 'UNDO_PREPARED') { $step.status = 'UNDO_CONFLICT' }
            $step.undo_reason_code = Get-FailureCode $_ 'PERF_UNDO_FAILED'
            $conflict = $true
        }
        Write-AtomicPlanJson $files.manifest $run
        if ($conflict) { break }
    }
    $run.rollback.availability = Get-DesktopRollbackAvailability $run.steps
    $run.undo_status = if ($conflict) { 'NEEDS_ATTENTION' } else { 'SUCCEEDED' }
    Write-AtomicPlanJson $files.manifest $run
    exit (Save-Result $OutJson $run $(if ($conflict) { 1 } else { 0 }))
} catch {
    $reason = Get-FailureCode $_ 'PERF_RUN_UNAVAILABLE'
    if ($Mode -eq 'Execute' -and $run.status -eq 'RUNNING') {
        $run.status = 'INTERRUPTED'
        $run.reason_code = $reason
        $run.rollback.availability = 'unknown'
        } elseif ($Mode -eq 'Undo') {
            $observation = if ($reason -ceq 'RUN_ACTIVE') { 'ACTIVE' } else { 'NEEDS_VERIFICATION' }
            $run = New-DesktopRunFallback $files 'perf' $RunId ${function:New-PerfDesktopRun} $reason $observation
        } else { $run = New-PerfDesktopRun $RunId $PlanSha256 $reason }
    exit (Save-Result $OutJson $run 2)
} finally {
    if ($snapshot) { $snapshot.Dispose() }
    if ($lock) { $lock.Dispose() }
    if ($mutationLock) { $mutationLock.Dispose() }
}
