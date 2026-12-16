#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Preview', 'Execute', 'Query', 'Undo')][string]$Mode,
    [string]$PlanPath,
    [string]$RunId,
    [string]$PlanSha256,
    [string]$OutJson,
    [string]$LogDir = (Join-Path $env:LOCALAPPDATA 'windows-env-ops\logs'),
    [switch]$AllowFixtureTargets,
    [switch]$ConfirmedByUser
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'env-common.ps1')
. (Join-Path $PSScriptRoot 'plan-journal.ps1')

$script:SupportedTypes = @(
    'set_env_var',
    'remove_env_var',
    'path_remove_entry',
    'path_add_entry',
    'set_git_config',
    'disable_windowsapps_python_stub',
    'set_long_paths',
    'set_developer_mode'
)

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
    Assert-PlainPath $Path
    $parent = Split-Path -Path $Path -Parent
    if ($parent) { $null = [IO.Directory]::CreateDirectory($parent) }
    Write-AtomicPlanJson $Path $Payload
    return $Code
}

function Emit-Step([string]$Id, [string]$StepId, [string]$Status) {
    $line = ([ordered]@{ run_id = $Id; step_id = $StepId; status = $Status } | ConvertTo-Json -Compress)
    Write-Output "WIN_DEV_OPS_STEP $line"
}

function Get-FailureCode($Err, [string]$Fallback) {
    if ($Err.Exception.Message -cmatch '^[A-Z0-9_]+$') { return $Err.Exception.Message }
    return $Fallback
}

function Get-EnvScope($Action) {
    $t = [string]$Action.type
    if ($t -in @('set_long_paths', 'set_developer_mode')) { return 'admin' }
    if ($t -in @('set_env_var', 'remove_env_var', 'path_remove_entry', 'path_add_entry')) {
        $sc = if ($Action.scope) { [string]$Action.scope } else { 'User' }
        if ($sc -ieq 'Machine') { return 'admin' }
    }
    return 'user'
}

function Inspect-EnvAction($Action, [int]$Index) {
    $t = [string]$Action.type
    $scope = Get-EnvScope $Action
    $entry = [ordered]@{
        step_id                         = [string]$Index
        type                            = $t
        target                          = $t
        before                          = [ordered]@{ state = 'unknown' }
        after                           = [ordered]@{ state = 'unknown' }
        scope                           = $scope
        risk                            = 'reversible'
        reversible                      = $true
        requires_permanent_confirmation = $false
        preconditions                   = @()
        status                          = 'READY'
        reason_code                     = ''
    }
    if ($script:BlockedActionTypes -contains $t) {
        $entry.status = 'BLOCKED'
        $entry.reason_code = 'HARD_REFUSED_POLICY'
        $entry.preconditions = @([ordered]@{ code = 'ENV_SAFETY_GUARD'; passed = $false })
        return $entry
    }
    if ($script:SupportedTypes -notcontains $t) {
        $entry.status = 'BLOCKED'
        $entry.reason_code = 'UNSUPPORTED_ACTION_TYPE'
        $entry.preconditions = @([ordered]@{ code = 'SUPPORTED_ACTION'; passed = $false })
        return $entry
    }
    if ($t -in @('set_env_var', 'remove_env_var') -and
        ($Action.name -notmatch '^[\p{L}_][\p{L}\p{N}_.()-]*$' -or $Action.name -ieq 'Path' -or
         ($Action.kind -and $Action.kind -cnotin @('String', 'ExpandString')))) {
        $entry.status = 'BLOCKED'
        $entry.reason_code = 'ENV_SAFETY_GUARD'
        return $entry
    }

    if (-not $AllowFixtureTargets -and ($Action.registry_root -or $Action.git_config_file -or $Action.windowsapps_dir)) {
        $entry.status = 'BLOCKED'
        $entry.reason_code = 'FIXTURE_TARGET_FORBIDDEN'
        $entry.preconditions = @([ordered]@{ code = 'ENV_SAFETY_GUARD'; passed = $false })
        return $entry
    }
    $regScope = if ($Action.scope) { [string]$Action.scope } else { 'User' }
    $overrideReg = if ($Action.registry_root) { [string]$Action.registry_root } else { $null }

    switch ($t) {
        'set_env_var' {
            $name = [string]$Action.name
            $val = [string]$Action.value
            $redacted = Test-IsSecretEnvName $name
            $prev = Get-RegistryEnvEntry -Scope $regScope -Name $name -OverrideRegistryRoot $overrideReg
            $entry.target = "${regScope}:$name"
            $entry.before = [ordered]@{ state = $(if ($prev.Exists) { 'present' } else { 'absent' }); value = $(if ($redacted) { '<REDACTED>' } else { $prev.RawValue }); kind = $prev.Kind }
            $entry.after = [ordered]@{ state = 'present'; value = $(if ($redacted) { '<REDACTED>' } else { $val }); kind = $(if ($Action.kind) { [string]$Action.kind } else { 'String' }) }
            $entry.preconditions = @([ordered]@{ code = 'ENV_SAFETY_GUARD'; passed = $true })
        }
        'remove_env_var' {
            $name = [string]$Action.name
            $redacted = Test-IsSecretEnvName $name
            $prev = Get-RegistryEnvEntry -Scope $regScope -Name $name -OverrideRegistryRoot $overrideReg
            $entry.target = "${regScope}:$name"
            $entry.before = [ordered]@{ state = $(if ($prev.Exists) { 'present' } else { 'absent' }); value = $(if ($redacted) { '<REDACTED>' } else { $prev.RawValue }) }
            $entry.after = [ordered]@{ state = 'absent' }
            $entry.preconditions = @([ordered]@{ code = 'ENV_SAFETY_GUARD'; passed = $true })
        }
        'path_remove_entry' {
            $targetEntry = [string]$Action.entry
            $entry.target = "${regScope}:Path <- remove $targetEntry"
            if (Test-IsProtectedPathEntry $targetEntry) {
                $entry.status = 'BLOCKED'
                $entry.reason_code = 'PROTECTED_PATH_ENTRY'
                $entry.preconditions = @([ordered]@{ code = 'PROTECTED_PATH_GUARD'; passed = $false })
                return $entry
            }
            $prev = Get-RegistryEnvEntry -Scope $regScope -Name 'Path' -OverrideRegistryRoot $overrideReg
            $entry.before = [ordered]@{ state = $(if ($prev.Exists) { 'present' } else { 'absent' }); kind = $prev.Kind }
            $entry.after = [ordered]@{ state = 'present'; kind = 'ExpandString' }
            $entry.preconditions = @([ordered]@{ code = 'PRESERVE_REG_EXPAND_SZ'; passed = $true })
        }
        'path_add_entry' {
            $newEntry = [string]$Action.entry
            $pos = if ($Action.position) { [string]$Action.position } else { 'append' }
            $prev = Get-RegistryEnvEntry -Scope $regScope -Name 'Path' -OverrideRegistryRoot $overrideReg
            $entry.target = "${regScope}:Path <- $pos $newEntry"
            $entry.before = [ordered]@{ state = $(if ($prev.Exists) { 'present' } else { 'absent' }); kind = $prev.Kind }
            $entry.after = [ordered]@{ state = 'present'; kind = 'ExpandString'; position = $pos }
            $entry.preconditions = @([ordered]@{ code = 'PRESERVE_REG_EXPAND_SZ'; passed = $true })
        }
        'set_git_config' {
            $gKey = [string]$Action.key
            $gVal = [string]$Action.value
            $entry.target = "git:$gKey"
            $entry.before = [ordered]@{ state = 'present' }
            $entry.after = [ordered]@{ state = 'present'; value = $gVal }
            $entry.preconditions = @([ordered]@{ code = 'ENV_SAFETY_GUARD'; passed = $true })
        }
        'disable_windowsapps_python_stub' {
            $an = [string]$Action.alias_name
            $entry.target = "WindowsApps:$an"
            if ($an -notin @('python.exe', 'python3.exe')) {
                $entry.status = 'BLOCKED'
                $entry.reason_code = 'NON_PYTHON_ALIAS_BLOCKED'
                $entry.preconditions = @([ordered]@{ code = 'APPEXECLINK_STUB_GUARD'; passed = $false })
                return $entry
            }
            $stubPath = Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\$an"
            $isStub = $false
            if (Test-Path -LiteralPath $stubPath) {
                $info = Get-AppExecLinkInfo -Path $stubPath
                $isStub = [bool]($info.IsAppExecLink -and $info.IsStoreStub)
            }
            $entry.before = [ordered]@{ state = $(if ($isStub) { 'present' } else { 'absent' }) }
            $entry.after = [ordered]@{ state = 'disabled' }
            $entry.preconditions = @([ordered]@{ code = 'APPEXECLINK_STUB_VERIFIED'; passed = $isStub })
            if (-not $isStub) {
                $entry.status = 'BLOCKED'
                $entry.reason_code = 'NOT_A_VERIFIED_STORE_STUB'
            }
        }
        'set_long_paths' {
            $enabled = if ($null -ne $Action.enabled) { [int]$Action.enabled } else { 1 }
            $cur = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name LongPathsEnabled -ErrorAction SilentlyContinue).LongPathsEnabled
            $entry.target = 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem::LongPathsEnabled'
            $entry.before = [ordered]@{ state = 'present'; enabled = $cur }
            $entry.after = [ordered]@{ state = 'present'; enabled = $enabled }
            $entry.preconditions = @([ordered]@{ code = 'ENV_SAFETY_GUARD'; passed = $true })
        }
        'set_developer_mode' {
            $enabled = if ($null -ne $Action.enabled) { [int]$Action.enabled } else { 1 }
            $cur = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' -Name AllowDevelopmentWithoutDevLicense -ErrorAction SilentlyContinue).AllowDevelopmentWithoutDevLicense
            $entry.target = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock::AllowDevelopmentWithoutDevLicense'
            $entry.before = [ordered]@{ state = 'present'; enabled = $cur }
            $entry.after = [ordered]@{ state = 'present'; enabled = $enabled }
            $entry.preconditions = @([ordered]@{ code = 'ENV_SAFETY_GUARD'; passed = $true })
        }
    }
    return $entry
}

function Invoke-ElevatedScript {
    throw 'TRUSTED_ADMIN_ENTRY_REQUIRED'
}

function Compute-RollbackAvailability($Steps) {
    $applied = @($Steps | Where-Object { $_.status -eq 'APPLIED' })
    if ($applied.Count -eq 0) { return 'none' }
    $rev = @($applied | Where-Object { $_.reversible -eq $true })
    if ($rev.Count -eq 0) { return 'none' }
    if ($rev.Count -eq $applied.Count) { return 'full' }
    return 'partial'
}

if ($Mode -ne 'Preview' -and $RunId -cnotmatch '^[0-9a-f]{32}$') { throw 'INVALID_RUN_ID' }
if ($Mode -in @('Execute', 'Undo')) {
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'USER_CONTEXT_REQUIRED' }
}

if ($Mode -eq 'Preview') {
    $id = [guid]::NewGuid().ToString('N')
    $preview = [ordered]@{
        schema_version = 1
        domain         = 'env'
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
            $inspected += Inspect-EnvAction $act $idx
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
        $preview.reason_code = Get-FailureCode $_ 'ENV_PREVIEW_FAILED'
        exit (Save-Result $OutJson $preview 2)
    }
}

if ($Mode -eq 'Query') {
    $runPath = Join-Path $LogDir "desktop-runs/$RunId/run-manifest.json"
    Assert-PlainPath $runPath
    $manifest = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($runPath)) | ConvertFrom-Json -AsHashtable
    exit (Save-Result $OutJson $manifest 0)
}

if ($Mode -eq 'Execute') {
    $run = [ordered]@{
        schema_version   = 1
        domain           = 'env'
        run_id           = $RunId
        preview_id       = $RunId
        plan_sha256      = $PlanSha256
        created_at       = (Get-Date).ToString('o')
        status           = 'REJECTED'
        reason_code      = ''
        phases           = @()
        steps            = @()
        rollback         = [ordered]@{ availability = 'none' }
        quarantine_items = @()
        summary          = [ordered]@{ quarantined_bytes = 0; purged_item_bytes = 0 }
    }
    $lock = $null
    $snapshot = $null
    $runPath = $null
    try {
        if (-not $ConfirmedByUser) { throw 'CONFIRMATION_REQUIRED' }
        $prevDir = Join-Path $LogDir "desktop-previews/$RunId"
        $planFile = Join-Path $prevDir 'plan.json'
        $prevFile = Join-Path $prevDir 'preview.json'
        Assert-PlainPath $planFile
        Assert-PlainPath $prevFile
        $snapshot = [IO.File]::Open($planFile, 'Open', 'Read', 'Read')
        $buffer = [IO.MemoryStream]::new()
        try {
            $snapshot.CopyTo($buffer)
            $bytes = $buffer.ToArray()
        } finally { $buffer.Dispose() }
        $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
        $preview = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($prevFile)) | ConvertFrom-Json -AsHashtable
        if ($preview.schema_version -ne 1 -or $preview.domain -cne 'env' -or $preview.preview_id -cne $RunId -or
            -not $preview.approvable -or $preview.plan_sha256 -cne $hash -or $PlanSha256 -cne $hash) {
            throw 'PREVIEW_CHANGED'
        }
        Assert-PlainPath (Join-Path $prevDir 'approval.lock')
        $lock = [IO.File]::Open((Join-Path $prevDir 'approval.lock'), 'CreateNew', 'ReadWrite', 'None')
        $plan = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
        $fresh = @(for ($i = 0; $i -lt $plan.actions.Count; $i++) { Inspect-EnvAction $plan.actions[$i] ($i + 1) })
        if (@($fresh | Where-Object scope -eq 'admin').Count -gt 0) { throw 'TRUSTED_ADMIN_ENTRY_REQUIRED' }
        if (-not $fresh.Count -or @($fresh | Where-Object status -ne 'READY').Count -gt 0 -or
            (ConvertTo-Json -InputObject $fresh -Depth 16 -Compress) -cne (ConvertTo-Json -InputObject $preview.actions -Depth 16 -Compress)) {
            throw 'TARGET_CHANGED'
        }

        $runDir = Join-Path $LogDir "desktop-runs/$RunId"
        $nativeRoot = Join-Path $runDir 'native'
        $null = [IO.Directory]::CreateDirectory($nativeRoot)
        $runPath = Join-Path $runDir 'run-manifest.json'

        $userPreview = @($preview.actions | Where-Object { $_.scope -eq 'user' })
        $adminPreview = @($preview.actions | Where-Object { $_.scope -eq 'admin' })
        $phases = @()
        if ($userPreview.Count -gt 0) { $phases += [ordered]@{ scope = 'user'; status = 'NOT_RUN' } }
        if ($adminPreview.Count -gt 0) { $phases += [ordered]@{ scope = 'admin'; status = 'NOT_RUN' } }

        $steps = @()
        foreach ($a in $preview.actions) {
            $steps += [ordered]@{
                step_id    = [string]$a.step_id
                type       = [string]$a.type
                target     = [string]$a.target
                scope      = [string]$a.scope
                status     = 'NOT_RUN'
                reversible = [bool]$a.reversible
            }
        }
        $run.status = 'RUNNING'
        $run.phases = $phases
        $run.steps = $steps
        $run.approval = [ordered]@{ preview_id = $RunId; plan_sha256 = $PlanSha256; permanent_confirmed = $false }
        Write-AtomicPlanJson $runPath $run

        $userPhase = $phases | Where-Object { $_.scope -eq 'user' } | Select-Object -First 1
        $userPhase.status = 'RUNNING'
        Write-AtomicPlanJson $runPath $run
        $nativeFailed = $false
        try {
            & (Join-Path $PSScriptRoot 'invoke-env-plan.ps1') -PlanPath $planFile -Execute -ConfirmedByUser -RunsRoot $nativeRoot | Out-Null
        } catch {
            $nativeFailed = $true
        }
        $subRun = @(Get-ChildItem -LiteralPath $nativeRoot -Directory)
        if ($subRun.Count -ne 1) { throw 'NATIVE_RUN_MISSING' }
        $subName = $subRun[0].Name
        $subPath = $subRun[0].FullName
        for ($i = 0; $i -lt $steps.Count; $i++) {
            $step = $steps[$i]
            $markerPath = Join-Path $subPath ('step-{0:D4}.json' -f ($i + 1))
            if (-not (Test-Path -LiteralPath $markerPath -PathType Leaf)) {
                if (-not $nativeFailed) { throw 'NATIVE_STEP_MISSING' }
                continue
            }
            Assert-PlainPath $markerPath
            $marker = Get-Content -LiteralPath $markerPath -Raw | ConvertFrom-Json
            if ($marker.index -ne $i + 1 -or $marker.type -cne $step.type -or
                $marker.status -cnotin @('PREPARED', 'APPLIED', 'SKIPPED', 'FAILED')) { throw 'NATIVE_STEP_INVALID' }
            $step.status = $marker.status
            if ($step.status -eq 'FAILED' -and (Test-Path -LiteralPath (Join-Path $subPath 'undo.ps1') -PathType Leaf)) {
                $step.status = 'PREPARED'
            }
            if ($step.status -in @('APPLIED', 'PREPARED')) { $step.undo_ref = "native/$subName/undo.ps1" }
            Write-AtomicPlanJson $runPath $run
            Emit-Step $RunId $step.step_id $step.status
        }
        if ($nativeFailed) {
            $userPhase.status = 'FAILED'
            $run.status = Get-PlanRunOutcome $run.phases $run.steps
            $run.reason_code = 'NATIVE_STEP_FAILED'
            $run.rollback.availability = if (@($steps | Where-Object status -eq 'PREPARED').Count) { 'unknown' } else { Compute-RollbackAvailability $steps }
            Write-AtomicPlanJson $runPath $run
            exit (Save-Result $OutJson $run 1)
        }
        $userPhase.status = 'SUCCEEDED'

        $adminPhase = $phases | Where-Object { $_.scope -eq 'admin' } | Select-Object -First 1
        if ($adminPhase) {
            $adminScript = Join-Path $subPath 'apply_admin.ps1'
            $adminPhase.status = 'RUNNING'
            foreach ($s in ($steps | Where-Object { $_.scope -eq 'admin' })) { Emit-Step $RunId $s.step_id 'PREPARED' }
            $exitCode = if (Test-IsAdministrator) {
                & $adminScript | Out-Null; 0
            } elseif (Test-Path -LiteralPath $adminScript -PathType Leaf) {
                Invoke-ElevatedScript $adminScript
            } else {
                1
            }
            if ($exitCode -eq 0) {
                $adminPhase.status = 'SUCCEEDED'
                foreach ($s in ($steps | Where-Object { $_.scope -eq 'admin' })) {
                    $s.status = 'APPLIED'
                    $s.undo_ref = "native/$subName/undo_admin.ps1"
                    Emit-Step $RunId $s.step_id 'APPLIED'
                }
            } elseif ($exitCode -eq 1223) {
                $adminPhase.status = 'CANCELLED'
                $run.reason_code = 'UAC_CANCELLED'
            } else {
                $adminPhase.status = 'FAILED'
                $run.reason_code = 'ADMIN_STEP_FAILED'
                foreach ($s in ($steps | Where-Object { $_.scope -eq 'admin' })) {
                    $s.status = 'FAILED'
                    Emit-Step $RunId $s.step_id 'FAILED'
                }
            }
        }

        $anyApplied = @($steps | Where-Object { $_.status -eq 'APPLIED' }).Count -gt 0
        if ($adminPhase -and $adminPhase.status -eq 'CANCELLED') {
            $run.status = if ($anyApplied) { 'PARTIAL' } else { 'CANCELLED' }
        } elseif ($adminPhase -and $adminPhase.status -eq 'FAILED') {
            $run.status = if ($anyApplied) { 'PARTIAL' } else { 'FAILED' }
        } else {
            $run.status = 'SUCCEEDED'
        }
        $run.rollback.availability = Compute-RollbackAvailability $steps
        Write-AtomicPlanJson $runPath $run
        exit (Save-Result $OutJson $run $(if ($run.status -eq 'SUCCEEDED') { 0 } else { 1 }))
    } catch {
        $run.reason_code = Get-FailureCode $_ 'ENV_EXECUTION_FAILED'
        if ($run.status -eq 'RUNNING') {
            $run.status = 'INTERRUPTED'
            $run.rollback.availability = 'unknown'
            if ($runPath) { Write-AtomicPlanJson $runPath $run }
        }
        exit (Save-Result $OutJson $run 2)
    } finally {
        if ($snapshot) { $snapshot.Dispose() }
        if ($lock) { $lock.Dispose() }
    }
}

if ($Mode -eq 'Undo') {
    $runPath = Join-Path $LogDir "desktop-runs/$RunId/run-manifest.json"
    Assert-PlainPath $runPath
    $runDir = Split-Path -Path $runPath -Parent
    $hadProblem = $false
    $lock = $null
    $run = $null
    try {
        $lockPath = Join-Path $LogDir "desktop-previews/$RunId/approval.lock"
        Assert-PlainPath $lockPath
        $lock = [IO.File]::Open($lockPath, 'Open', 'ReadWrite', 'None')
        $run = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($runPath)) | ConvertFrom-Json -AsHashtable
        if ($run.schema_version -ne 1 -or $run.domain -cne 'env' -or $run.run_id -cne $RunId -or $run.preview_id -cne $RunId) {
            $run = $null
            throw 'RUN_RECORD_INVALID'
        }
        $adminSteps = @($run.steps | Where-Object { $_.scope -eq 'admin' -and $_.status -eq 'APPLIED' -and $_.reversible -eq $true })
        if ($adminSteps.Count -gt 0) { throw 'TRUSTED_ADMIN_ENTRY_REQUIRED' }

        $userSteps = @($run.steps | Where-Object { $_.scope -eq 'user' -and $_.status -eq 'APPLIED' -and $_.reversible -eq $true })
        if ($userSteps.Count -gt 0) {
            $undoUserPath = Join-Path $runDir ([string]$userSteps[0].undo_ref)
            if ([string]$userSteps[0].undo_ref -cnotmatch '^native/[a-zA-Z0-9_-]+/undo\.ps1$') { throw 'UNDO_RECORD_INVALID' }
            Assert-PlainPath $undoUserPath
            & $undoUserPath | Out-Null
            foreach ($s in $userSteps) { $s.status = 'UNDONE' }
        }

        $run.rollback.availability = Compute-RollbackAvailability $run.steps
        $run.undo_status = if ($hadProblem) { 'NEEDS_ATTENTION' } else { 'SUCCEEDED' }
        Write-AtomicPlanJson $runPath $run
        exit (Save-Result $OutJson $run $(if ($hadProblem) { 1 } else { 0 }))
    } catch {
        if (-not $run) { throw }
        $run.undo_status = 'NEEDS_ATTENTION'
        $run.reason_code = Get-FailureCode $_ 'ENV_UNDO_FAILED'
        Write-AtomicPlanJson $runPath $run
        exit (Save-Result $OutJson $run 1)
    } finally {
        if ($lock) { $lock.Dispose() }
    }
}
