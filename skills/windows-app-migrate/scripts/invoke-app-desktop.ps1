#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Preview', 'Execute', 'Query', 'Undo')][string]$Mode,
    [string]$PlanPath,
    [string]$RunId,
    [string]$PlanSha256,
    [string]$OutJson,
    [string]$LogDir = (Join-Path $env:LOCALAPPDATA 'windows-app-migrate\logs'),
    [switch]$ConfirmedByUser
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'app-common.ps1')
. (Join-Path $PSScriptRoot 'plan-journal.ps1')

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

function Invoke-ElevatedScript {
    throw 'TRUSTED_ADMIN_ENTRY_REQUIRED'
}

function Test-ProtectedAppRoot([string]$Path) {
    return ($Path -match '(?i)^[A-Z]:\\Windows(\\|$)|(?i)\\Program Files\\WindowsApps(\\|$)')
}

function Compute-RollbackAvailability($Steps) {
    $applied = @($Steps | Where-Object { $_.status -eq 'APPLIED' })
    if ($applied.Count -eq 0) { return 'none' }
    $rev = @($applied | Where-Object { $_.reversible -eq $true })
    if ($rev.Count -eq 0) { return 'none' }
    if ($rev.Count -eq $applied.Count) { return 'full' }
    return 'partial'
}

function Assert-DesktopAppPaths($Plan) {
    foreach ($path in @($Plan.sourceRoot, $Plan.targetDir)) {
        if ($path -isnot [string] -or $path -notmatch '^[A-Za-z]:\\.+' -or
            $path.Substring(3) -match '[:*?"<>|/\x00-\x1f]' -or
            [IO.Path]::GetFullPath($path).TrimEnd('\') -cne $path.TrimEnd('\') -or
            (Test-ProtectedAppRoot $path)) { throw 'PROTECTED_OS_FOLDER' }
        foreach ($segment in $path.Substring(3).TrimEnd('\').Split('\')) {
            if (-not $segment -or $segment.EndsWith('.') -or $segment.EndsWith(' ')) { throw 'INVALID_APP_PATH' }
        }
        Assert-PlainPath $path
    }
    $source = $Plan.sourceRoot.TrimEnd('\')
    $target = $Plan.targetDir.TrimEnd('\')
    if ([IO.Path]::GetPathRoot($target) -ine [IO.Path]::GetPathRoot($source) -or
        $target -ieq $source -or $source.StartsWith("$target\", 'OrdinalIgnoreCase')) { throw 'INVALID_APP_TARGET' }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($name in @($Plan.moveFiles | Where-Object { $_ }) + @($Plan.moveDirs | Where-Object { $_ })) {
        if ($name -isnot [string] -or $name -match '[\\/:*?"<>|\x00-\x1f]' -or
            $name.EndsWith('.') -or $name.EndsWith(' ') -or -not $seen.Add($name)) { throw 'INVALID_APP_MEMBER' }
        Assert-PlainPath (Join-Path $source $name)
    }
    if (-not $seen.Count) { throw 'EMPTY_PLAN' }
    if ($Plan.textRewrites -or $Plan.hkcuRegistry -or $Plan.hklmRegistry -or $Plan.shortcuts -or
        $Plan.sparseAppx -or $Plan.firewallRules) { throw 'UNSUPPORTED_DESKTOP_POINTER_REMAP' }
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
        domain         = 'apps'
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
        if (-not $plan.name -or -not $plan.sourceRoot -or -not $plan.targetDir) { throw 'INVALID_APP_PLAN' }

        $srcNorm = ([string]$plan.sourceRoot).TrimEnd('\')
        $dstNorm = ([string]$plan.targetDir).TrimEnd('\')
        $moveFiles = @($plan.moveFiles | Where-Object { $_ })
        $moveDirs = @($plan.moveDirs | Where-Object { $_ })
        $hklmList = if ($plan.hklmRegistry) { @($plan.hklmRegistry) } else { @() }
        $fwList = if ($plan.firewallRules) { @($plan.firewallRules) } else { @() }
        $shortcutList = if ($plan.shortcuts) { @($plan.shortcuts) } else { @() }
        $needsAdmin = ($hklmList.Count -gt 0 -or $fwList.Count -gt 0 -or
            @($shortcutList | Where-Object { [string]$_.path -match '(?i)^[A-Z]:\\(ProgramData|Users\\Public)\\' }).Count -gt 0)

        $action = [ordered]@{
            step_id                         = '1'
            type                            = 'relocate_app'
            target                          = "$srcNorm -> $dstNorm ($($moveFiles.Count) files, $($moveDirs.Count) dirs)"
            before                          = [ordered]@{ state = 'present'; source_root = $srcNorm; file_count = $moveFiles.Count; dir_count = $moveDirs.Count }
            after                           = [ordered]@{ state = 'present'; target_dir = $dstNorm }
            scope                           = 'user'
            risk                            = 'reversible'
            reversible                      = $true
            requires_permanent_confirmation = $false
            preconditions                   = @()
            status                          = 'READY'
            reason_code                     = ''
        }

        if ((Test-ProtectedAppRoot $srcNorm) -or (Test-ProtectedAppRoot $dstNorm)) {
            $action.status = 'BLOCKED'
            $action.reason_code = 'PROTECTED_OS_FOLDER'
            $action.preconditions = @([ordered]@{ code = 'OS_FOLDER_GUARD'; passed = $false })
            $preview.actions = @($action)
            $preview.reason_code = 'PROTECTED_OS_FOLDER'
            exit (Save-Result $OutJson $preview 2)
        }

        Assert-DesktopAppPaths $plan

        try {
            & (Join-Path $PSScriptRoot 'invoke-app-relocate.ps1') -PlanPath $PlanPath | Out-Null
            $action.preconditions = @(
                [ordered]@{ code = 'OS_FOLDER_GUARD'; passed = $true },
                [ordered]@{ code = 'NEIGHBOR_AND_HANDLE_PREFLIGHT'; passed = $true }
            )
        } catch {
            $msg = $_.Exception.Message
            $code = if ($msg -match 'NEIGHBOR SAFETY GUARD') { 'NEIGHBOR_COLLISION_BLOCKED' }
                    elseif ($msg -match 'TargetDir already exists') { 'TARGET_ALREADY_EXISTS' }
                    elseif ($msg -match 'PRE-FLIGHT BLOCKED') { 'PROCESS_OR_HANDLE_LOCKED' }
                    else { 'APP_PREFLIGHT_FAILED' }
            $action.status = 'BLOCKED'
            $action.reason_code = $code
            $action.preconditions = @([ordered]@{ code = 'NEIGHBOR_AND_HANDLE_PREFLIGHT'; passed = $false })
            $preview.actions = @($action)
            $preview.reason_code = $code
            exit (Save-Result $OutJson $preview 2)
        }

        $actions = @($action)
        if ($needsAdmin) {
            $actions += [ordered]@{
                step_id                         = '2'
                type                            = 'remap_app_admin_pointers'
                target                          = "HKLM/Public .lnk/Firewall -> $dstNorm"
                before                          = [ordered]@{ state = 'present' }
                after                           = [ordered]@{ state = 'present'; target_dir = $dstNorm }
                scope                           = 'admin'
                risk                            = 'reversible'
                reversible                      = $true
                requires_permanent_confirmation = $false
                preconditions                   = @([ordered]@{ code = 'NEIGHBOR_AND_HANDLE_PREFLIGHT'; passed = $true })
                status                          = 'BLOCKED'
                reason_code                     = 'TRUSTED_ADMIN_ENTRY_REQUIRED'
            }
        }
        $preview.actions = $actions
        if ($needsAdmin) {
            $preview.reason_code = 'TRUSTED_ADMIN_ENTRY_REQUIRED'
            exit (Save-Result $OutJson $preview 2)
        }
        $dir = Join-Path $LogDir "desktop-previews/$id"
        $null = [IO.Directory]::CreateDirectory($dir)
        [IO.File]::WriteAllBytes((Join-Path $dir 'plan.json'), $bytes)
        $preview.approvable = $true
        Write-AtomicPlanJson (Join-Path $dir 'preview.json') $preview -NoClobber
        exit (Save-Result $OutJson $preview 0)
    } catch {
        $preview.reason_code = Get-FailureCode $_ 'APP_PREVIEW_FAILED'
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
        domain           = 'apps'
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
        if ($preview.schema_version -ne 1 -or $preview.domain -cne 'apps' -or $preview.preview_id -cne $RunId -or
            -not $preview.approvable -or $preview.plan_sha256 -cne $hash -or $PlanSha256 -cne $hash) {
            throw 'PREVIEW_CHANGED'
        }
        Assert-PlainPath (Join-Path $prevDir 'approval.lock')
        $lock = [IO.File]::Open((Join-Path $prevDir 'approval.lock'), 'CreateNew', 'ReadWrite', 'None')
        $plan = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
        Assert-DesktopAppPaths $plan
        if (@($preview.actions | Where-Object scope -eq 'admin').Count -gt 0) { throw 'TRUSTED_ADMIN_ENTRY_REQUIRED' }
        & (Join-Path $PSScriptRoot 'invoke-app-relocate.ps1') -PlanPath $planFile | Out-Null

        $runDir = Join-Path $LogDir "desktop-runs/$RunId"
        $nativeRun = Join-Path $runDir 'native'
        $null = [IO.Directory]::CreateDirectory($runDir)
        $runPath = Join-Path $runDir 'run-manifest.json'

        $hasAdmin = @($preview.actions | Where-Object { $_.scope -eq 'admin' }).Count -gt 0
        $phases = @([ordered]@{ scope = 'user'; status = 'NOT_RUN' })
        if ($hasAdmin) { $phases += [ordered]@{ scope = 'admin'; status = 'NOT_RUN' } }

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

        Emit-Step $RunId '1' 'PREPARED'
        & (Join-Path $PSScriptRoot 'invoke-app-relocate.ps1') -PlanPath $planFile -Execute -ConfirmedByUser -RunRootOverride $nativeRun | Out-Null

        $phases[0].status = 'SUCCEEDED'
        $steps[0].status = 'APPLIED'
        $steps[0].undo_ref = 'native/undo.ps1'
        Emit-Step $RunId '1' 'APPLIED'

        if ($hasAdmin) {
            $adminScript = Join-Path $nativeRun 'admin_step.ps1'
            $phases[1].status = 'RUNNING'
            Emit-Step $RunId '2' 'PREPARED'
            $code = if (Test-IsAdmin) {
                0
            } elseif (Test-Path -LiteralPath $adminScript -PathType Leaf) {
                Invoke-ElevatedScript $adminScript
            } else {
                1
            }
            if ($code -eq 0) {
                $phases[1].status = 'SUCCEEDED'
                $steps[1].status = 'APPLIED'
                $steps[1].undo_ref = 'native/undo_admin.ps1'
                Emit-Step $RunId '2' 'APPLIED'
            } elseif ($code -eq 1223) {
                $phases[1].status = 'CANCELLED'
                $run.reason_code = 'UAC_CANCELLED'
            } else {
                $phases[1].status = 'FAILED'
                $steps[1].status = 'FAILED'
                $run.reason_code = 'ADMIN_STEP_FAILED'
                Emit-Step $RunId '2' 'FAILED'
            }
        }

        if (-not $hasAdmin -or $phases[1].status -eq 'SUCCEEDED') {
            & (Join-Path $PSScriptRoot 'verify-relocation.ps1') -RunDir $nativeRun | Out-Null
            $run.status = 'SUCCEEDED'
        } else {
            $run.status = 'PARTIAL'
        }
        $run.rollback.availability = Compute-RollbackAvailability $steps
        Write-AtomicPlanJson $runPath $run
        exit (Save-Result $OutJson $run $(if ($run.status -eq 'SUCCEEDED') { 0 } else { 1 }))
    } catch {
        $run.reason_code = Get-FailureCode $_ 'APP_EXECUTION_FAILED'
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
        if ($run.schema_version -ne 1 -or $run.domain -cne 'apps' -or $run.run_id -cne $RunId -or $run.preview_id -cne $RunId) {
            $run = $null
            throw 'RUN_RECORD_INVALID'
        }
        $adminSteps = @($run.steps | Where-Object { $_.scope -eq 'admin' -and $_.status -eq 'APPLIED' -and $_.undo_ref })
        if ($adminSteps.Count -gt 0) { throw 'TRUSTED_ADMIN_ENTRY_REQUIRED' }

        $userSteps = @($run.steps | Where-Object { $_.scope -eq 'user' -and $_.status -eq 'APPLIED' -and $_.undo_ref })
        if ($userSteps.Count -gt 0) {
            $undoUserPath = Join-Path $runDir ([string]$userSteps[0].undo_ref)
            if ([string]$userSteps[0].undo_ref -cnotmatch '^native/undo\.ps1$') { throw 'UNDO_RECORD_INVALID' }
            Assert-PlainPath $undoUserPath
            & $undoUserPath -ConfirmUndo | Out-Null
            foreach ($s in $userSteps) { $s.status = 'UNDONE' }
        }

        $run.rollback.availability = Compute-RollbackAvailability $run.steps
        $run.undo_status = if ($hadProblem) { 'NEEDS_ATTENTION' } else { 'SUCCEEDED' }
        Write-AtomicPlanJson $runPath $run
        exit (Save-Result $OutJson $run $(if ($hadProblem) { 1 } else { 0 }))
    } catch {
        if (-not $run) { throw }
        $run.undo_status = 'NEEDS_ATTENTION'
        $run.reason_code = Get-FailureCode $_ 'APP_UNDO_FAILED'
        Write-AtomicPlanJson $runPath $run
        exit (Save-Result $OutJson $run 1)
    } finally {
        if ($lock) { $lock.Dispose() }
    }
}
