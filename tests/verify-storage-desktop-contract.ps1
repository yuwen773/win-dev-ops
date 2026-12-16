#requires -Version 7.0
[CmdletBinding()]
param([string]$EvidenceDirectory)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$schemaRoot = Join-Path $PSScriptRoot 'contracts'
# Single contract authority: the Rust validators in engine-core (examples/contract_validate.rs).
# JSON Schema files were retired; fixtures in tests/contracts/fixtures remain the golden samples.
$validatorRoot = Join-Path $repo 'desktop/src-tauri'
Push-Location $validatorRoot
try {
    & cargo build --quiet -p engine-core --example contract_validate
    if ($LASTEXITCODE -ne 0) { throw 'Failed to build the Rust contract validator example.' }
} finally { Pop-Location }
$contractValidator = Join-Path $validatorRoot 'target/debug/examples/contract_validate.exe'
if (-not (Test-Path -LiteralPath $contractValidator -PathType Leaf)) { throw "Contract validator not found at $contractValidator" }
$storage = Join-Path $repo 'skills/windows-storage-ops/scripts'
$executor = Join-Path $storage 'invoke-storage-plan.ps1'
$undo = Join-Path $storage 'undo-storage-run.ps1'
$profileRoot = (Resolve-Path -LiteralPath $env:USERPROFILE).Path
$root = Join-Path $profileRoot ('WinDevOps-contract-test-' + [guid]::NewGuid().ToString('N'))
$logs = Join-Path $root 'journal'
$results = Join-Path $root 'evidence'
$junction = Join-Path $root 'linked'
$process = $null
$utf8 = [Text.UTF8Encoding]::new($false, $true)

function Assert-Contract([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

function As-Literal([string]$Value) { return "'" + $Value.Replace("'", "''") + "'" }

function Start-Engine([string]$Command) {
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = Join-Path $PSHOME 'pwsh.exe'
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    foreach ($arg in @('-NoLogo', '-NoProfile', '-Command', $Command)) { $info.ArgumentList.Add($arg) }
    return [Diagnostics.Process]::Start($info)
}

function Invoke-FixtureCommand([string]$Command, [int]$ExpectedExit, [string]$Name) {
    $child = Start-Engine ($Command + '; exit $LASTEXITCODE')
    try {
        $stdout = $child.StandardOutput.ReadToEndAsync()
        $stderr = $child.StandardError.ReadToEndAsync()
        if (-not $child.WaitForExit(120000)) { $child.Kill($true); throw "$Name timed out." }
        $message = $stderr.GetAwaiter().GetResult()
        if ($child.ExitCode -ne $ExpectedExit) {
            throw "$Name exited $($child.ExitCode) (expected $ExpectedExit). $message $($stdout.GetAwaiter().GetResult())"
        }
        Write-Host "[PASS] $Name exit=$($child.ExitCode)"
    } finally { $child.Dispose() }
}

function Read-Golden([string]$Path, [string]$Schema, [switch]$Reject) {
    $bytes = [IO.File]::ReadAllBytes($Path)
    Assert-Contract ($bytes.Length -gt 0 -and -not ($bytes.Length -ge 3 -and $bytes[0] -eq 239 -and $bytes[1] -eq 187 -and $bytes[2] -eq 191)) "Expected UTF-8 without BOM: $Path"
    $json = $utf8.GetString($bytes)
    & $contractValidator $Schema $Path 2>$null
    $valid = ($LASTEXITCODE -eq 0)
    Assert-Contract ($valid -eq (-not $Reject)) "Unexpected contract validation ($valid) against $Schema for $Path. $json"
    return ConvertFrom-Json -InputObject $json -AsHashtable
}

function New-Target([string]$Name, [string]$Content = 'fixture payload') {
    $path = Join-Path $root $Name
    [IO.File]::WriteAllText($path, $Content, $utf8)
    return $path
}

function New-Draft([string]$Name, [array]$Actions, [int]$Version = 1) {
    $path = Join-Path $root "$Name.plan.json"
    [IO.File]::WriteAllText($path, (@{ schema_version=$Version; actions=$Actions } | ConvertTo-Json -Depth 8), $utf8)
    return $path
}

function New-Preview([string]$Draft, [string]$Name, [int]$Exit = 0) {
    $path = Join-Path $results "$Name.preview.json"
    Invoke-FixtureCommand "& $(As-Literal $executor) -PlanPath $(As-Literal $Draft) -LogDir $(As-Literal $logs) -OutJson $(As-Literal $path)" $Exit $Name
    $preview = Read-Golden $path 'storage-preview-v1'
    Assert-Contract ($preview.approvable -eq ($Exit -eq 0)) "Unexpected approvability for $Name."
    return $preview
}

function Invoke-Approved($Preview, [string]$Name, [int]$Exit, [string]$Flags = '-Execute -ConfirmedByUser') {
    $path = Join-Path $results "$Name.run.json"
    Invoke-FixtureCommand "& $(As-Literal $executor) -PreviewId $($Preview.preview_id) -PlanSha256 $($Preview.plan_sha256) -LogDir $(As-Literal $logs) -OutJson $(As-Literal $path) $Flags" $Exit $Name
    return Read-Golden $path 'storage-run-v1'
}

function Invoke-UndoResult([string]$RunId, [string]$Name, [int]$Exit, [switch]$ReadOnly) {
    $path = Join-Path $results "$Name.run.json"
    $flag = if ($ReadOnly) { '-ReadOnly' } else { '' }
    Invoke-FixtureCommand "& $(As-Literal $undo) -RunId $RunId -LogDir $(As-Literal $logs) -OutJson $(As-Literal $path) $flag" $Exit $Name
    return $path
}

try {
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    Assert-Contract (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) 'Run this gate from a non-elevated PowerShell 7 process.'
    $null = [IO.Directory]::CreateDirectory($results)
    $triage = Join-Path $repo 'skills/win-dev-triage/scripts/workstation-triage.ps1'
    $triageOut = Join-Path $results 'triage.json'
    Invoke-FixtureCommand "& $(As-Literal $triage) -OutJson $(As-Literal $triageOut) -Quiet" 0 'live triage'
    $triageResult = Read-Golden $triageOut 'triage-v2'
    Assert-Contract (@($triageResult.pillars.pillar | Sort-Object -Unique).Count -eq 5) 'Expected five distinct triage pillars.'
    Write-Host "[PASS] triage coverage $($triageResult.coverage_summary.measured)/5 measured, $($triageResult.elapsed_seconds)s"

    $audit = Join-Path $storage 'fast-audit.ps1'
    $auditOut = Join-Path $results 'storage-audit.json'
    $unavailableDrive = [string]([char[]]('D'..'Z') | Where-Object { -not (Test-Path "$($_):\") } | Select-Object -Last 1)
    $drives = if ($unavailableDrive) { "'$($env:SystemDrive[0])','$unavailableDrive'" } else { "'$($env:SystemDrive[0])'" }
    Invoke-FixtureCommand "& $(As-Literal $audit) -Drives $drives -CodeRoots $(As-Literal $root) -OutJson $(As-Literal $auditOut)" 0 'live Storage audit'
    $auditResult = Read-Golden $auditOut 'storage-audit-v1'
    Assert-Contract ($auditResult.volumes[0].collection_status -eq 'measured' -and $auditResult.volumes[0].total_bytes -ge $auditResult.volumes[0].available_bytes) 'System disk measured values are invalid.'
    if ($unavailableDrive) {
        Assert-Contract ($auditResult.coverage.volumes -eq 'partial' -and $auditResult.volumes[1].collection_status -eq 'unavailable' -and
            $null -eq $auditResult.volumes[1].total_bytes -and $null -eq $auditResult.volumes[1].available_bytes) 'Unmeasured volume values must remain null.'
    }

    $fixed = Join-Path $schemaRoot 'fixtures'
    $null = Read-Golden (Join-Path $fixed 'preview-success.json') 'storage-preview-v1'
    $null = Read-Golden (Join-Path $fixed 'preview-rejected.json') 'storage-preview-v1'
    $simulated = Read-Golden (Join-Path $fixed 'run-uac-cancelled-after-user.json') 'storage-run-v1'
    $null = Read-Golden (Join-Path $fixed 'run-unknown-version.json') 'storage-run-v1' -Reject
    . (Join-Path $storage 'plan-journal.ps1')
    Assert-Contract ((Get-PlanRunOutcome $simulated.phases $simulated.steps) -eq 'PARTIAL') 'Simulated admin cancellation must preserve applied user steps.'
    $simulated.steps[0].status = 'NOT_RUN'
    Assert-Contract ((Get-PlanRunOutcome $simulated.phases $simulated.steps) -eq 'CANCELLED') 'Cancellation with no applied step must be cancelled.'
    $simulated.phases[0].status = 'FAILED'
    $simulated.phases[1].status = 'NOT_RUN'
    Assert-Contract ((Get-PlanRunOutcome $simulated.phases $simulated.steps) -eq 'FAILED') 'User failure must leave admin not run.'
    $simulated.steps[0].status = 'APPLIED'
    $simulated.steps[1].status = 'APPLIED'
    Assert-Contract ((@(Get-PlanUndoOrder $simulated.steps) -join ',') -eq '1,0') 'Rollback must follow reverse application order across phases.'
    Write-Host '[PASS] controlled two-phase state mapping and reverse Undo order'

    $target = New-Target '试样.txt'
    $draft = New-Draft 'reversible' @(@{type='remove_file'; path=$target})
    $null = Read-Golden $draft 'storage-plan-v1'
    $before = @(Get-ChildItem -LiteralPath $root -File -Force | Sort-Object Name | Select-Object -ExpandProperty Name) -join '|'
    $preview = New-Preview $draft 'preview'
    $after = @(Get-ChildItem -LiteralPath $root -File -Force | Sort-Object Name | Select-Object -ExpandProperty Name) -join '|'
    Assert-Contract ($before -ceq $after -and [IO.File]::ReadAllText($target) -ceq 'fixture payload') 'Preview modified the business target or its directory.'
    Assert-Contract ($preview.plan_sha256 -eq (Get-FileHash -LiteralPath $draft).Hash) 'Approval hash differs from the saved plan bytes.'
    $rejected = Invoke-Approved $preview 'missing-approval' 2 '-Execute'
    Assert-Contract ($rejected.reason_code -eq 'APPROVAL_REQUIRED' -and [IO.File]::Exists($target)) 'Missing approval must preserve target.'
    Invoke-FixtureCommand "& $(As-Literal $executor) -PlanPath $(As-Literal $draft) -LogDir $(As-Literal $logs) -OutJson $(As-Literal $target)" 1 'preview output cannot overwrite target'
    Assert-Contract ([IO.File]::ReadAllText($target) -ceq 'fixture payload') 'Preview output collision modified a target.'

    $applied = Invoke-Approved $preview 'apply' 0
    Assert-Contract ($applied.status -eq 'SUCCEEDED' -and $applied.rollback.availability -eq 'full' -and
        -not [IO.File]::Exists($target) -and [IO.File]::ReadAllText($applied.quarantine_items[0].quarantine_path) -ceq 'fixture payload') 'Apply did not quarantine the original unchanged.'
    $runDir = Join-Path $logs "desktop-runs/$($applied.run_id)"
    Assert-Contract ([IO.File]::Exists((Join-Path $runDir $applied.steps[0].undo_ref))) 'The applied step must reference a durable Undo record.'
    $manifest = Read-Golden (Join-Path $runDir 'run-manifest.json') 'storage-run-v1'
    Assert-Contract ($manifest.run_id -ceq $applied.run_id -and $manifest.approval.plan_sha256 -ceq $preview.plan_sha256) 'Run ID or approval binding mismatch.'
    $duplicate = Invoke-Approved $preview 'duplicate' 2
    Assert-Contract ($duplicate.reason_code -eq 'ALREADY_SUBMITTED' -and $duplicate.run_id -eq $applied.run_id) 'Repeat submission did not identify the same run.'

    $null = New-Target '试样.txt' 'replacement'
    $conflict = Read-Golden (Invoke-UndoResult $applied.run_id 'restore-conflict' 1) 'storage-run-v1'
    Assert-Contract ($conflict.steps[0].undo_reason_code -eq 'RESTORE_TARGET_OCCUPIED' -and
        [IO.File]::ReadAllText($target) -ceq 'replacement' -and [IO.File]::Exists($applied.quarantine_items[0].quarantine_path)) 'Restore conflict lost either file.'
    [IO.File]::Delete($target)
    $restored = Read-Golden (Invoke-UndoResult $applied.run_id 'restore' 0) 'storage-run-v1'
    Assert-Contract ($restored.undo_status -eq 'SUCCEEDED' -and $restored.rollback.availability -eq 'none' -and
        $restored.quarantine_items[0].state -eq 'restored' -and [IO.File]::ReadAllText($target) -ceq 'fixture payload' -and
        -not [IO.File]::Exists($applied.quarantine_items[0].quarantine_path)) 'Undo did not restore the original path and contents.'

    $rev = New-Preview $draft 'snapshot'
    $snapshot = Join-Path $logs "desktop-previews/$($rev.preview_id)/plan.json"
    [IO.File]::AppendAllText($snapshot, ' ', $utf8)
    $rejected = Invoke-Approved $rev 'snapshot-replaced' 2
    Assert-Contract ($rejected.reason_code -eq 'SNAPSHOT_MISMATCH' -and [IO.File]::ReadAllText($target) -ceq 'fixture payload') 'Snapshot replacement was accepted.'
    $rev = New-Preview $draft 'unknown-preview'
    $previewDocument = Join-Path $logs "desktop-previews/$($rev.preview_id)/preview.json"
    $rev.schema_version = 99
    [IO.File]::WriteAllText($previewDocument, ($rev | ConvertTo-Json -Depth 16), $utf8)
    $rejected = Invoke-Approved $rev 'unknown-preview-version' 2
    Assert-Contract ($rejected.reason_code -eq 'UNSUPPORTED_PREVIEW_VERSION') 'Unknown preview version was not rejected.'
    $rev = New-Preview $draft 'drift'
    [IO.File]::WriteAllText($target, 'changed payload', $utf8)
    $rejected = Invoke-Approved $rev 'target-drift' 2
    Assert-Contract ($rejected.reason_code -eq 'TARGET_CHANGED' -and [IO.File]::ReadAllText($target) -ceq 'changed payload') 'Target drift did not stop execution.'

    $protected = Join-Path $env:WINDIR 'System32\notepad.exe'
    $protectedBefore = (Get-Item -LiteralPath $protected).LastWriteTimeUtc
    $blocked = New-Preview (New-Draft 'protected' @(@{type='remove_file'; path=$target},@{type='remove_file'; path=$protected})) 'protected-target' 2
    Assert-Contract ($blocked.actions[0].status -eq 'READY' -and $blocked.actions[1].reason_code -eq 'PROTECTED_TARGET' -and
        (Get-Item -LiteralPath $protected).LastWriteTimeUtc -eq $protectedBefore) 'Protected target must block the entire preview without a write.'
    $null = New-Item -ItemType Junction -Path $junction -Target $root
    $blocked = New-Preview (New-Draft 'junction' @(@{type='remove_file'; path=(Join-Path $junction '试样.txt')})) 'junction-target' 2
    Assert-Contract ($blocked.actions[0].reason_code -eq 'REPARSE_POINT') 'A path through a junction must be blocked.'
    [IO.Directory]::Delete($junction)

    $adminBlocked = New-Preview (New-Draft 'admin' @(@{type='remove_file'; path=$target; scope='admin'})) 'admin-preview' 2
    Assert-Contract ($adminBlocked.actions[0].reason_code -eq 'ADMIN_UNAVAILABLE' -and $adminBlocked.actions[0].scope -eq 'admin') 'M0 must block real admin actions.'
    $unsupported = New-Preview (New-Draft 'unsupported' @(@{type='remove_longpath_dir'; path=$root})) 'unsupported-preview' 2
    Assert-Contract ($unsupported.actions[0].reason_code -eq 'UNSUPPORTED_ACTION') 'Untested structured action must be blocked.'

    $permanent = New-Target 'permanent.txt'
    $rev = New-Preview (New-Draft 'permanent' @(@{type='remove_file'; path=$permanent; disposition='permanent'})) 'permanent-preview'
    $rejected = Invoke-Approved $rev 'missing-permanent-approval' 2
    Assert-Contract ($rejected.reason_code -eq 'PERMANENT_CONFIRMATION_REQUIRED' -and [IO.File]::Exists($permanent)) 'Permanent deletion must require a separate confirmation.'
    $deleted = Invoke-Approved $rev 'permanent-apply' 0 '-Execute -ConfirmedByUser -ConfirmPermanentDeletion'
    Assert-Contract (-not [IO.File]::Exists($permanent) -and $deleted.steps[0].status -eq 'IRREVERSIBLE' -and
        $deleted.summary.purged_item_bytes -gt 0 -and $deleted.rollback.availability -eq 'none') 'Permanent deletion must report its actual irreversible result.'

    $first = New-Target 'first.txt'
    $second = New-Target 'locked.txt'
    $rev = New-Preview (New-Draft 'partial' @(@{type='remove_file'; path=$first},@{type='remove_file'; path=$second})) 'partial-preview'
    $handle = [IO.File]::Open($second, 'Open', 'Read', 'ReadWrite')
    try { $partial = Invoke-Approved $rev 'partial-apply' 1 }
    finally { $handle.Dispose() }
    Assert-Contract ($partial.status -eq 'PARTIAL' -and $partial.steps[0].status -eq 'APPLIED' -and $partial.steps[1].status -eq 'FAILED' -and
        -not [IO.File]::Exists($first) -and [IO.File]::ReadAllText($second) -ceq 'fixture payload') 'Failure must preserve the applied first step and leave the locked target intact.'
    $restored = Read-Golden (Invoke-UndoResult $partial.run_id 'partial-undo' 0) 'storage-run-v1'
    Assert-Contract ($restored.steps[0].status -eq 'UNDONE' -and [IO.File]::ReadAllText($first) -ceq 'fixture payload') 'Partial rollback did not restore the applied step.'

    # Hold a child process at the durable PREPARED write. The hook is confined to the fixture process.
    $hold = New-Target 'interrupted.txt'
    $rev = New-Preview (New-Draft 'interrupt' @(@{type='remove_file'; path=$hold})) 'interrupt-preview'
    $signal = Join-Path $root 'prepared.signal'
    $template = @'
$ErrorActionPreference = 'Stop'
. (<JOURNAL>)
. (<CONTRACT>)
$signal = <SIGNAL>
$originalWriter = (Get-Item Function:Write-AtomicPlanJson).ScriptBlock
function Write-AtomicPlanJson([string]$Path, $Value, [switch]$NoClobber) {
    & $originalWriter $Path $Value -NoClobber:$NoClobber
    if ($Path.EndsWith('run-manifest.json') -and @($Value.steps | Where-Object status -eq 'PREPARED').Count) {
        [IO.File]::WriteAllText($signal, 'prepared')
        Start-Sleep -Seconds 120
    }
}
exit (Invoke-StorageApprovedPlan -PreviewId <ID> -PlanSha256 <HASH> -LogDir <LOGS> -OutJson <OUT> -Execute -ConfirmedByUser)
'@
    $command = $template.Replace('<JOURNAL>', (As-Literal (Join-Path $storage 'plan-journal.ps1'))).
        Replace('<CONTRACT>', (As-Literal (Join-Path $storage 'storage-contract.ps1'))).
        Replace('<SIGNAL>', (As-Literal $signal)).Replace('<ID>', (As-Literal $rev.preview_id)).
        Replace('<HASH>', (As-Literal $rev.plan_sha256)).Replace('<LOGS>', (As-Literal $logs)).
        Replace('<OUT>', (As-Literal (Join-Path $results 'interrupted-child.json')))
    $process = Start-Engine $command
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while (-not [IO.File]::Exists($signal) -and -not $process.HasExited -and $timer.Elapsed.TotalSeconds -lt 20) {
        Start-Sleep -Milliseconds 50
    }
    if ($process.HasExited) { throw "Interrupted fixture exited early: $($process.StandardError.ReadToEnd())" }
    Assert-Contract ([IO.File]::Exists($signal)) 'Interrupted fixture did not reach PREPARED.'
    $duplicate = Invoke-Approved $rev 'concurrent-apply' 2
    Assert-Contract ($duplicate.reason_code -eq 'RUN_ACTIVE' -and $duplicate.run_id -eq $rev.preview_id) 'Concurrent approval must not start a second run.'
    $process.Kill($true)
    $process.WaitForExit()
    Assert-Contract ($process.ExitCode -ne 0) 'Interrupted fixture must exit nonzero.'
    $interrupted = Read-Golden (Invoke-UndoResult $rev.preview_id 'interrupted-read' 0 -ReadOnly) 'storage-run-v1'
    $interruptedDir = Join-Path $logs "desktop-runs/$($rev.preview_id)"
    Assert-Contract ($interrupted.status -eq 'INTERRUPTED' -and $interrupted.steps[0].status -eq 'PREPARED' -and
        $interrupted.rollback.availability -eq 'unknown' -and [IO.File]::Exists((Join-Path $interruptedDir $interrupted.steps[0].undo_ref)) -and
        [IO.File]::ReadAllText($hold) -ceq 'fixture payload') 'Interrupt must preserve its journal and leave the unresolved step for reconciliation.'
    $null = Read-Golden (Invoke-UndoResult $rev.preview_id 'interrupted-undo' 1) 'storage-run-v1'
    Assert-Contract ([IO.File]::ReadAllText($hold) -ceq 'fixture payload') 'Interrupted Undo must preserve unresolved target state.'
    Copy-Item -LiteralPath (Join-Path $fixed 'run-unknown-version.json') -Destination (Join-Path $interruptedDir 'run-manifest.json') -Force
    $null = Read-Golden (Invoke-UndoResult $rev.preview_id 'unknown-run-read' 0 -ReadOnly) 'storage-run-v1' -Reject
    $null = Read-Golden (Invoke-UndoResult $rev.preview_id 'unknown-run-undo' 2) 'storage-run-v1' -Reject
    Assert-Contract ([IO.File]::ReadAllText($hold) -ceq 'fixture payload') 'Unknown manifests must never invoke Undo.'

    if ($EvidenceDirectory) {
        $destination = [IO.Path]::GetFullPath($EvidenceDirectory)
        Assert-Contract (-not (Test-Path -LiteralPath $destination)) 'Evidence directory must be new.'
        Copy-Item -LiteralPath $results -Destination $destination -Recurse
    }
    Write-Host 'Storage Desktop contract gates passed.'
} finally {
    if ($process) {
        if (-not $process.HasExited) { $process.Kill($true); $process.WaitForExit() }
        $process.Dispose()
    }
    if ([IO.Directory]::Exists($junction)) { [IO.Directory]::Delete($junction) }
    if (Test-Path -LiteralPath $root) {
        $resolved = (Resolve-Path -LiteralPath $root).Path
        if ($resolved -ceq $root -and (Split-Path -Parent $resolved) -ceq $profileRoot) {
            Remove-Item -LiteralPath $resolved -Recurse -Force
        }
    }
}
