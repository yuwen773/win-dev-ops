#requires -Version 5.1
<#
.SYNOPSIS
    Per-user, zero-admin installer/uninstaller for the silent weekly Storage Drift Sentinel Scheduled Task.
    - Default mode is Dry-Run preview (zero mutations).
    - Requires -Execute -ConfirmedByUser to create files or register/unregister the task.
    - Overwrites logs\sentinel-latest.txt in place (zero log bloat), zero console flash via hidden VBS launcher,
      silent when healthy, and displays a native Windows balloon alert ONLY when >= 1 [WARN] is detected.
    - Generates an automatic LIFO undo script in %LOCALAPPDATA%\windows-storage-ops\logs\.
#>
param(
    [string]$TaskName = 'WindowsStorageOps-DriftSentinel',
    [ValidateSet('Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday')][string]$DayOfWeek = 'Sunday',
    [string]$TriggerTime = '20:00',
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'windows-storage-ops'),
    [switch]$Uninstall,
    [switch]$Execute,
    [switch]$ConfirmedByUser
)

$ErrorActionPreference = 'Stop'
$sentinelSource = Join-Path $PSScriptRoot 'quarterly-audit.ps1'
if (-not (Test-Path -LiteralPath $sentinelSource)) {
    throw "Required sentinel script not found: $sentinelSource"
}
if ($TriggerTime -notmatch '^(?:[01]\d|2[0-3]):[0-5]\d$') {
    throw "Invalid -TriggerTime '$TriggerTime'. Expected 24-hour HH:mm format (e.g. '20:00')."
}
if ($TaskName -notmatch '^[A-Za-z0-9._-]+$') {
    throw "Invalid -TaskName '$TaskName'. Use alphanumeric, '.', '_', or '-' characters only."
}

$isRealRun = ($Execute.IsPresent -and $ConfirmedByUser.IsPresent)
if ($Execute.IsPresent -and -not $ConfirmedByUser.IsPresent) {
    [Console]::Error.WriteLine('AUTHORIZATION GATE BLOCKED: -Execute requires explicit -ConfirmedByUser after user approval.')
    exit 2
}

$wrapperPs1 = Join-Path $InstallDir 'run-sentinel-scheduled.ps1'
$hiddenVbs  = Join-Path $InstallDir 'launch-sentinel-hidden.vbs'
$logDir     = Join-Path $InstallDir 'logs'
$latestLog  = Join-Path $logDir 'sentinel-latest.txt'
$ts         = Get-Date -Format 'yyyyMMdd_HHmmss'
$undoFile   = Join-Path $logDir "undo_scheduled_task_$ts.ps1"

$modeLabel = if ($isRealRun) { 'EXECUTE (AUTHORIZED)' } else { 'DRY-RUN PREVIEW (NO CHANGES)' }
Write-Host "================ DRIFT SENTINEL SCHEDULER : $modeLabel ================" -ForegroundColor Cyan
Write-Host "  TaskName   : $TaskName"
Write-Host "  Schedule   : Weekly on $DayOfWeek at $TriggerTime (StartWhenAvailable, per-user, zero-admin)"
Write-Host "  Action     : $(if ($Uninstall) { 'UNINSTALL task & launcher wrappers' } else { 'INSTALL silent weekly drift sentinel' })"
Write-Host "  InstallDir : $InstallDir"
Write-Host "  Sentinel   : $sentinelSource"

if (-not $isRealRun) {
    Write-Host "`n[DRY-RUN] Planned operations (0 changes applied):" -ForegroundColor Yellow
    if ($Uninstall) {
        Write-Host "  1. Unregister per-user Scheduled Task '$TaskName' (if present)."
        Write-Host "  2. Remove '$wrapperPs1' and '$hiddenVbs' (if present)."
    } else {
        Write-Host "  1. Write '$wrapperPs1' (runs quarterly-audit.ps1, overwrites '$latestLog', balloon alert only on [WARN])."
        Write-Host "  2. Write '$hiddenVbs' (invokes pwsh.exe hidden via WScript.Shell, zero console flash)."
        Write-Host "  3. Register per-user Scheduled Task '$TaskName' ($DayOfWeek $TriggerTime)."
        Write-Host "  4. Save rollback script '$undoFile'."
    }
    Write-Host "`n=== DRY-RUN COMPLETE (NO CHANGES MADE) ===" -ForegroundColor Green
    exit 0
}

if ($Uninstall) {
    try {
        if (Get-Command Unregister-ScheduledTask -ErrorAction SilentlyContinue) {
            $existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
            if ($existing) { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false }
        } else {
            & schtasks.exe /Delete /TN $TaskName /F 2>$null | Out-Null
        }
        foreach ($f in @($wrapperPs1, $hiddenVbs)) {
            if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force }
        }
        Write-Host "[OK] Uninstalled Scheduled Task '$TaskName' and removed launcher wrappers." -ForegroundColor Green
        exit 0
    } catch {
        [Console]::Error.WriteLine("Failed to uninstall '$TaskName': $($_.Exception.Message)")
        exit 1
    }
}

New-Item -ItemType Directory -Path $logDir -Force | Out-Null

# 1. Write rollback script BEFORE mutating Scheduled Task
$undoCode = @"
#requires -Version 5.1
# Auto-generated rollback for Scheduled Task '$TaskName' ($ts)
`$ErrorActionPreference = 'Continue'
if (Get-Command Unregister-ScheduledTask -ErrorAction SilentlyContinue) {
    if (Get-ScheduledTask -TaskName '$TaskName' -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName '$TaskName' -Confirm:`$false
    }
} else {
    & schtasks.exe /Delete /TN '$TaskName' /F 2>`$null | Out-Null
}
foreach (`$f in @('$($wrapperPs1 -replace "'", "''")', '$($hiddenVbs -replace "'", "''")')) {
    if (Test-Path -LiteralPath `$f) { Remove-Item -LiteralPath `$f -Force }
}
Write-Host "Removed Scheduled Task '$TaskName' and launcher files." -ForegroundColor Green
"@
[System.IO.File]::WriteAllText($undoFile, $undoCode, (New-Object System.Text.UTF8Encoding($false)))

# 2. Write scheduled wrapper script
$pwshExe = if (Get-Command pwsh.exe -ErrorAction SilentlyContinue) { 'pwsh.exe' } else { 'powershell.exe' }
$escapedSentinel = $sentinelSource -replace "'", "''"
$escapedLatest   = $latestLog -replace "'", "''"

$wrapperCode = @"
#requires -Version 5.1
param([switch]`$NoPopup)
`$ErrorActionPreference = 'Continue'
`$sentinel  = '$escapedSentinel'
`$latestLog = '$escapedLatest'
`$logDir    = Split-Path -Path `$latestLog -Parent
if (`$logDir -and -not (Test-Path -LiteralPath `$logDir)) { New-Item -ItemType Directory -Path `$logDir -Force | Out-Null }
if (-not (Test-Path -LiteralPath `$sentinel)) { exit 1 }

`$outLines = @(& $pwshExe -NoProfile -ExecutionPolicy Bypass -File `$sentinel -ReportPath `$latestLog 2>&1 | ForEach-Object { [string]`$_ })
`$warns = @(`$outLines | Where-Object { `$_ -match '!!\s*\[WARN\]' } | ForEach-Object { (`$_ -replace '^\s*!!\s*\[WARN\]\s*', '').Trim() })

if (`$warns.Count -gt 0 -and -not `$NoPopup) {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing
        `$icon = New-Object System.Windows.Forms.NotifyIcon
        `$icon.Icon = [System.Drawing.SystemIcons]::Warning
        `$icon.BalloonTipIcon = [System.Windows.Forms.ToolTipIcon]::Warning
        `$icon.BalloonTipTitle = "Storage Drift Sentinel: `$(`$warns.Count) warning(s)"
        `$preview = (`$warns | Select-Object -First 3) -join "`n"
        if (`$preview.Length -gt 200) { `$preview = `$preview.Substring(0, 197) + '...' }
        `$icon.BalloonTipText = "`$preview`nReport: `$latestLog"
        `$icon.Visible = `$true
        `$icon.ShowBalloonTip(10000)
        Start-Sleep -Seconds 11
        `$icon.Dispose()
    } catch {}
}
exit 0
"@
[System.IO.File]::WriteAllText($wrapperPs1, $wrapperCode, (New-Object System.Text.UTF8Encoding($false)))

# 3. Write hidden VBS launcher (zero console window flash)
$vbsEscWrapper = $wrapperPs1 -replace '"', '""'
$vbsCode = @"
Set WshShell = CreateObject("WScript.Shell")
WshShell.Run "$pwshExe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""$vbsEscWrapper""", 0, False
"@
[System.IO.File]::WriteAllText($hiddenVbs, $vbsCode, [System.Text.Encoding]::ASCII)

# 4. Register per-user Scheduled Task
$action   = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "//B //NoLogo `"$hiddenVbs`""
$trigger  = New-ScheduledTaskTrigger -Weekly -DaysOfWeek $DayOfWeek -At $TriggerTime
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
$null = Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings -Description 'Win Dev Ops read-only Storage Drift Sentinel (silent when healthy)' -Force

Write-Host "[OK] Registered per-user Scheduled Task '$TaskName' ($DayOfWeek $TriggerTime)." -ForegroundColor Green
Write-Host "  Wrapper   : $wrapperPs1"
Write-Host "  Launcher  : $hiddenVbs"
Write-Host "  Report    : $latestLog"
Write-Host "  Undo      : $undoFile"
exit 0
