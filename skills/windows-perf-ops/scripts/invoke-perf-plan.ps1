#requires -Version 7.0
<#
.SYNOPSIS
    Dry-Run-first, authorization-gated, split-privilege Windows 10/11 performance
    remediation engine with pre-generated backups and LIFO rollback (undo.ps1 + undo_admin.ps1).

.DESCRIPTION
    - Default mode is Dry-Run (modifies nothing).
    - Execution requires BOTH -Execute and -ConfirmedByUser (exits 2 otherwise).
    - Enforces Anti-Snake-Oil & Protected Service safety guards before any step.
    - Runs user-mode actions first (HKCU StartupApproved, .wslconfig), then packages
      all elevated actions (Power Overlay, Sleep Timeout, Wake-Armed devices, Services
      via sc.exe config, Scheduled Tasks, optional Admin Deep Audit) into ONE UAC .cmd launcher.
#>
param(
    [Parameter(Mandatory = $true)][string]$PlanPath,
    [switch]$Execute,
    [switch]$ConfirmedByUser,
    [string]$RunsRoot,
    [scriptblock]$OnDesktopUserStep,
    [switch]$AllowFixtureTargets
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
. (Join-Path $PSScriptRoot 'perf-common.ps1')
. (Join-Path $PSScriptRoot 'plan-journal.ps1')
$script:AllowFixtureTargets = $AllowFixtureTargets.IsPresent

$plan = Read-JsonFile -Path $PlanPath
if (-not $plan.actions -or @($plan.actions).Count -eq 0) {
    throw "Plan contains no actions[]: $PlanPath"
}

$planName = if ($plan.plan_name) { ($plan.plan_name -replace '[^a-zA-Z0-9_-]', '_') } else { 'perf_plan' }
$actions = @($plan.actions)

# ------------------------------------------------------------------
# 1. Validate every action against Anti-Snake-Oil & Protected Guards
# ------------------------------------------------------------------
$supportedTypes = @(
    'disable_startup_hkcu',
    'set_wslconfig',
    'set_power_overlay',
    'set_power_idle_timeout',
    'disable_wake_device',
    'set_service_manual',
    'disable_scheduled_task',
    'admin_deep_audit'
)

$userActions = @()
$adminActions = @()

foreach ($act in $actions) {
    Test-ActionIsSafe -Action $act
    $t = [string]$act.type
    if ($supportedTypes -notcontains $t) {
        throw "Unsupported action type '$t'. Supported: $($supportedTypes -join ', ')"
    }
    if ($t -in @('disable_startup_hkcu', 'set_wslconfig')) {
        $userActions += $act
    } else {
        $adminActions += $act
    }
}

# ------------------------------------------------------------------
# 2. Authorization Gate (Dual-Switch)
# ------------------------------------------------------------------
if ($Execute -and -not $ConfirmedByUser) {
    Write-Host "BLOCKED: -Execute requires -ConfirmedByUser after explicit user approval." -ForegroundColor Red
    exit 2
}

$mode = if ($Execute) { 'EXECUTE' } else { 'DRY-RUN' }
Write-Output "================================================================"
Write-Output "  Windows Perf Ops - Plan Runner [$mode]"
Write-Output "  Plan: $planName | UserActions=$($userActions.Count) | AdminActions=$($adminActions.Count)"
Write-Output "================================================================"

# ------------------------------------------------------------------
# 3. Preview all actions (runs in both Dry-Run and Execute)
# ------------------------------------------------------------------
$idx = 0
foreach ($act in $actions) {
    $idx++
    $t = [string]$act.type
    $plane = if ($t -in @('disable_startup_hkcu', 'set_wslconfig')) { 'USER ' } else { 'ADMIN' }
    switch ($t) {
        'disable_startup_hkcu' {
            Write-Output ("[{0:D2}][$plane] disable_startup_hkcu   : Name='{1}' (via StartupApproved\Run = 0x03)" -f $idx, $act.entry_name)
        }
        'set_wslconfig' {
            Write-Output ("[{0:D2}][$plane] set_wslconfig          : Path='{1}'" -f $idx, $(if ($act.wslconfig_path) { $act.wslconfig_path } else { "$env:USERPROFILE\.wslconfig" }))
        }
        'set_power_overlay' {
            $guid = Resolve-OverlayGuid ([string]$act.target_overlay)
            $scope = if ($act.power_source) { ([string]$act.power_source).ToUpperInvariant() } else { 'AC' }
            Write-Output ("[{0:D2}][$plane] set_power_overlay      : Scope={1} -> {2} ({3})" -f $idx, $scope, (Resolve-OverlayLabel $guid), $guid)
        }
        'set_power_idle_timeout' {
            $scope = if ($act.power_source) { ([string]$act.power_source).ToUpperInvariant() } else { 'AC' }
            Write-Output ("[{0:D2}][$plane] set_power_idle_timeout : {1}/{2} Scope={3} -> {4}s" -f $idx, $act.subgroup, $act.setting, $scope, $act.seconds)
        }
        'disable_wake_device' {
            Write-Output ("[{0:D2}][$plane] disable_wake_device    : Device='{1}' (powercfg /devicedisablewake)" -f $idx, $act.device_name)
        }
        'set_service_manual' {
            $stopFlag = if ($null -eq $act.stop_now) { $true } else { [bool]$act.stop_now }
            Write-Output ("[{0:D2}][$plane] set_service_manual     : Service='{1}' (sc.exe config start= demand, StopNow={2})" -f $idx, $act.service_name, $stopFlag)
        }
        'disable_scheduled_task' {
            Write-Output ("[{0:D2}][$plane] disable_scheduled_task : Task='{1}{2}'" -f $idx, $act.task_path, $act.task_name)
        }
        'admin_deep_audit' {
            Write-Output ("[{0:D2}][$plane] admin_deep_audit       : Read-only sleepstudy + requests + waketimers + thermals" -f $idx)
        }
    }
}

if (-not $Execute) {
    Write-Output ""
    Write-Output "DRY-RUN COMPLETE: 0 changes made."
    Write-Output "To apply after user approval, re-run with: -Execute -ConfirmedByUser"
    exit 0
}

# ------------------------------------------------------------------
# 4. Prepare Run Directory, Backups & LIFO Undo Builders
# ------------------------------------------------------------------
$ts = Get-Date -Format 'yyyyMMdd_HHmmss'
$root = Get-PerfRunsRoot -OverrideRoot $RunsRoot
$runDir = Join-Path $root ("{0}_{1}_{2}" -f $ts, $planName, [guid]::NewGuid().ToString('N').Substring(0, 8))
$backupDir = Join-Path $runDir 'backup'
$null = New-Item -ItemType Directory -Path $backupDir -Force

Copy-Item -LiteralPath $PlanPath -Destination (Join-Path $runDir 'plan.json') -Force

$userUndoSteps = New-Object System.Collections.Generic.List[string]
$adminApplyLines = New-Object System.Collections.Generic.List[string]
$adminUndoSteps = New-Object System.Collections.Generic.List[string]
$logLines = New-Object System.Collections.Generic.List[string]
$commonPath = Join-Path $runDir 'perf-common.ps1'
$journalPath = Join-Path $runDir 'plan-journal.ps1'
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'perf-common.ps1') -Destination $commonPath
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'plan-journal.ps1') -Destination $journalPath
$undoUserPath = Join-Path $runDir 'undo.ps1'
$undoUserHeader = @('#requires -Version 7.0', '$ErrorActionPreference = "Stop"')
function Protect-PerfStep {
    Save-PlanUndo -Path $undoUserPath -Header $undoUserHeader -Steps $userUndoSteps.ToArray()
    if ($OnDesktopUserStep) { & $OnDesktopUserStep $userStep 'PREPARED' $act $runDir }
    Write-PlanStepStatus -Directory $runDir -Index $userStep -Type $t -Status 'PREPARED'
}

function Add-RunLog([string]$Msg) {
    $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $Msg
    $logLines.Add($line)
    Write-AtomicPlanText -Path (Join-Path $runDir 'run.log') -Text ($logLines -join [Environment]::NewLine)
    Write-Output $line
}

Add-RunLog "Run directory: $runDir"

# ------------------------------------------------------------------
# 5. Execute User-Mode Actions Immediately
# ------------------------------------------------------------------
$userStep = 0
foreach ($act in $userActions) {
    $userStep++
    $t = [string]$act.type
    try {
        if ($t -eq 'disable_startup_hkcu') {
            $regPath = if ($act.registry_root) { [string]$act.registry_root } else {
                'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run'
            }
            $name = [string]$act.entry_name
            $regLiteral = $regPath.Replace("'", "''")
            $nameLiteral = $name.Replace("'", "''")
            $exists = Test-Path -LiteralPath $regPath
            $existingProp = if ($exists) { Get-ItemProperty -LiteralPath $regPath -Name $name -ErrorAction SilentlyContinue }
            if ($existingProp -and $null -ne $existingProp.$name) {
                $oldB64 = [Convert]::ToBase64String([byte[]]$existingProp.$name)
                $userUndoSteps.Add("Set-ItemProperty -LiteralPath '$regLiteral' -Name '$nameLiteral' -Type Binary -Value ([Convert]::FromBase64String('$oldB64'))")
            } else {
                $userUndoSteps.Add("if (Get-ItemProperty -LiteralPath '$regLiteral' -Name '$nameLiteral' -ErrorAction SilentlyContinue) { Remove-ItemProperty -LiteralPath '$regLiteral' -Name '$nameLiteral' }")
            }
            Protect-PerfStep
            if (-not $exists) { $null = New-Item -Path $regPath -Force }
            $disabledBytes = [byte[]]@(3, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
            Set-ItemProperty -LiteralPath $regPath -Name $name -Type Binary -Value $disabledBytes
            Add-RunLog "USER OK: Disabled StartupApproved entry '$name'"
        } else {
            $cfgPath = if ($act.wslconfig_path) { [string]$act.wslconfig_path } else { Join-Path $env:USERPROFILE '.wslconfig' }
            $cfgLiteral = $cfgPath.Replace("'", "''")
            $bakFile = Join-Path $backupDir "wslconfig-$userStep.bak"
            $bakLiteral = $bakFile.Replace("'", "''")
            if (Test-Path -LiteralPath $cfgPath) {
                Copy-Item -LiteralPath $cfgPath -Destination $bakFile
                $userUndoSteps.Add("Copy-Item -LiteralPath '$bakLiteral' -Destination '$cfgLiteral' -Force")
            } else {
                $userUndoSteps.Add("if (Test-Path -LiteralPath '$cfgLiteral' -PathType Leaf) { Remove-Item -LiteralPath '$cfgLiteral' -Force }")
            }
            Protect-PerfStep
            Write-AtomicPlanText -Path $cfgPath -Text ([string]$act.content)
            Add-RunLog "USER OK: Wrote .wslconfig at $cfgPath"
        }
        Write-PlanStepStatus -Directory $runDir -Index $userStep -Type $t -Status 'APPLIED'
        if ($OnDesktopUserStep) { & $OnDesktopUserStep $userStep 'APPLIED' $act $runDir }
    } catch {
        if (-not $OnDesktopUserStep) { Write-PlanStepStatus -Directory $runDir -Index $userStep -Type $t -Status 'FAILED' }
        throw
    }
}
if (-not (Test-Path -LiteralPath $undoUserPath)) {
    Save-PlanUndo -Path $undoUserPath -Header $undoUserHeader -Steps @()
}

# ------------------------------------------------------------------
# 6. Build Single Elevated Admin Script + Pre-Generated LIFO undo_admin.ps1
# ------------------------------------------------------------------
$adminLogPath = Join-Path $runDir 'admin_apply.log'
$adminScriptPath = Join-Path $runDir 'admin_apply.ps1'
$adminCmdPath = Join-Path $runDir 'run_admin_perf.cmd'
$undoAdminPath = Join-Path $runDir 'undo_admin.ps1'
$undoAdminCmdPath = Join-Path $runDir 'run_undo_admin.cmd'

if ($adminActions.Count -gt 0) {
    $null = New-Item -ItemType Directory -Path (Join-Path $runDir 'admin-steps')
    $adminApplyLines.Add('#requires -Version 7.0')
    $adminApplyLines.Add('$ErrorActionPreference = "Stop"')
    $adminApplyLines.Add('$PSNativeCommandUseErrorActionPreference = $true')
    $adminApplyLines.Add('[Console]::OutputEncoding = [System.Text.Encoding]::UTF8')
    $adminApplyLines.Add(". '$commonPath'")
    $adminApplyLines.Add(". '$journalPath'")
    $adminApplyLines.Add("Start-Transcript -Path '$adminLogPath' -Force | Out-Null")
    $adminApplyLines.Add('if (-not (Test-IsAdministrator)) { Write-Host "ERROR: Must run as Administrator." -ForegroundColor Red; Stop-Transcript | Out-Null; exit 1 }')

    # Snapshot active power scheme before any power change
    $hasPowerChange = @($adminActions | Where-Object { $_.type -in @('set_power_overlay', 'set_power_idle_timeout') }).Count -gt 0
    if ($hasPowerChange) {
        $schemeLine = (powercfg /getactivescheme 2>$null) -join ' '
        $activeGuid = if ($schemeLine -match '([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})') { $Matches[1] } else { '' }
        $powBak = Join-Path $backupDir 'active_power_scheme.pow'
        if ($activeGuid) {
            $adminApplyLines.Add("powercfg /export '$powBak' $activeGuid | Out-Null")
            $adminApplyLines.Add("Write-Output 'BACKUP OK: Exported power scheme $activeGuid -> $powBak'")
        }
    }

    $adminStep = 0
    foreach ($act in $adminActions) {
        $adminStep++
        $applyStart = $adminApplyLines.Count
        $undoStart = $adminUndoSteps.Count
        $t = [string]$act.type
        if ($t -eq 'set_power_overlay') {
            $targetGuid = Resolve-OverlayGuid ([string]$act.target_overlay)
            $scope = if ($act.power_source) { ([string]$act.power_source).ToUpperInvariant() } else { 'AC' }
            $regKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes'
            $valName = if ($scope -eq 'DC') { 'ActiveOverlayDcPowerScheme' } else { 'ActiveOverlayAcPowerScheme' }
            $priorVal = (Get-ItemProperty -LiteralPath $regKey -Name $valName -ErrorAction SilentlyContinue).$valName
            if (-not $priorVal) { $priorVal = '00000000-0000-0000-0000-000000000000' }

            $adminApplyLines.Add("Initialize-WinPerfNativeTypes")
            $adminApplyLines.Add("`$g = [Guid]::Parse('$targetGuid'); `$rc = [WinPerfOpsNative]::PowerSetActiveOverlayScheme([ref]`$g)")
            $adminApplyLines.Add("if (`$rc -ne 0) { throw 'Power overlay API failed' }")
            $adminApplyLines.Add("Write-Output 'ADMIN OK: Power Overlay $scope -> $targetGuid'")

            $adminUndoSteps.Add("Initialize-WinPerfNativeTypes; `$g = [Guid]::Parse('$priorVal'); `$rc = [WinPerfOpsNative]::PowerSetActiveOverlayScheme([ref]`$g); if (`$rc -ne 0) { throw 'Power overlay restore failed' }")
        }
        elseif ($t -eq 'set_power_idle_timeout') {
            $scope = if ($act.power_source) { ([string]$act.power_source).ToUpperInvariant() } else { 'AC' }
            $sub = [string]$act.subgroup
            $set = [string]$act.setting
            $sec = [int]$act.seconds
            $prior = Get-PowerIdleSeconds -SubgroupAlias $sub -SettingAlias $set
            $priorSec = if ($scope -eq 'DC') { $prior.DcSeconds } else { $prior.AcSeconds }
            if ($null -eq $priorSec) { throw "Could not read the previous $sub/$set timeout." }
            $pcCmd = if ($scope -eq 'DC') { '/setdcvalueindex' } else { '/setacvalueindex' }

            $adminApplyLines.Add("powercfg $pcCmd SCHEME_CURRENT $sub $set $sec")
            $adminApplyLines.Add("powercfg /setactive SCHEME_CURRENT")
            $adminApplyLines.Add("Write-Output 'ADMIN OK: $sub/$set ($scope) -> ${sec}s (was ${priorSec}s)'")

            if ($null -ne $priorSec) {
                $adminUndoSteps.Add("powercfg $pcCmd SCHEME_CURRENT $sub $set $priorSec; powercfg /setactive SCHEME_CURRENT; Write-Output 'RESTORED $sub/$set ($scope) -> ${priorSec}s'")
            }
        }
        elseif ($t -eq 'disable_wake_device') {
            $device = [string]$act.device_name
            $wakeDevices = @(powercfg /devicequery wake_armed)
            if ($LASTEXITCODE -ne 0) { throw 'Could not back up wake-armed devices.' }
            if ($wakeDevices.Trim() -notcontains $device) { continue }
            $dev = $device.Replace("'", "''")
            $adminApplyLines.Add("powercfg /devicedisablewake '$dev'")
            $adminApplyLines.Add("Write-Output 'ADMIN OK: Disabled wake_armed for $dev'")
            $adminUndoSteps.Add("powercfg /deviceenablewake '$dev'; Write-Output 'RESTORED wake_armed for $dev'")
        }
        elseif ($t -eq 'set_service_manual') {
            $svcName = ([string]$act.service_name).Replace("'", "''")
            $stopNow = if ($null -eq $act.stop_now) { $true } else { [bool]$act.stop_now }
            $svcObj = Get-CimInstance Win32_Service -Filter ("Name='" + ([string]$act.service_name).Replace("'", "''") + "'") -ErrorAction SilentlyContinue
            if (-not $svcObj) {
                throw "Could not back up service '$svcName'."
            }
            $priorState = [string]$svcObj.State
            $priorMode = [string]$svcObj.StartMode
            $delayed = (Get-ItemProperty -LiteralPath ("HKLM:\SYSTEM\CurrentControlSet\Services\" + [string]$act.service_name) -Name DelayedAutostart -ErrorAction SilentlyContinue).DelayedAutostart
            $scPrior = switch ($priorMode) {
                'Auto'     { if ($delayed -eq 1) { 'delayed-auto' } else { 'auto' } }
                'Manual'   { 'demand' }
                'Disabled' { 'disabled' }
                default    { 'demand' }
            }

            $adminApplyLines.Add("& sc.exe config `"$svcName`" start= demand | Out-Null")
            if ($stopNow) {
                $adminApplyLines.Add("Stop-Service -Name '$svcName' -Force")
            }
            $adminApplyLines.Add("Write-Output 'ADMIN OK: Service $svcName -> Manual (was $priorMode/$priorState)'")

            $undoSvc = "& sc.exe config `"$svcName`" start= $scPrior | Out-Null"
            if ($priorState -eq 'Running') {
                $undoSvc += "; Start-Service -Name '$svcName'"
            }
            $undoSvc += "; Write-Output 'RESTORED Service $svcName -> $scPrior ($priorState)'"
            $adminUndoSteps.Add($undoSvc)
        }
        elseif ($t -eq 'disable_scheduled_task') {
            $tp = ([string]$act.task_path).Replace("'", "''")
            $tn = ([string]$act.task_name).Replace("'", "''")
            $taskObj = Get-ScheduledTask -TaskPath ([string]$act.task_path) -TaskName ([string]$act.task_name) -ErrorAction SilentlyContinue
            if (-not $taskObj) {
                throw "Could not back up scheduled task '$tp$tn'."
            }
            $wasEnabled = ($taskObj.State -ne 'Disabled')
            $adminApplyLines.Add("Disable-ScheduledTask -TaskPath '$tp' -TaskName '$tn' | Out-Null")
            $adminApplyLines.Add("Write-Output 'ADMIN OK: Disabled ScheduledTask $tp$tn'")
            if ($wasEnabled) {
                $adminUndoSteps.Add("Enable-ScheduledTask -TaskPath '$tp' -TaskName '$tn' | Out-Null; Write-Output 'RESTORED ScheduledTask $tp$tn'")
            }
        }
        elseif ($t -eq 'admin_deep_audit') {
            $deepDir = Join-Path $runDir 'deep_audit'
            $adminApplyLines.Add("New-Item -ItemType Directory -Path '$deepDir' -Force | Out-Null")
            $adminApplyLines.Add("powercfg /sleepstudy /xml /output '$deepDir\sleepstudy.xml' 2>&1 | Out-Null")
            $adminApplyLines.Add("powercfg /sleepstudy /output '$deepDir\sleepstudy.html' 2>&1 | Out-Null")
            $adminApplyLines.Add("powercfg /requests 2>&1 | Out-File -FilePath '$deepDir\power_requests.txt' -Encoding UTF8")
            $adminApplyLines.Add("powercfg /waketimers 2>&1 | Out-File -FilePath '$deepDir\wake_timers.txt' -Encoding UTF8")
            $adminApplyLines.Add("try { Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop | ForEach-Object { '{0}={1}C' -f `$_.InstanceName, [math]::Round((`$_.CurrentTemperature/10)-273.15,1) } | Out-File -FilePath '$deepDir\thermals.txt' -Encoding UTF8 } catch { 'Thermal WMI unavailable: ' + `$_.Exception.Message | Out-File -FilePath '$deepDir\thermals.txt' -Encoding UTF8 }")
            $adminApplyLines.Add("Write-Output 'ADMIN OK: Deep read-only audit saved under $deepDir'")
        }
        Register-GeneratedPlanStep -Apply $adminApplyLines -Undo $adminUndoSteps -ApplyStart $applyStart -UndoStart $undoStart -Index $adminStep -Type $t
    }

    $adminApplyLines.Add('Write-Output "=== ADMIN APPLY COMPLETE ==="')
    $adminApplyLines.Add('Stop-Transcript | Out-Null')
    Write-Utf8Bom -Path $adminScriptPath -Text ($adminApplyLines -join "`r`n")

    # Build LIFO undo_admin.ps1
    $undoAdminOut = New-Object System.Collections.Generic.List[string]
    $undoAdminOut.Add('#requires -Version 7.0')
    $undoAdminOut.Add('$ErrorActionPreference = "Stop"')
    $undoAdminOut.Add('$PSNativeCommandUseErrorActionPreference = $true')
    $undoAdminOut.Add('[Console]::OutputEncoding = [System.Text.Encoding]::UTF8')
    $undoAdminOut.Add(". '$commonPath'")
    $undoAdminOut.Add('if (-not (Test-IsAdministrator)) { Write-Host "ERROR: Must run as Administrator." -ForegroundColor Red; exit 1 }')
    $undoAdminOut.Add('Write-Output "=== Windows Perf Ops: Admin LIFO Undo ==="')
    Save-PlanUndo -Path $undoAdminPath -Header $undoAdminOut.ToArray() -Steps $adminUndoSteps.ToArray()

    $launcherScript = Join-Path $PSScriptRoot 'new-admin-launcher.ps1'
    if (Test-IsAdministrator) {
        Add-RunLog "Running elevated admin steps inline (already Administrator)..."
        & $adminScriptPath
    } else {
        & $launcherScript -TargetScript $adminScriptPath -OutputCmdPath $adminCmdPath -WindowTitle "Windows Perf Ops - Apply (Administrator)"
        & $launcherScript -TargetScript $undoAdminPath -OutputCmdPath $undoAdminCmdPath -WindowTitle "Windows Perf Ops - Undo (Administrator)"
        Add-RunLog "ACTION REQUIRED: Double-click or run ONE elevated launcher: $adminCmdPath"
    }
}

$runLogPath = Join-Path $runDir 'run.log'
Write-Utf8Bom -Path $runLogPath -Text ($logLines -join "`r`n")

Write-Output ""
Write-Output "================================================================"
Write-Output "  Run Dir    : $runDir"
Write-Output "  User Undo  : $undoUserPath"
if ($adminActions.Count -gt 0) {
    Write-Output "  Admin Cmd  : $adminCmdPath"
    Write-Output "  Admin Undo : $undoAdminCmdPath"
}
Write-Output "================================================================"
