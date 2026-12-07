#requires -Version 7.0
# Desktop Storage and Perf share admission, locking, and read-only run observation.

function Get-DesktopRunFiles([string]$LogDir, [string]$Id) {
    if ($Id -cnotmatch '^[0-9a-f]{32}$') { throw 'INVALID_RUN_ID' }
    $previewDir = Join-Path $LogDir "desktop-previews/$Id"
    $runDir = Join-Path $LogDir "desktop-runs/$Id"
    return @{
        manifest = Join-Path $runDir 'run-manifest.json'
        approval = Join-Path $runDir 'approval.json'
        lock = Join-Path $previewDir 'run.lock'
        legacyLock = Join-Path $previewDir 'approval.lock'
    }
}

function Assert-DesktopRunPath([string]$Path) {
    for ($part = [IO.Path]::GetFullPath($Path); $part; $part = [IO.Path]::GetDirectoryName($part)) {
        try { $attributes = [IO.File]::GetAttributes($part) }
        catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { continue }
        if ($attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline)) { throw 'REPARSE_POINT' }
    }
}

function Read-DesktopRunJson([string]$Path) {
    Assert-DesktopRunPath $Path
    return [IO.File]::ReadAllText($Path) | ConvertFrom-Json -AsHashtable
}

function Test-DesktopLockContention($ErrorRecord) {
    return $ErrorRecord.Exception.GetBaseException().HResult -eq -2147024864 # ERROR_SHARING_VIOLATION
}

function Open-DesktopWriteLock([string]$Path, [switch]$Existing) {
    Assert-DesktopRunPath $Path
    try {
        $mode = if ($Existing) { 'Open' } else { 'OpenOrCreate' }
        return [IO.File]::Open($Path, $mode, 'ReadWrite', 'None')
    } catch {
        if (Test-DesktopLockContention $_) { throw 'RUN_ACTIVE' }
        throw 'RUN_LOCK_UNAVAILABLE'
    }
}

function Assert-DesktopApprovalUnused($Files) {
    foreach ($path in @($Files.manifest, $Files.approval, $Files.legacyLock)) {
        Assert-DesktopRunPath $path
        try { $null = [IO.File]::GetAttributes($path) }
        catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { continue }
        throw 'ALREADY_SUBMITTED'
    }
}

function Start-DesktopRun($Files, $Run) {
    $Run.desktop_run_version = 1
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($Files.manifest))
    Write-AtomicPlanJson $Files.approval @{
        schema_version = 1; run_id = $Run.run_id; domain = $Run.domain
        plan_sha256 = $Run.plan_sha256; approved_at = $Run.created_at
        permanent_confirmed = $Run.approval.permanent_confirmed
    } -NoClobber
    Write-AtomicPlanJson $Files.manifest $Run -NoClobber
}

function Get-DesktopRunLockPath($Files, $Run) {
    if ($Run.Contains('desktop_run_version') -or [IO.File]::Exists($Files.approval)) { return $Files.lock }
    return $Files.legacyLock
}

function Read-DesktopApproval($Files, [string]$Domain, [string]$Id) {
    $approval = Read-DesktopRunJson $Files.approval
    if ($approval.schema_version -ne 1 -or $approval.domain -cne $Domain -or $approval.run_id -cne $Id -or
        $approval.plan_sha256 -cnotmatch '^[0-9a-f]{64}$' -or $approval.permanent_confirmed -isnot [bool]) {
        throw 'APPROVAL_RECORD_INVALID'
    }
    return $approval
}

function Assert-DesktopRunState($Run) {
    $runStatuses = @('RUNNING', 'SUCCEEDED', 'FAILED', 'PARTIAL', 'CANCELLED', 'REJECTED', 'INTERRUPTED')
    $phaseStatuses = @('NOT_RUN', 'RUNNING', 'SUCCEEDED', 'FAILED', 'CANCELLED', 'INTERRUPTED')
    $stepStatuses = @(
        'NOT_RUN', 'PREPARED', 'APPLIED', 'FAILED', 'IRREVERSIBLE_STARTED',
        'IRREVERSIBLE', 'UNDO_PREPARED', 'UNDONE', 'UNDO_CONFLICT'
    )
    if ($Run.status -isnot [string] -or $runStatuses -notcontains $Run.status) { throw 'RUN_RECORD_INVALID' }
    foreach ($phase in @($Run.phases)) {
        if ($phase -isnot [Collections.IDictionary] -or $phase.status -isnot [string] -or
            $phaseStatuses -notcontains $phase.status -or $phase.scope -cnotin @('user', 'admin')) {
            throw 'RUN_RECORD_INVALID'
        }
    }
    foreach ($step in @($Run.steps)) {
        if ($step -isnot [Collections.IDictionary] -or $step.status -isnot [string] -or
            $stepStatuses -notcontains $step.status -or $step.reversible -isnot [bool] -or
            $step.scope -cnotin @('user', 'admin')) {
            throw 'RUN_RECORD_INVALID'
        }
    }
    if ($Run.Contains('undo_status') -and
        ($Run.undo_status -isnot [string] -or $Run.undo_status -cnotin @('RUNNING', 'SUCCEEDED', 'NEEDS_ATTENTION'))) {
        throw 'RUN_RECORD_INVALID'
    }
    if ($Run.Contains('observation') -and
        ($Run.observation -isnot [string] -or $Run.observation -cnotin @('ACTIVE', 'NEEDS_VERIFICATION'))) {
        throw 'RUN_RECORD_INVALID'
    }
    if ($Run.rollback.availability -isnot [string] -or
        $Run.rollback.availability -cnotin @('full', 'partial', 'none', 'unknown')) {
        throw 'RUN_RECORD_INVALID'
    }
}

function Assert-DesktopRecordedRun($Files, $Run, [string]$Domain, [string]$Id) {
    if ($Run.schema_version -ne 1 -or $Run.run_id -cne $Id -or $Run.preview_id -cne $Id -or $Run.domain -cne $Domain) {
        throw 'RUN_RECORD_INVALID'
    }
    Assert-DesktopRunState $Run
    if ($Run.Contains('desktop_run_version')) {
        $approval = Read-DesktopApproval $Files $Domain $Id
        if ($Run.desktop_run_version -ne 1 -or $approval.plan_sha256 -cne $Run.plan_sha256 -or
            $Run.approval.plan_sha256 -cne $approval.plan_sha256 -or $Run.approval.preview_id -cne $Id -or
            $Run.approval.permanent_confirmed -cne $approval.permanent_confirmed) { throw 'APPROVAL_RECORD_INVALID' }
    }
}

function Set-DesktopRunUnverified($Run) {
    $Run.observation = 'NEEDS_VERIFICATION'
    $Run.reason_code = 'RUN_STATE_UNVERIFIED'
    $Run.rollback.availability = 'unknown'
}

function Set-DesktopRunStopped($Run) {
    if ($Run.status -eq 'RUNNING') {
        $Run.status = 'INTERRUPTED'
        if (-not $Run.reason_code) { $Run.reason_code = 'RECONCILIATION_REQUIRED' }
        foreach ($phase in $Run.phases) {
            if ($phase.status -eq 'RUNNING') { $phase.status = 'INTERRUPTED' }
        }
    }
    if ($Run.undo_status -eq 'RUNNING') { $Run.undo_status = 'NEEDS_ATTENTION' }
}

function New-DesktopRunFallback(
    $Files, [string]$Domain, [string]$Id, [scriptblock]$NewRun, [string]$Reason,
    [ValidateSet('ACTIVE', 'NEEDS_VERIFICATION')][string]$Observation = 'NEEDS_VERIFICATION'
) {
    $hash = ''
    $approvedAt = ''
    $permanentConfirmed = $false
    $hasApproval = $false
    try {
        $approval = Read-DesktopApproval $Files $Domain $Id
        $hash = [string]$approval.plan_sha256
        $approvedAt = [string]$approval.approved_at
        $permanentConfirmed = [bool]$approval.permanent_confirmed
        $hasApproval = $true
    } catch {}

    $run = & $NewRun $Id $hash $Reason 'RUNNING'
    if ($approvedAt) {
        try {
            $null = [DateTimeOffset]::Parse($approvedAt)
            $run.created_at = $approvedAt
        } catch {}
    }
    if ($hasApproval) {
        $run.desktop_run_version = 1
        $run.approval = @{
            preview_id = $Id
            plan_sha256 = $hash
            permanent_confirmed = $permanentConfirmed
        }
    }
    $run.observation = $Observation
    $run.reason_code = $Reason
    $run.rollback.availability = 'unknown'
    return $run
}

function Get-DesktopRunView($Files, [string]$Domain, [string]$Id, [scriptblock]$NewRun, [scriptblock]$Reconcile) {
    try { $run = Read-DesktopRunJson $Files.manifest }
    catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] {
        try {
            $approval = Read-DesktopApproval $Files $Domain $Id
            $run = & $NewRun $Id $approval.plan_sha256 'APPROVAL_CONSUMED_BEFORE_RUN' 'RUNNING'
            $run.created_at = $approval.approved_at
            $run.desktop_run_version = 1
            $run.approval = @{ preview_id = $Id; plan_sha256 = $approval.plan_sha256; permanent_confirmed = $approval.permanent_confirmed }
        } catch {
            if ([IO.File]::Exists($Files.approval) -or [IO.File]::Exists($Files.lock) -or
                [IO.File]::Exists($Files.legacyLock) -or
                [IO.Directory]::Exists([IO.Path]::GetDirectoryName($Files.manifest))) {
                return New-DesktopRunFallback $Files $Domain $Id $NewRun 'RUN_STATE_UNVERIFIED'
            }
            throw
        }
    } catch {
        return New-DesktopRunFallback $Files $Domain $Id $NewRun 'RUN_STATE_UNVERIFIED'
    }
    if ($run.schema_version -ne 1) { return $run }
    if ($run.run_id -cne $Id -or $run.preview_id -cne $Id -or $run.domain -cne $Domain) {
        return New-DesktopRunFallback $Files $Domain $Id $NewRun 'RUN_RECORD_INVALID'
    }
    $lockPath = Get-DesktopRunLockPath $Files $run
    try {
        Assert-DesktopRunPath $lockPath
        # Queries can coexist. The reader holds its handle across the manifest reread and inspection.
        $reader = [IO.File]::Open($lockPath, 'Open', 'Read', 'ReadWrite')
    } catch {
        if (Test-DesktopLockContention $_) {
            $run.observation = 'ACTIVE'
            $run.rollback.availability = 'unknown'
        } else { Set-DesktopRunUnverified $run }
        return $run
    }
    try {
        if ([IO.File]::Exists($Files.manifest)) { $run = Read-DesktopRunJson $Files.manifest }
        if ($run.schema_version -ne 1) { return $run }
        Assert-DesktopRecordedRun $Files $run $Domain $Id
        Set-DesktopRunStopped $run
        & $Reconcile $run $Files.manifest
        if ($run.rollback.availability -eq 'unknown') {
            Set-DesktopRunUnverified $run
        } elseif ($run.Contains('observation')) {
            $null = $run.Remove('observation')
        }
    } catch { Set-DesktopRunUnverified $run }
    finally { $reader.Dispose() }
    return $run
}

function Get-DesktopRollbackAvailability($Steps) {
    if (@($Steps | Where-Object status -in @('PREPARED', 'UNDO_PREPARED', 'IRREVERSIBLE_STARTED')).Count) { return 'unknown' }
    $reversible = @($Steps | Where-Object { $_.reversible -and $_.status -in @('APPLIED', 'UNDO_CONFLICT') }).Count
    if (-not $reversible) { return 'none' }
    if (@($Steps | Where-Object { $_.status -eq 'IRREVERSIBLE' -or (-not $_.reversible -and $_.status -eq 'APPLIED') }).Count) { return 'partial' }
    return 'full'
}
