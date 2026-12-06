#requires -Version 5.1
<#
.SYNOPSIS
    Parameterized, reversible Administrator storage optimizer designed for single-UAC execution via new-admin-task.ps1.
    Supports composable opt-in tasks:
      1) Cap bloated pagefile.sys (with automatic pre-change undo_pagefile_<ts>.ps1)
      2) Compact WSL2 / Docker .vhdx files (Optimize-VHD with automatic diskpart fallback)
      3) Opportunistic read-only Admin diagnostics (SSD SMART, DeliveryOptimization size, VSS shadowstorage)
    Default mode is Dry-Run preview (zero mutations, works non-elevated).
    Mutating actions require -Execute -ConfirmedByUser AND Administrator elevation.
#>
param(
    [switch]$SetPageFile,
    [string]$PageFileDrive = 'C:',
    [ValidateRange(1024, 65536)][int]$PageFileInitialMB = 4096,
    [ValidateRange(1024, 65536)][int]$PageFileMaxMB = 12288,
    [string[]]$CompactVhdxPaths = @(),
    [switch]$StopDockerAndWsl,
    [switch]$RunAdminDiagnostics,
    [switch]$Execute,
    [switch]$ConfirmedByUser,
    [string]$LogDir = (Join-Path $env:LOCALAPPDATA 'windows-storage-ops\logs')
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'safe-fs.ps1')
Disable-ConsoleQuickEdit

# Normalize semicolon-joined VHDX paths (handy when invoked through new-admin-task.ps1)
$vhdxTargets = @(
    $CompactVhdxPaths | ForEach-Object { $_ -split ';' } |
        ForEach-Object { $_.Trim().Trim('"') } |
        Where-Object { $_ -ne '' } |
        Sort-Object -Unique
)

$driveClean = ($PageFileDrive.Trim().TrimEnd('\').TrimEnd(':') + ':')
if ($SetPageFile) {
    if ($driveClean -notmatch '^[A-Za-z]:$') {
        throw "Invalid -PageFileDrive '$PageFileDrive'. Expected drive letter like 'C:'."
    }
    if ($PageFileMaxMB -lt $PageFileInitialMB) {
        throw "PageFileMaxMB ($PageFileMaxMB) must be >= PageFileInitialMB ($PageFileInitialMB)."
    }
}

$hasMutation = ($SetPageFile.IsPresent -or $vhdxTargets.Count -gt 0)
$doDiag = $RunAdminDiagnostics.IsPresent -or (-not $hasMutation)

# Hard Authorization Gate
$isRealRun = ($Execute.IsPresent -and $ConfirmedByUser.IsPresent)
if ($Execute.IsPresent -and -not $ConfirmedByUser.IsPresent) {
    [Console]::Error.WriteLine('AUTHORIZATION GATE BLOCKED: -Execute requires explicit -ConfirmedByUser after user approval.')
    exit 2
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if ($isRealRun -and $hasMutation -and -not $isAdmin) {
    [Console]::Error.WriteLine('ELEVATION REQUIRED: Mutating PageFile or compacting VHDX requires Administrator privileges. Package via new-admin-task.ps1 for a single UAC prompt.')
    exit 2
}

$ts = '{0}_{1}' -f (Get-Date -Format 'yyyyMMdd_HHmmss'), [guid]::NewGuid().ToString('N').Substring(0, 8)
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
$logFile    = Join-Path $LogDir "admin_storage_ops_$ts.log"
$resultFile = Join-Path $LogDir "admin_storage_ops_$ts.json"
$undoFile   = Join-Path $LogDir "undo_pagefile_$ts.ps1"
$modeLabel  = if ($isRealRun) { 'EXECUTE (AUTHORIZED)' } else { 'DRY-RUN PREVIEW (NO CHANGES)' }

Start-Transcript -Path $logFile -Force | Out-Null
$failures = 0
$stepResults = New-Object System.Collections.Generic.List[object]

try {
    Write-Host "================ ADMIN STORAGE OPTIMIZER : $modeLabel ================" -ForegroundColor Cyan
    Write-Host "  IS_ADMIN  : $isAdmin"
    Write-Host "  Log File  : $logFile"
    Write-Host "  Tasks     : SetPageFile=$($SetPageFile.IsPresent) | CompactVHDX=$($vhdxTargets.Count) | Diagnostics=$doDiag"

    if (-not $isRealRun) {
        Write-Host "`n[DRY-RUN] Planned operations (0 changes applied):" -ForegroundColor Yellow
        if ($SetPageFile) {
            Write-Host "  - PageFile: Configure $driveClean\pagefile.sys Initial=${PageFileInitialMB}MB Max=${PageFileMaxMB}MB (generates $undoFile; takes effect on next reboot)."
        }
        foreach ($vx in $vhdxTargets) {
            $exists = Test-Path -LiteralPath $vx -PathType Leaf
            $szGB = if ($exists) { [math]::Round((Get-Item -LiteralPath $vx).Length / 1GB, 2) } else { 0 }
            $method = if (Get-Command Optimize-VHD -ErrorAction SilentlyContinue) { 'Optimize-VHD' } else { 'diskpart compact vdisk' }
            Write-Host "  - VHDX Compact ($method): $vx (Exists=$exists, Size=${szGB}GB, StopDockerAndWsl=$($StopDockerAndWsl.IsPresent))"
        }
        if ($doDiag) {
            Write-Host "  - Read-Only Admin Diagnostics: SSD SMART counters, DeliveryOptimization cache size, vssadmin shadowstorage."
        }
        Write-Host "`n=== DRY-RUN COMPLETE (NO CHANGES MADE) ===" -ForegroundColor Green
        exit 0
    }

    # --- Task 1: PageFile Capping ---
    if ($SetPageFile) {
        Write-Host "`n[Task: PageFile] Configuring $driveClean\pagefile.sys (${PageFileInitialMB}-${PageFileMaxMB} MB)..." -ForegroundColor Yellow
        try {
            $cs = Get-CimInstance -ClassName Win32_ComputerSystem
            $prevAuto = [bool]$cs.AutomaticManagedPagefile
            $prevSettings = @(Get-CimInstance -ClassName Win32_PageFileSetting -ErrorAction SilentlyContinue)

            # Write exact-state undo script BEFORE mutating
            $undoLines = New-Object System.Collections.Generic.List[string]
            $undoLines.Add('#requires -Version 5.1')
            $undoLines.Add("# Auto-generated PageFile rollback ($ts)")
            $undoLines.Add('$ErrorActionPreference = "Stop"')
            $undoLines.Add('$cs = Get-CimInstance -ClassName Win32_ComputerSystem')
            if ($prevAuto) {
                $undoLines.Add('Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = $true }')
                $undoLines.Add('Write-Host "Restored AutomaticManagedPagefile = True. Reboot to apply." -ForegroundColor Green')
            } else {
                $undoLines.Add('Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = $false }')
                foreach ($ps in $prevSettings) {
                    $escName = ([string]$ps.Name) -replace "'", "''"
                    $escWql  = ([string]$ps.Name) -replace '\\', '\\\\'
                    $undoLines.Add("`$pf = Get-CimInstance -ClassName Win32_PageFileSetting -Filter `"Name='$escWql'`" -ErrorAction SilentlyContinue")
                    $undoLines.Add("if (`$pf) { Set-CimInstance -InputObject `$pf -Property @{ InitialSize = $($ps.InitialSize); MaximumSize = $($ps.MaximumSize) } } else { New-CimInstance -ClassName Win32_PageFileSetting -Property @{ Name = '$escName'; InitialSize = $($ps.InitialSize); MaximumSize = $($ps.MaximumSize) } | Out-Null }")
                }
                $undoLines.Add('Write-Host "Restored previous custom PageFile settings. Reboot to apply." -ForegroundColor Green')
            }
            [System.IO.File]::WriteAllLines($undoFile, [string[]]$undoLines.ToArray(), (New-Object System.Text.UTF8Encoding($false)))
            Write-Host "  [Undo] Saved rollback script: $undoFile" -ForegroundColor Gray

            if ($prevAuto) {
                Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = $false }
            }
            $pfTarget = "$driveClean\pagefile.sys"
            $wqlTarget = $pfTarget -replace '\\', '\\\\'
            $existingPf = Get-CimInstance -ClassName Win32_PageFileSetting -Filter "Name='$wqlTarget'" -ErrorAction SilentlyContinue
            if ($existingPf) {
                Set-CimInstance -InputObject $existingPf -Property @{ InitialSize = $PageFileInitialMB; MaximumSize = $PageFileMaxMB }
            } else {
                New-CimInstance -ClassName Win32_PageFileSetting -Property @{ Name = $pfTarget; InitialSize = $PageFileInitialMB; MaximumSize = $PageFileMaxMB } | Out-Null
            }
            $pfVerify = @(Get-CimInstance -ClassName Win32_PageFileSetting -ErrorAction SilentlyContinue)
            Write-Host '  [OK] PageFile configured (takes effect after next reboot):' -ForegroundColor Green
            ($pfVerify | Select-Object Name, InitialSize, MaximumSize | Format-Table -AutoSize | Out-String).TrimEnd() | Write-Host
            $stepResults.Add([PSCustomObject]@{ Task = 'SetPageFile'; Status = 'OK'; Target = $pfTarget; Detail = "${PageFileInitialMB}-${PageFileMaxMB} MB"; Undo = $undoFile })
        } catch {
            $failures++
            Write-Host "  [FAILED] PageFile config error: $($_.Exception.Message)" -ForegroundColor Red
            $stepResults.Add([PSCustomObject]@{ Task = 'SetPageFile'; Status = 'FAILED'; Target = "$driveClean\pagefile.sys"; Detail = $_.Exception.Message; Undo = $undoFile })
        }
    }

    # --- Task 2: VHDX Compaction ---
    if ($vhdxTargets.Count -gt 0) {
        if ($StopDockerAndWsl) {
            Write-Host "`n[Task: VHDX] Stopping Docker Desktop & WSL2 before compaction..." -ForegroundColor Yellow
            Get-Process -Name 'Docker Desktop', 'com.docker.backend', 'com.docker.build' -ErrorAction SilentlyContinue |
                Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 2
            & wsl.exe --shutdown 2>&1 | Out-Null
            Start-Sleep -Seconds 3
        }

        foreach ($vx in $vhdxTargets) {
            Write-Host "`n[Task: VHDX] Compacting $vx ..." -ForegroundColor Yellow
            if (-not (Test-Path -LiteralPath $vx -PathType Leaf)) {
                Write-Host "  [SKIPPED] VHDX not found: $vx" -ForegroundColor DarkYellow
                $stepResults.Add([PSCustomObject]@{ Task = 'CompactVHDX'; Status = 'SKIPPED'; Target = $vx; Detail = 'File not found' })
                continue
            }
            if ([System.IO.Path]::GetExtension($vx) -ine '.vhdx') {
                $failures++
                Write-Host "  [FAILED] Refused non-.vhdx file: $vx" -ForegroundColor Red
                $stepResults.Add([PSCustomObject]@{ Task = 'CompactVHDX'; Status = 'FAILED'; Target = $vx; Detail = 'Not a .vhdx file' })
                continue
            }
            try {
                $beforeBytes = (Get-Item -LiteralPath $vx).Length
                Write-Host ("  Before size: {0:N2} GB" -f ($beforeBytes / 1GB))
                if (Get-Command Optimize-VHD -ErrorAction SilentlyContinue) {
                    Write-Host '  Method: Optimize-VHD -Mode Full'
                    Optimize-VHD -Path $vx -Mode Full
                } else {
                    Write-Host '  Method: diskpart (attach readonly -> compact vdisk -> detach)'
                    $dpFile = Join-Path $env:TEMP "diskpart_compact_$ts.txt"
                    $dpScript = @"
select vdisk file="$vx"
attach vdisk readonly
compact vdisk
detach vdisk
exit
"@
                    [System.IO.File]::WriteAllText($dpFile, $dpScript, [System.Text.Encoding]::ASCII)
                    try {
                        & diskpart.exe /s $dpFile | Write-Host
                        if ($LASTEXITCODE -ne 0) { throw "diskpart exited with code $LASTEXITCODE" }
                    } finally {
                        Remove-Item -LiteralPath $dpFile -Force -ErrorAction SilentlyContinue
                    }
                }
                $afterBytes = (Get-Item -LiteralPath $vx).Length
                $savedGB = [math]::Round(($beforeBytes - $afterBytes) / 1GB, 2)
                Write-Host ("  After size : {0:N2} GB (Reclaimed: {1:N2} GB)" -f ($afterBytes / 1GB), $savedGB) -ForegroundColor Green
                $stepResults.Add([PSCustomObject]@{ Task = 'CompactVHDX'; Status = 'OK'; Target = $vx; BeforeGB = [math]::Round($beforeBytes / 1GB, 2); AfterGB = [math]::Round($afterBytes / 1GB, 2); ReclaimedGB = $savedGB })
            } catch {
                $failures++
                Write-Host "  [FAILED] VHDX compaction error: $($_.Exception.Message)" -ForegroundColor Red
                $stepResults.Add([PSCustomObject]@{ Task = 'CompactVHDX'; Status = 'FAILED'; Target = $vx; Detail = $_.Exception.Message })
            }
        }
    }

    # --- Task 3: Read-Only Admin Diagnostics (SMART / DeliveryOptimization / VSS) ---
    if ($doDiag) {
        Write-Host "`n[Task: Diagnostics] Read-Only Admin Health Check (SMART / DeliveryOptimization / VSS)..." -ForegroundColor Yellow
        if (-not $isAdmin) {
            Write-Host '  [INFO] Not elevated: SMART / DeliveryOptimization / VSS counters may be partial or denied.' -ForegroundColor DarkYellow
        }
        Get-PhysicalDisk -ErrorAction SilentlyContinue | ForEach-Object {
            $rc = $_ | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
            if ($rc) {
                Write-Host ("  SMART ({0}): Temp={1}C | Wear={2}% | ReadErr={3} | WriteErr={4} | PowerOnHours={5}" -f $_.FriendlyName, $rc.Temperature, $rc.Wear, $rc.ReadErrorsUncorrected, $rc.WriteErrorsUncorrected, $rc.PowerOnHours)
            }
        }
        $doPath = Join-Path $env:SystemRoot 'ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization'
        if (Test-Path -LiteralPath $doPath) {
            $doSt = Get-DirStatsFast -Path $doPath
            $doGB = if ($doSt) { $doSt.GB } else { 0 }
            Write-Host ("  DeliveryOptimization cache: {0:N2} GB" -f $doGB)
        }
        Write-Host '  VSS ShadowStorage:'
        (& vssadmin.exe list shadowstorage 2>&1 | Out-String).TrimEnd() | Write-Host
        $stepResults.Add([PSCustomObject]@{ Task = 'AdminDiagnostics'; Status = 'OK'; Target = 'SMART/DO/VSS' })
    }

    $overall = if ($failures -eq 0) { 'SUCCESS' } else { 'PARTIAL_FAILURE' }
    $summary = [PSCustomObject]@{
        Timestamp = $ts
        Mode      = $modeLabel
        Status    = $overall
        LogFile   = $logFile
        UndoFile  = $(if (Test-Path -LiteralPath $undoFile) { $undoFile } else { $null })
        Steps     = @($stepResults.ToArray())
    }
    [System.IO.File]::WriteAllText($resultFile, ($summary | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))

    Write-Host "`n================ ADMIN STORAGE OPS: $overall ================" -ForegroundColor $(if ($failures -eq 0) { 'Green' } else { 'Red' })
    Write-Host "  JSON Report : $resultFile"
    Write-Host "  Full Log    : $logFile"
    if (Test-Path -LiteralPath $undoFile) { Write-Host "  Undo Script : $undoFile" }
    if ($failures -gt 0) { exit 1 }
} finally {
    Stop-Transcript | Out-Null
}
