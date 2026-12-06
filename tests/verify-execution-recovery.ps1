#requires -Version 7.0
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$shell7 = Join-Path $PSHOME 'pwsh.exe'
$temp = (Resolve-Path -LiteralPath $env:TEMP).Path
$id = [guid]::NewGuid().ToString('N')
$scratch = Join-Path $temp "win-dev-ops-recovery-$id"
$sandboxKey = "HKCU:\Software\WinDevOpsRecoveryVerify_$id"
$null = New-Item -ItemType Directory -Path $scratch

function Save-TestPlan([string]$Name, [object[]]$Actions) {
    $path = Join-Path $scratch "$Name.json"
    @{ name = $Name; plan_name = $Name; actions = $Actions } | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $path
    return $path
}

function Invoke-TestScript([string]$Path, [string[]]$Arguments) {
    & $shell7 -NoLogo -NoProfile -NonInteractive -File $Path @Arguments *> (Join-Path $scratch 'last-run.log')
    return $LASTEXITCODE
}

function Get-RunDirectory([string]$Base) {
    $runs = @(Get-ChildItem -LiteralPath $Base -Directory)
    if ($runs.Count -ne 1) { throw "Expected one fixture run under $Base." }
    return $runs[0].FullName
}

function Assert-TestStep([string]$Directory, [string]$Filename, [string]$Status) {
    $step = Get-Content -LiteralPath (Join-Path $Directory $Filename) -Raw | ConvertFrom-Json
    if ($step.status -ne $Status) { throw "Expected $Filename to record $Status." }
}

try {
    $storage = Join-Path $repo 'skills/windows-storage-ops/scripts/invoke-storage-plan.ps1'
    $target = Join-Path $scratch 'keep.txt'
    'original' | Set-Content -LiteralPath $target
    $logDir = Join-Path $scratch 'storage'
    $protectedPlan = Save-TestPlan 'storage-protected' @(
        @{ type = 'remove_file'; path = $target },
        @{ type = 'remove_file'; path = $target; disposition = 'permanent' }
    )
    if ((Invoke-TestScript $storage @('-PlanPath', $protectedPlan, '-LogDir', $logDir, '-Execute', '-ConfirmedByUser')) -ne 2 -or
        -not (Test-Path -LiteralPath $target)) { throw 'Permanent deletion guard allowed a plan action before confirmation.' }

    $plan = Save-TestPlan 'storage-partial' @(@{ type = 'remove_file'; path = $target }, @{ type = 'unsupported_fixture_action' })
    if ((Invoke-TestScript $storage @('-PlanPath', $plan, '-LogDir', $logDir, '-Execute', '-ConfirmedByUser')) -ne 1 -or
        (Test-Path -LiteralPath $target)) { throw 'Storage did not quarantine the file and report the later action failure.' }
    $storageReport = Get-ChildItem -LiteralPath $logDir -Filter 'result_*.json' | Get-Content -Raw | ConvertFrom-Json
    if ($storageReport.Status -ne 'PARTIAL_FAILURE' -or (Invoke-TestScript $storageReport.UndoScript @()) -ne 0 -or
        (Get-Content -LiteralPath $target) -ne 'original') { throw 'Storage partial-failure rollback did not restore the fixture.' }
    $failedPlan = Save-TestPlan 'storage-failed' @(@{ type = 'unsupported_fixture_action' })
    $failedLog = Join-Path $scratch 'storage-failed'
    if ((Invoke-TestScript $storage @('-PlanPath', $failedPlan, '-LogDir', $failedLog, '-Execute', '-ConfirmedByUser')) -ne 1) {
        throw 'Storage all-failed batch did not return nonzero.'
    }
    $failedReport = Get-ChildItem -LiteralPath $failedLog -Filter 'result_*.json' | Get-Content -Raw | ConvertFrom-Json
    if ($failedReport.Status -ne 'FAILED') { throw 'Storage all-failed batch did not report FAILED.' }

    # Storage regression: permanent clean_cache_best_effort sweeps unlocked files while skipping active locks
    $liveCache = Join-Path $scratch 'live-cache'
    $null = New-Item -ItemType Directory -Path $liveCache
    $unlockedTmp = Join-Path $liveCache 'unlocked.tmp'
    $lockedTmp   = Join-Path $liveCache 'locked.tmp'
    'bye' | Set-Content -LiteralPath $unlockedTmp
    'busy' | Set-Content -LiteralPath $lockedTmp
    $livePlan = Save-TestPlan 'storage-live-cache' @(@{ type = 'clean_cache_best_effort'; path = $liveCache; disposition = 'permanent' })
    $liveLog = Join-Path $scratch 'storage-live-cache'
    $lockHandle = [IO.File]::Open($lockedTmp, 'Open', 'ReadWrite', 'None')
    try {
        $liveCode = Invoke-TestScript $storage @('-PlanPath', $livePlan, '-LogDir', $liveLog, '-Execute', '-ConfirmedByUser', '-ConfirmPermanentDeletion')
    } finally {
        $lockHandle.Dispose()
    }
    if ($liveCode -ne 0 -or (Test-Path -LiteralPath $unlockedTmp) -or -not (Test-Path -LiteralPath $lockedTmp) -or -not (Test-Path -LiteralPath $liveCache)) {
        throw 'Permanent clean_cache_best_effort did not sweep unlocked files while preserving locked files and root dir.'
    }

    # Storage regression: Admin optimizer & Drift Sentinel installer Auth Gates + Dry-Run
    $adminOps = Join-Path $repo 'skills/windows-storage-ops/scripts/invoke-admin-storage-ops.ps1'
    $adminLog = Join-Path $scratch 'admin-ops-log'
    if ((Invoke-TestScript $adminOps @('-SetPageFile', '-Execute', '-LogDir', $adminLog)) -ne 2) {
        throw 'invoke-admin-storage-ops.ps1 failed to block -Execute without -ConfirmedByUser.'
    }
    if ((Invoke-TestScript $adminOps @('-SetPageFile', '-LogDir', $adminLog)) -ne 0) {
        throw 'invoke-admin-storage-ops.ps1 Dry-Run failed.'
    }
    $sentinelInst = Join-Path $repo 'skills/windows-storage-ops/scripts/install-drift-sentinel.ps1'
    $sentinelDir  = Join-Path $scratch 'sentinel-inst'
    if ((Invoke-TestScript $sentinelInst @('-InstallDir', $sentinelDir, '-Execute')) -ne 2) {
        throw 'install-drift-sentinel.ps1 failed to block -Execute without -ConfirmedByUser.'
    }
    if ((Invoke-TestScript $sentinelInst @('-InstallDir', $sentinelDir)) -ne 0 -or (Test-Path -LiteralPath $sentinelDir)) {
        throw 'install-drift-sentinel.ps1 Dry-Run failed or mutated InstallDir.'
    }

    # Storage regression: Get-GitWorktreesDetailed distinguishes MISSING_PRUNABLE+LOCKED from CLEAN
    . (Join-Path $repo 'skills/windows-storage-ops/scripts/safe-fs.ps1')
    $wtRepo = Join-Path $scratch 'wt-repo'
    $wtClean = Join-Path $scratch 'wt-clean'
    $wtGone  = Join-Path $scratch 'wt-gone'
    $null = New-Item -ItemType Directory -Path $wtRepo
    & git -C $wtRepo init -q
    & git -C $wtRepo config user.email 'fixture@example.test'
    & git -C $wtRepo config user.name 'Fixture'
    'init' | Set-Content -LiteralPath (Join-Path $wtRepo 'README.md')
    & git -C $wtRepo add README.md
    & git -C $wtRepo commit -q -m 'init'
    & git -C $wtRepo worktree add -q -b 'feat-clean' $wtClean
    if ($LASTEXITCODE) { throw 'Could not create the clean worktree fixture.' }
    & git -C $wtRepo worktree add -q -b 'feat-gone' $wtGone
    if ($LASTEXITCODE) { throw 'Could not create the missing worktree fixture.' }
    & git -C $wtRepo worktree lock $wtGone
    if ($LASTEXITCODE) { throw 'Could not lock the missing worktree fixture.' }
    Remove-Item -LiteralPath $wtGone -Recurse -Force
    $wtParsed = @(Get-GitWorktreesDetailed -RepoPath $wtRepo)
    # Git can print the long spelling of a path created through an 8.3 TEMP alias.
    $parsedClean = $wtParsed | Where-Object Branch -ceq 'feat-clean'
    $parsedGone  = $wtParsed | Where-Object Branch -ceq 'feat-gone'
    if (@($parsedClean).Count -ne 1 -or [IO.Path]::GetFileName($parsedClean.WinPath) -cne 'wt-clean' -or
        $parsedClean.State -ne 'CLEAN' -or $parsedClean.DirtyFiles -ne 0) {
        throw 'Get-GitWorktreesDetailed failed to classify existing clean worktree.'
    }
    if (@($parsedGone).Count -ne 1 -or [IO.Path]::GetFileName($parsedGone.WinPath) -cne 'wt-gone' -or
        $parsedGone.State -ne 'MISSING_PRUNABLE' -or -not $parsedGone.IsLocked -or $parsedGone.DirtyFiles -ne -1) {
        throw 'Get-GitWorktreesDetailed misclassified a missing locked worktree.'
    }

    $envScript = Join-Path $repo 'skills/windows-env-ops/scripts/invoke-env-plan.ps1'
    $null = New-Item -Path $sandboxKey -Force
    Set-ItemProperty -LiteralPath $sandboxKey -Name Path -Type ExpandString -Value '%SystemRoot%\RecoveryFixture'
    $gitConfig = Join-Path $scratch 'fixture.gitconfig'
    @('[core]', '    quotepath = true') | Set-Content -LiteralPath $gitConfig
    $gitLock = "$gitConfig.lock"
    'fixture lock' | Set-Content -LiteralPath $gitLock
    $envPlan = Save-TestPlan 'env-partial' @(
        @{ type = 'path_add_entry'; scope = 'User'; entry = 'D:\RecoveryFixture'; registry_root = $sandboxKey },
        @{ type = 'set_git_config'; key = 'core.quotepath'; value = 'false'; git_config_file = $gitConfig }
    )
    $envRuns = Join-Path $scratch 'env-runs'
    if ((Invoke-TestScript $envScript @('-PlanPath', $envPlan, '-RunsRoot', $envRuns, '-Execute', '-ConfirmedByUser')) -eq 0) {
        throw 'Environment executor hid the injected Git write failure.'
    }
    $envRun = Get-RunDirectory $envRuns
    Assert-TestStep $envRun 'step-0001.json' 'APPLIED'
    Assert-TestStep $envRun 'step-0002.json' 'FAILED'
    Remove-Item -LiteralPath $gitLock
    if ((Invoke-TestScript (Join-Path $envRun 'undo.ps1') @()) -ne 0) { throw 'Environment rollback failed.' }
    $pathEntry = Get-Item -LiteralPath $sandboxKey
    if ($pathEntry.GetValueKind('Path') -ne 'ExpandString' -or
        $pathEntry.GetValue('Path', $null, 'DoNotExpandEnvironmentNames') -ne '%SystemRoot%\RecoveryFixture') {
        throw 'Environment rollback did not restore the original PATH bytes and registry kind.'
    }

    $perf = Join-Path $repo 'skills/windows-perf-ops/scripts/invoke-perf-plan.ps1'
    $wsl = Join-Path $scratch 'fixture.wslconfig'
    'original' | Set-Content -LiteralPath $wsl -NoNewline
    $blocked = Join-Path $scratch 'blocked.wslconfig'
    'unchanged' | Set-Content -LiteralPath $blocked -NoNewline
    $perfPlan = Save-TestPlan 'perf-partial' @(
        @{ type = 'set_wslconfig'; content = 'first'; wslconfig_path = $wsl },
        @{ type = 'set_wslconfig'; content = 'second'; wslconfig_path = $wsl },
        @{ type = 'set_wslconfig'; content = 'blocked'; wslconfig_path = $blocked }
    )
    $perfRuns = Join-Path $scratch 'perf-runs'
    $handle = [IO.File]::Open($blocked, 'Open', 'Read', 'Read')
    try { $perfCode = Invoke-TestScript $perf @('-PlanPath', $perfPlan, '-RunsRoot', $perfRuns, '-Execute', '-ConfirmedByUser') }
    finally { $handle.Dispose() }
    if ($perfCode -eq 0 -or (Get-Content -LiteralPath $wsl) -ne 'second') { throw 'Performance executor hid the injected file write failure.' }
    $perfRun = Get-RunDirectory $perfRuns
    Assert-TestStep $perfRun 'step-0001.json' 'APPLIED'
    Assert-TestStep $perfRun 'step-0002.json' 'APPLIED'
    Assert-TestStep $perfRun 'step-0003.json' 'FAILED'
    if ((Invoke-TestScript (Join-Path $perfRun 'undo.ps1') @()) -ne 0 -or
        (Get-Content -LiteralPath $wsl) -ne 'original' -or (Get-Content -LiteralPath $blocked) -ne 'unchanged') {
        throw 'Performance LIFO rollback did not restore the original fixture.'
    }

    $profileScript = Join-Path $repo 'skills/windows-network-ops/scripts/net-profile.ps1'
    $profileText = Get-Content -LiteralPath $profileScript -Raw
    if ($profileText -match '\b(?:Set-NetIPInterface|New-NetIPAddress|Remove-NetIPAddress)\b' -or
        $profileText -notmatch '\[IP PREVIEW ONLY\]') {
        throw 'Profile switching must leave IPv4 address changes in preview.'
    }
} finally {
    if (Test-Path -LiteralPath $sandboxKey) { Remove-Item -LiteralPath $sandboxKey -Force }
    if ((Resolve-Path -LiteralPath $scratch).Path -eq $scratch -and (Split-Path -Parent $scratch) -eq $temp) {
        Remove-Item -LiteralPath $scratch -Recurse -Force
    }
}
Write-Output 'Storage, environment and performance fault-injection and network preview checks passed.'
