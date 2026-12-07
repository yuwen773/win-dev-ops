#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Preview', 'Execute', 'Query', 'Undo')][string]$Mode,
    [string]$PlanPath,
    [string]$RunId,
    [string]$PlanSha256,
    [string]$OutJson,
    [string]$LogDir = (Join-Path $env:LOCALAPPDATA 'windows-network-ops\logs'),
    [switch]$ConfirmedByUser
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'net-common.ps1')
. (Join-Path $PSScriptRoot 'plan-journal.ps1')

$script:SupportedTypes = @('save_profile', 'switch_profile', 'clear_user_proxy_env')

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

function Get-ProfilesRoot($Action) {
    if ($Action.profiles_dir) { return [string]$Action.profiles_dir }
    return (Join-Path $env:LOCALAPPDATA 'windows-network-ops\profiles')
}

function Inspect-NetAction($Action, [int]$Index) {
    $t = [string]$Action.type
    $scope = if ($t -eq 'switch_profile') { 'admin' } else { 'user' }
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
    if ($script:SupportedTypes -notcontains $t) {
        $entry.status = 'BLOCKED'
        $entry.reason_code = 'UNSUPPORTED_ACTION_TYPE'
        $entry.preconditions = @([ordered]@{ code = 'SUPPORTED_ACTION'; passed = $false })
        return $entry
    }
    switch ($t) {
        'save_profile' {
            $name = [string]$Action.name
            if ($name -notmatch '^[A-Za-z0-9_-]{1,48}$') {
                $entry.status = 'BLOCKED'; $entry.reason_code = 'INVALID_PROFILE_NAME'
                $entry.preconditions = @([ordered]@{ code = 'VALID_PROFILE_NAME'; passed = $false })
                return $entry
            }
            $profPath = Join-Path (Get-ProfilesRoot $Action) "$name.json"
            $exists = Test-Path -LiteralPath $profPath -PathType Leaf
            $entry.target = $profPath
            $entry.before = [ordered]@{ state = $(if ($exists) { 'present' } else { 'absent' }) }
            $entry.after = [ordered]@{ state = 'present'; profile = $name }
            $entry.preconditions = @([ordered]@{ code = 'VALID_PROFILE_NAME'; passed = $true })
        }
        'switch_profile' {
            $name = [string]$Action.name
            if ($name -notmatch '^[A-Za-z0-9_-]{1,48}$') {
                $entry.status = 'BLOCKED'; $entry.reason_code = 'INVALID_PROFILE_NAME'
                $entry.preconditions = @([ordered]@{ code = 'VALID_PROFILE_NAME'; passed = $false })
                return $entry
            }
            $profPath = Join-Path (Get-ProfilesRoot $Action) "$name.json"
            $exists = Test-Path -LiteralPath $profPath -PathType Leaf
            $entry.target = "NetworkProfile:$name"
            $entry.before = [ordered]@{ state = 'present' }
            $entry.after = [ordered]@{ state = 'present'; profile = $name }
            $entry.preconditions = @([ordered]@{ code = 'PROFILE_EXISTS'; passed = $exists })
            if (-not $exists) {
                $entry.status = 'BLOCKED'; $entry.reason_code = 'PROFILE_NOT_FOUND'
            }
        }
        'clear_user_proxy_env' {
            $keys = @('http_proxy', 'https_proxy', 'all_proxy', 'HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY')
            $found = @($keys | Where-Object { [Environment]::GetEnvironmentVariable($_, 'User') })
            $entry.target = 'HKCU:Environment (*_proxy)'
            $entry.before = [ordered]@{ state = $(if ($found.Count -gt 0) { 'present' } else { 'absent' }); count = $found.Count }
            $entry.after = [ordered]@{ state = 'absent'; count = 0 }
            $entry.preconditions = @([ordered]@{ code = 'USER_PLANE_ONLY'; passed = $true })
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
        domain         = 'network'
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
            $inspected += Inspect-NetAction $act $idx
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
        $preview.reason_code = Get-FailureCode $_ 'NET_PREVIEW_FAILED'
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
        domain           = 'network'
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
        if ($preview.schema_version -ne 1 -or $preview.domain -cne 'network' -or $preview.preview_id -cne $RunId -or
            -not $preview.approvable -or $preview.plan_sha256 -cne $hash -or $PlanSha256 -cne $hash) {
            throw 'PREVIEW_CHANGED'
        }
        Assert-PlainPath (Join-Path $prevDir 'approval.lock')
        $lock = [IO.File]::Open((Join-Path $prevDir 'approval.lock'), 'CreateNew', 'ReadWrite', 'None')
        $plan = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
        $fresh = @(for ($i = 0; $i -lt $plan.actions.Count; $i++) { Inspect-NetAction $plan.actions[$i] ($i + 1) })
        if (@($fresh | Where-Object scope -eq 'admin').Count -gt 0) { throw 'TRUSTED_ADMIN_ENTRY_REQUIRED' }
        if (-not $fresh.Count -or @($fresh | Where-Object status -ne 'READY').Count -gt 0 -or
            (ConvertTo-Json -InputObject $fresh -Depth 16 -Compress) -cne (ConvertTo-Json -InputObject $preview.actions -Depth 16 -Compress)) {
            throw 'TARGET_CHANGED'
        }

        $runDir = Join-Path $LogDir "desktop-runs/$RunId"
        $backupDir = Join-Path $runDir 'backup'
        $null = [IO.Directory]::CreateDirectory($backupDir)
        $runPath = Join-Path $runDir 'run-manifest.json'

        $userActions = @($plan.actions | Where-Object { $_.type -ne 'switch_profile' })
        $adminActions = @($plan.actions | Where-Object { $_.type -eq 'switch_profile' })
        $phases = @()
        if ($userActions.Count -gt 0) { $phases += [ordered]@{ scope = 'user'; status = 'NOT_RUN' } }
        if ($adminActions.Count -gt 0) { $phases += [ordered]@{ scope = 'admin'; status = 'NOT_RUN' } }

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

        $undoUserSteps = New-Object System.Collections.Generic.List[string]
        $undoUserPath = Join-Path $runDir 'undo.ps1'

        $userPhase = $phases | Where-Object { $_.scope -eq 'user' } | Select-Object -First 1
        if ($userPhase) {
            $userPhase.status = 'RUNNING'
            for ($i = 0; $i -lt $plan.actions.Count; $i++) {
                $act = $plan.actions[$i]
                $step = $steps[$i]
                if ($step.scope -ne 'user') { continue }
                $step.status = 'PREPARED'
                Write-AtomicPlanJson $runPath $run
                Emit-Step $RunId $step.step_id 'PREPARED'
                if ($act.type -eq 'save_profile') {
                    $name = [string]$act.name
                    $profRoot = Get-ProfilesRoot $act
                    $null = [IO.Directory]::CreateDirectory($profRoot)
                    $profPath = Join-Path $profRoot "$name.json"
                    $bakPath = Join-Path $backupDir "profile-$($step.step_id).bak.json"
                    $profLit = $profPath.Replace("'", "''")
                    $bakLit = $bakPath.Replace("'", "''")
                    if (Test-Path -LiteralPath $profPath -PathType Leaf) {
                        Copy-Item -LiteralPath $profPath -Destination $bakPath -Force
                        $undoUserSteps.Add("Copy-Item -LiteralPath '$bakLit' -Destination '$profLit' -Force")
                    } else {
                        $undoUserSteps.Add("if (Test-Path -LiteralPath '$profLit' -PathType Leaf) { Remove-Item -LiteralPath '$profLit' -Force }")
                    }
                    Save-PlanUndo -Path $undoUserPath -Header @('#requires -Version 7.0', '$ErrorActionPreference = "Stop"') -Steps $undoUserSteps.ToArray()
                    if ($act.profiles_dir) {
                        $payload = [ordered]@{
                            Name        = $name
                            Description = [string]$act.description
                            SavedAt     = (Get-Date).ToString('o')
                        }
                        Write-AtomicPlanJson $profPath $payload
                    } else {
                        $spArgs = @('-Action', 'Save', '-Name', $name)
                        if ($act.description) { $spArgs += @('-Description', [string]$act.description) }
                        if ($act.add_current_matchers) { $spArgs += '-AddCurrentMatchers' }
                        & (Join-Path $PSScriptRoot 'net-profile.ps1') @spArgs | Out-Null
                    }
                    $step.status = 'APPLIED'
                    $step.undo_ref = 'undo.ps1'
                    Write-AtomicPlanJson $runPath $run
                    Emit-Step $RunId $step.step_id 'APPLIED'
                } elseif ($act.type -eq 'clear_user_proxy_env') {
                    $keys = @('http_proxy', 'https_proxy', 'all_proxy', 'HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY')
                    foreach ($k in $keys) {
                        $val = [Environment]::GetEnvironmentVariable($k, 'User')
                        if ($val) {
                            $vLit = $val.Replace("'", "''")
                            $undoUserSteps.Add("[Environment]::SetEnvironmentVariable('$k', '$vLit', 'User')")
                        }
                    }
                    Save-PlanUndo -Path $undoUserPath -Header @('#requires -Version 7.0', '$ErrorActionPreference = "Stop"') -Steps $undoUserSteps.ToArray()
                    foreach ($k in $keys) {
                        if ([Environment]::GetEnvironmentVariable($k, 'User')) {
                            [Environment]::SetEnvironmentVariable($k, $null, 'User')
                        }
                    }
                    $step.status = 'APPLIED'
                    $step.undo_ref = 'undo.ps1'
                    Write-AtomicPlanJson $runPath $run
                    Emit-Step $RunId $step.step_id 'APPLIED'
                }
            }
            $userPhase.status = 'SUCCEEDED'
        }

        $adminPhase = $phases | Where-Object { $_.scope -eq 'admin' } | Select-Object -First 1
        if ($adminPhase) {
            $adminPhase.status = 'RUNNING'
            $undoAdminPath = Join-Path $runDir 'undo_admin.ps1'
            $act = $adminActions[0]
            $step = $steps | Where-Object { $_.scope -eq 'admin' } | Select-Object -First 1
            Emit-Step $RunId $step.step_id 'PREPARED'
            $netProfileScript = Join-Path $PSScriptRoot 'net-profile.ps1'
            $extra = @('-Action', 'Switch', '-Name', [string]$act.name, '-Execute', '-ConfirmedByUser', '-PreUndoFile', "`"$undoAdminPath`"", '-Elevated')
            $code = Invoke-ElevatedScript $netProfileScript $extra
            if ($code -eq 0 -or $code -eq 4) {
                $adminPhase.status = if ($code -eq 4) { 'PARTIAL' } else { 'SUCCEEDED' }
                $step.status = 'APPLIED'
                if (Test-Path -LiteralPath $undoAdminPath -PathType Leaf) { $step.undo_ref = 'undo_admin.ps1' }
                Emit-Step $RunId $step.step_id 'APPLIED'
            } elseif ($code -eq 1223) {
                $adminPhase.status = 'CANCELLED'
                $run.reason_code = 'UAC_CANCELLED'
            } else {
                $adminPhase.status = 'FAILED'
                $run.reason_code = 'NET_SWITCH_FAILED'
                $step.status = 'FAILED'
                Emit-Step $RunId $step.step_id 'FAILED'
            }
        }

        $anyApplied = @($steps | Where-Object { $_.status -eq 'APPLIED' }).Count -gt 0
        if ($adminPhase -and $adminPhase.status -eq 'CANCELLED') {
            $run.status = if ($anyApplied) { 'PARTIAL' } else { 'CANCELLED' }
        } elseif ($adminPhase -and $adminPhase.status -eq 'FAILED') {
            $run.status = if ($anyApplied) { 'PARTIAL' } else { 'FAILED' }
        } elseif ($adminPhase -and $adminPhase.status -eq 'PARTIAL') {
            $run.status = 'PARTIAL'
            $run.reason_code = 'DEFERRED_IP_CHANGE'
        } else {
            $run.status = 'SUCCEEDED'
        }
        $run.rollback.availability = Compute-RollbackAvailability $steps
        Write-AtomicPlanJson $runPath $run
        exit (Save-Result $OutJson $run $(if ($run.status -eq 'SUCCEEDED') { 0 } else { 1 }))
    } catch {
        $run.reason_code = Get-FailureCode $_ 'NET_EXECUTION_FAILED'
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
        if ($run.schema_version -ne 1 -or $run.domain -cne 'network' -or $run.run_id -cne $RunId -or $run.preview_id -cne $RunId) {
            $run = $null
            throw 'RUN_RECORD_INVALID'
        }
        $adminSteps = @($run.steps | Where-Object { $_.scope -eq 'admin' -and $_.status -eq 'APPLIED' -and $_.undo_ref })
        if ($adminSteps.Count -gt 0) { throw 'TRUSTED_ADMIN_ENTRY_REQUIRED' }

        $userSteps = @($run.steps | Where-Object { $_.scope -eq 'user' -and $_.status -eq 'APPLIED' -and $_.undo_ref })
        if ($userSteps.Count -gt 0) {
            $undoUserPath = Join-Path $runDir ([string]$userSteps[0].undo_ref)
            if ([string]$userSteps[0].undo_ref -cnotmatch '^undo\.ps1$') { throw 'UNDO_RECORD_INVALID' }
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
        $run.reason_code = Get-FailureCode $_ 'NET_UNDO_FAILED'
        Write-AtomicPlanJson $runPath $run
        exit (Save-Result $OutJson $run 1)
    } finally {
        if ($lock) { $lock.Dispose() }
    }
}
