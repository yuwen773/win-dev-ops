#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Preview', 'Execute', 'Apply', 'Undo', 'Restore')][string]$Mode,
    [string]$PlanPath,
    [string]$RunId,
    [string]$PlanSha256,
    [string]$OutJson,
    [string]$LogDir = (Join-Path $env:LOCALAPPDATA 'windows-storage-ops\logs'),
    [switch]$ConfirmedByUser
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'plan-journal.ps1')
. (Join-Path $PSScriptRoot 'storage-contract.ps1')

function Test-Administrator {
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-PageFileState {
    $rows = @(Get-CimInstance Win32_PageFileSetting | Sort-Object Name | ForEach-Object {
        [ordered]@{ path = [string]$_.Name; initial_mb = [int]$_.InitialSize; maximum_mb = [int]$_.MaximumSize }
    })
    return [ordered]@{ automatic = [bool](Get-CimInstance Win32_ComputerSystem).AutomaticManagedPagefile; settings = $rows }
}

function Get-AdminStorageAction($Plan) {
    if ($Plan.schema_version -ne 1) { throw 'UNSUPPORTED_PLAN_VERSION' }
    $base = [ordered]@{ step_id = '1'; type = [string]$Plan.type; target = ''; scope = 'admin'; status = 'READY'; reason_code = ''; requires_permanent_confirmation = $false }
    if ($Plan.type -ceq 'set_pagefile') {
        if ($Plan.initial_mb -isnot [long] -and $Plan.initial_mb -isnot [int]) { throw 'INVALID_PAGEFILE_RANGE' }
        if ($Plan.maximum_mb -isnot [long] -and $Plan.maximum_mb -isnot [int]) { throw 'INVALID_PAGEFILE_RANGE' }
        if ($Plan.initial_mb -lt 1024 -or $Plan.maximum_mb -gt 65536 -or $Plan.maximum_mb -lt $Plan.initial_mb) { throw 'INVALID_PAGEFILE_RANGE' }
        $base.target = "$($env:SystemDrive)\pagefile.sys"
        $base.before = [ordered]@{ state = 'present'; pagefile = (Get-PageFileState) }
        $base.after = [ordered]@{ state = 'unknown'; initial_mb = [int]$Plan.initial_mb; maximum_mb = [int]$Plan.maximum_mb; pending_reboot = $true }
        $base.risk = 'reversible'; $base.reversible = $true
        $base.preconditions = @([ordered]@{ code = 'PAGEFILE_CONFIGURATION_MEASURED'; passed = $true })
        return $base
    }
    if ($Plan.type -cne 'compact_vhdx') { throw 'UNSUPPORTED_ADMIN_ACTION' }
    $path = [string]$Plan.path
    if ($path -notmatch '^[A-Za-z]:\\[^:*?"<>|;/\p{C}]+\.vhdx$') { throw 'INVALID_VHDX_PATH' }
    $full = [IO.Path]::GetFullPath($path)
    if ($full -cne $path -or $full.StartsWith("$env:SystemRoot\", 'OrdinalIgnoreCase')) { throw 'PROTECTED_TARGET' }
    Assert-StoragePlainPath $full
    $file = Get-Item -LiteralPath $full -Force
    if ($file.PSIsContainer -or $file.Length -lt 1) { throw 'INVALID_VHDX_PATH' }
    if ($full -match '[^\x20-\x7E]' -and -not (Get-Command Optimize-VHD -ErrorAction SilentlyContinue)) { throw 'UNICODE_REQUIRES_OPTIMIZE_VHD' }
    $base.target = $full
    $base.before = [ordered]@{ state = 'present'; size_bytes = $file.Length; modified_ticks = $file.LastWriteTimeUtc.Ticks }
    $base.after = [ordered]@{ state = 'unknown' }
    $base.risk = 'permanent'; $base.reversible = $false
    $base.preconditions = @([ordered]@{ code = 'VHDX_FILE_MEASURED'; passed = $true })
    return $base
}

function Get-FailureCode($ErrorRecord, [string]$Fallback) {
    if ($ErrorRecord.Exception.Message -cmatch '^[A-Z_]+$') { return $ErrorRecord.Exception.Message }
    return $Fallback
}

function New-AdminPreview {
    Assert-StorageResultDestination $OutJson
    $id = [guid]::NewGuid().ToString('N')
    $preview = New-StoragePreview $id ''
    try {
        $bytes = [IO.File]::ReadAllBytes($PlanPath)
        if ($bytes.Length -gt 65536) { throw 'ADMIN_PLAN_TOO_LARGE' }
        $draft = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json -AsHashtable
        $action = Get-AdminStorageAction $draft
        $directory = Join-Path $LogDir "desktop-previews/$id"
        $null = [IO.Directory]::CreateDirectory($directory)
        [IO.File]::WriteAllBytes((Join-Path $directory 'admin-plan.json'), $bytes)
        $preview.plan_sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
        $preview.actions = @($action); $preview.approvable = $true
        Write-AtomicPlanJson (Join-Path $directory 'preview.json') $preview -NoClobber
        return Save-StorageResult $OutJson $preview 0
    } catch {
        $preview.reason_code = Get-FailureCode $_ 'ADMIN_PREFLIGHT_FAILED'
        return Save-StorageResult $OutJson $preview 2
    }
}

function Get-ApprovedAdminPlan {
    $directory = Join-Path $LogDir "desktop-previews/$RunId"
    $planFile = Join-Path $directory 'admin-plan.json'
    $previewFile = Join-Path $directory 'preview.json'
    Assert-StoragePlainPath $planFile
    Assert-StoragePlainPath $previewFile
    $bytes = [IO.File]::ReadAllBytes($planFile)
    $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
    $preview = Read-StorageJson $previewFile
    if ($preview.schema_version -ne 1 -or $preview.preview_id -cne $RunId -or -not $preview.approvable -or
        $preview.actions.Count -ne 1 -or $preview.plan_sha256 -cne $hash -or $PlanSha256 -cne $hash) { throw 'PREVIEW_CHANGED' }
    $plan = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json -AsHashtable
    return @{ plan = $plan; preview = $preview; directory = $directory }
}

function Assert-StableAdminAction($Approved) {
    $action = Get-AdminStorageAction $Approved.plan
    if (($action | ConvertTo-Json -Depth 12 -Compress) -cne ($Approved.preview.actions[0] | ConvertTo-Json -Depth 12 -Compress)) {
        throw 'TARGET_CHANGED'
    }
    return $action
}

function Start-AdminStorageProcess([string]$NextMode) {
    $parameters = @('-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"", '-Mode', $NextMode,
        '-RunId', $RunId, '-PlanSha256', $PlanSha256, '-LogDir', "`"$LogDir`"", '-ConfirmedByUser')
    try {
        return (Start-Process -FilePath (Join-Path $PSHOME 'pwsh.exe') -Verb RunAs -ArgumentList $parameters -WindowStyle Hidden -Wait -PassThru).ExitCode
    } catch {
        if ($_.Exception.NativeErrorCode -eq 1223 -or $_.Exception.InnerException.NativeErrorCode -eq 1223) { return 1223 }
        throw
    }
}

function Invoke-ApprovedAdminPlan {
    Assert-StorageResultDestination $OutJson
    $run = New-StorageRun $RunId $PlanSha256 ''
    $lock = $null
    $mutationLock = $null
    $runPath = $null
    try {
        if (-not $ConfirmedByUser) { throw 'CONFIRMATION_REQUIRED' }
        if (Test-Administrator) { throw 'USER_CONTEXT_REQUIRED' }
        $approved = Get-ApprovedAdminPlan
        $action = Assert-StableAdminAction $approved
        $mutationLock = Open-StorageMutationLock $LogDir
        $lockPath = Join-Path $approved.directory 'approval.lock'
        $lock = [IO.File]::Open($lockPath, 'CreateNew', 'ReadWrite', 'None')
        $directory = Join-Path $LogDir "desktop-runs/$RunId"
        $null = [IO.Directory]::CreateDirectory($directory)
        $runPath = Join-Path $directory 'run-manifest.json'
        $run.status = 'RUNNING'
        $run.approval = [ordered]@{ preview_id = $RunId; plan_sha256 = $PlanSha256; permanent_confirmed = $false }
        $run.phases = @([ordered]@{ scope = 'admin'; status = 'NOT_RUN' })
        $run.steps = @([ordered]@{ step_id = '1'; type = $action.type; target = $action.target; scope = 'admin'; status = 'NOT_RUN'; reversible = $action.reversible })
        Save-StorageRun $runPath $run $run.steps[0]
        $code = Start-AdminStorageProcess 'Apply'
        $run = Read-StorageJson $runPath
        if ($code -eq 1223) {
            $run.status = 'CANCELLED'; $run.reason_code = 'UAC_CANCELLED'; $run.phases[0].status = 'CANCELLED'
        } elseif ($run.status -eq 'RUNNING') {
            $run.status = 'INTERRUPTED'; $run.reason_code = 'ADMIN_RESULT_UNAVAILABLE'; $run.phases[0].status = 'INTERRUPTED'
        }
        Save-StorageRun $runPath $run $run.steps[0]
        return Save-StorageResult $OutJson $run $(if ($run.status -eq 'SUCCEEDED') { 0 } else { 1 })
    } catch {
        $run.reason_code = Get-FailureCode $_ 'ADMIN_EXECUTION_REJECTED'
        if ($runPath -and [IO.File]::Exists($runPath)) {
            $run = Read-StorageJson $runPath
            $run.status = 'INTERRUPTED'; $run.reason_code = 'ADMIN_RESULT_UNAVAILABLE'; $run.phases[0].status = 'INTERRUPTED'
            Save-StorageRun $runPath $run
        }
        return Save-StorageResult $OutJson $run 2
    } finally {
        if ($lock) { $lock.Dispose() }
        if ($mutationLock) { $mutationLock.Dispose() }
    }
}

function Invoke-ElevatedStorageAction {
    if (-not (Test-Administrator) -or -not $ConfirmedByUser) { return 2 }
    $approved = Get-ApprovedAdminPlan
    $runPath = Join-Path $LogDir "desktop-runs/$RunId/run-manifest.json"
    Assert-StoragePlainPath $runPath
    $run = Read-StorageJson $runPath
    if ($run.schema_version -ne 1 -or $run.domain -cne 'storage' -or $run.run_id -cne $RunId -or
        $run.approval.preview_id -cne $RunId -or $run.approval.plan_sha256 -cne $PlanSha256 -or
        $run.status -cne 'RUNNING' -or $run.steps[0].status -cne 'NOT_RUN') { return 2 }
    $step = $run.steps[0]
    try {
        $action = Assert-StableAdminAction $approved
        $run.phases[0].status = 'RUNNING'
        $step.status = if ($step.reversible) { 'PREPARED' } else { 'IRREVERSIBLE_STARTED' }
        $evidence = Join-Path ([IO.Path]::GetDirectoryName($runPath)) 'admin-evidence'
        $null = [IO.Directory]::CreateDirectory($evidence)
        if ($step.reversible) {
            $step.undo_ref = 'admin-evidence/pagefile-before.json'
            Write-AtomicPlanJson (Join-Path $evidence 'pagefile-before.json') $action.before.pagefile -NoClobber
        }
        Save-StorageRun $runPath $run $step
        $tool = Join-Path $PSScriptRoot 'invoke-admin-storage-ops.ps1'
        $argsByAction = if ($step.reversible) {
            @{ SetPageFile = $true; PageFileDrive = $env:SystemDrive; PageFileInitialMB = $action.after.initial_mb; PageFileMaxMB = $action.after.maximum_mb }
        } else { @{ CompactVhdxPaths = @($action.target) } }
        & $tool @argsByAction -Execute -ConfirmedByUser -LogDir $evidence
        $result = @(Get-ChildItem -LiteralPath $evidence -Filter 'admin_storage_ops_*.json' -File)
        if ($result.Count -ne 1) { throw 'ADMIN_RESULT_UNAVAILABLE' }
        $details = Read-StorageJson $result[0].FullName
        if ($details.Status -cne 'SUCCESS' -or $details.Steps.Count -ne 1 -or $details.Steps[0].Status -cne 'OK') { throw 'ADMIN_STEP_FAILED' }
        if ($step.reversible) {
            $step.applied_pagefile = Get-PageFileState
            $step.pending_reboot = $true
        }
        $step.status = if ($step.reversible) { 'APPLIED' } else { 'IRREVERSIBLE' }
        $run.status = 'SUCCEEDED'; $run.phases[0].status = 'SUCCEEDED'
        Save-StorageRun $runPath $run $step
        return 0
    } catch {
        $run.reason_code = Get-FailureCode $_ 'ADMIN_STEP_FAILED'
        $run.status = 'FAILED'; $run.phases[0].status = 'FAILED'
        # Keep a prepared state if the underlying tool might already have written.
        if ($step.status -eq 'NOT_RUN') { $step.status = 'FAILED' }
        Save-StorageRun $runPath $run $step
        return 1
    }
}

function Invoke-AdminStorageUndo {
    Assert-StorageResultDestination $OutJson
    $runPath = Join-Path $LogDir "desktop-runs/$RunId/run-manifest.json"
    Assert-StoragePlainPath $runPath
    $run = Read-StorageJson $runPath
    $PlanSha256 = $run.plan_sha256
    $lock = $null
    $mutationLock = $null
    try {
        if (Test-Administrator) { throw 'USER_CONTEXT_REQUIRED' }
        if ($run.run_id -cne $RunId -or $run.schema_version -ne 1 -or $run.steps.Count -ne 1 -or $run.steps[0].status -cne 'APPLIED' -or -not $run.steps[0].reversible) { throw 'ADMIN_UNDO_UNAVAILABLE' }
        $approved = Get-ApprovedAdminPlan
        $mutationLock = Open-StorageMutationLock $LogDir
        $lock = [IO.File]::Open((Join-Path $approved.directory 'approval.lock'), 'Open', 'ReadWrite', 'None')
        $code = Start-AdminStorageProcess 'Restore'
        $run = Read-StorageJson $runPath
        if ($code -eq 1223) { $run.undo_status = 'NEEDS_ATTENTION'; $run.steps[0].undo_reason_code = 'UAC_CANCELLED' }
        return Save-StorageResult $OutJson $run $code
    } catch {
        $run.undo_status = 'NEEDS_ATTENTION'; $run.steps[0].undo_reason_code = Get-FailureCode $_ 'ADMIN_UNDO_UNAVAILABLE'
        return Save-StorageResult $OutJson $run 2
    } finally {
        if ($lock) { $lock.Dispose() }
        if ($mutationLock) { $mutationLock.Dispose() }
    }
}

function Restore-AdminPageFile {
    if (-not (Test-Administrator) -or -not $ConfirmedByUser) { return 2 }
    $approved = Get-ApprovedAdminPlan
    $runPath = Join-Path $LogDir "desktop-runs/$RunId/run-manifest.json"
    Assert-StoragePlainPath $runPath
    $run = Read-StorageJson $runPath
    $step = $run.steps[0]
    if ($run.schema_version -ne 1 -or $run.run_id -cne $RunId -or $run.plan_sha256 -cne $PlanSha256 -or
        $approved.plan.type -cne 'set_pagefile' -or $step.type -cne 'set_pagefile' -or $step.status -cne 'APPLIED' -or
        $step.undo_ref -cne 'admin-evidence/pagefile-before.json') { return 2 }
    try {
        $undo = Join-Path ([IO.Path]::GetDirectoryName($runPath)) $step.undo_ref
        Assert-StoragePlainPath $undo
        $before = Read-StorageJson $undo
        if (($before | ConvertTo-Json -Depth 8 -Compress) -cne ($approved.preview.actions[0].before.pagefile | ConvertTo-Json -Depth 8 -Compress) -or
            $before.automatic -isnot [bool]) { throw 'UNDO_RECORD_INVALID' }
        if (((Get-PageFileState) | ConvertTo-Json -Depth 8 -Compress) -cne ($step.applied_pagefile | ConvertTo-Json -Depth 8 -Compress)) { throw 'TARGET_CHANGED' }
        $target = "$($env:SystemDrive)\pagefile.sys"
        $previous = @($before.settings | Where-Object path -ieq $target)
        if ($previous.Count -gt 1 -or ($previous.Count -eq 1 -and ($previous[0].initial_mb -lt 0 -or $previous[0].maximum_mb -lt 0 -or
            $previous[0].initial_mb -gt [uint32]::MaxValue -or $previous[0].maximum_mb -gt [uint32]::MaxValue))) { throw 'UNDO_RECORD_INVALID' }
        $step.status = 'UNDO_PREPARED'
        Save-StorageRun $runPath $run $step
        $system = Get-CimInstance Win32_ComputerSystem
        if ($before.automatic) {
            Set-CimInstance -InputObject $system -Property @{ AutomaticManagedPagefile = $true } | Out-Null
        } else {
            Set-CimInstance -InputObject $system -Property @{ AutomaticManagedPagefile = $false } | Out-Null
            $current = Get-CimInstance Win32_PageFileSetting | Where-Object Name -ieq $target | Select-Object -First 1
            if ($previous.Count -eq 0) {
                if ($current) { Remove-CimInstance -InputObject $current }
            } else {
                $properties = @{ InitialSize = [uint32]$previous[0].initial_mb; MaximumSize = [uint32]$previous[0].maximum_mb }
                if ($current) { Set-CimInstance -InputObject $current -Property $properties | Out-Null }
                else { $properties.Name = $target; New-CimInstance -ClassName Win32_PageFileSetting -Property $properties | Out-Null }
            }
        }
        $step.status = 'UNDONE'; $run.undo_status = 'SUCCEEDED'
        Save-StorageRun $runPath $run $step
        return 0
    } catch {
        $run.undo_status = 'NEEDS_ATTENTION'; $step.undo_reason_code = Get-FailureCode $_ 'ADMIN_UNDO_FAILED'
        Save-StorageRun $runPath $run $step
        return 1
    }
}

if ($Mode -eq 'Preview') { exit (New-AdminPreview) }
if ($RunId -cnotmatch '^[0-9a-f]{32}$') { exit 2 }
switch ($Mode) {
    Execute { exit (Invoke-ApprovedAdminPlan) }
    Apply { exit (Invoke-ElevatedStorageAction) }
    Undo { exit (Invoke-AdminStorageUndo) }
    Restore { exit (Restore-AdminPageFile) }
}
