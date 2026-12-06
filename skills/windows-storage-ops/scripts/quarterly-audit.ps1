#requires -Version 5.1
<#
.SYNOPSIS
    Fast, strictly READ-ONLY Storage Drift Sentinel & Quarterly Health Check (universal, zero hardcoded user paths).
    Monitors:
      1) Fixed volumes free space, RAM pressure & system pagefile.sys bloat
      2) C-drive cache backflow traps & missing native config backstops (uv.toml / pip.ini / .npmrc)
      3) AI agent data & worktree footprint
      4) Secondary Git worktrees (clean idle >=7d, missing/prunable, locked, dirty protected)
      5) Archive build-artifact hygiene (node_modules / .venv / target)
      6) Migration backup TTL (>7d), Temp, Recycle Bin & Windows Storage Sense policy
      7) Everything DB/INI include_file_content flag & dead PATH / stale *_HOME env vars
      8) WSL2 / Docker VHDX sizes & Docker reclaimable space (never auto-starts Docker)
    Zero mutations. Supports -QuietIfHealthy, -ReportPath (overwrite in place), and -FailOnWarn.
#>
param(
    [string[]]$ArchiveRoots = @(),
    [string[]]$ExtraCacheDirs = @(),
    [string[]]$CodeRoots = @(),
    [double]$MinCFreePct = 25,
    [double]$MinCFreeGB = 40,
    [double]$MinDataFreePct = 20,
    [double]$MaxPageFileGB = 16,
    [double]$BackflowWarnGB = 0.2,
    [int]$BackupTtlDays = 7,
    [int]$IdleWorktreeDays = 7,
    [double]$MaxVhdxGB = 25,
    [double]$MaxTempGB = 2.5,
    [double]$MaxRecycleBinGB = 3.0,
    [switch]$QuietIfHealthy,
    [switch]$FailOnWarn,
    [string]$ReportPath = ''
)

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot "safe-fs.ps1")
$sw = [System.Diagnostics.Stopwatch]::StartNew()

$alerts = New-Object System.Collections.Generic.List[string]
$lines  = New-Object System.Collections.Generic.List[string]

function Add-Line([string]$Text) { $lines.Add($Text) }
function Add-Alert([string]$Severity, [string]$Msg) {
    $alerts.Add("[$Severity] $Msg")
    $lines.Add("  !! [$Severity] $Msg")
}
function Get-DirGBQuick([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return 0.0 }
    $st = Get-DirStatsFast -Path $Path
    if ($st) { return [double]$st.GB }
    return 0.0
}

$sysDriveLetter = if ($env:SystemDrive) { $env:SystemDrive.TrimEnd(':') } else { 'C' }
$fixedVols = @(Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' -and $_.Size -gt 1GB } | Sort-Object DriveLetter)
$driveLetters = @($fixedVols | ForEach-Object { [string]$_.DriveLetter })

Add-Line ("================ STORAGE DRIFT SENTINEL ({0}) ================" -f (Get-Date -Format 'yyyy-MM-dd HH:mm'))

# 1. Fixed Volumes, RAM Pressure & PageFile Bloat
Add-Line "`n[1] Disk Space, RAM & PageFile"
foreach ($v in $fixedVols) {
    $dl      = [string]$v.DriveLetter
    $sizeGB  = [math]::Round($v.Size / 1GB, 2)
    $freeGB  = [math]::Round($v.SizeRemaining / 1GB, 2)
    $freePct = [math]::Round($v.SizeRemaining / $v.Size * 100, 1)
    $isSys   = ($dl -ieq $sysDriveLetter)
    $warnLow = if ($isSys) { ($freePct -lt $MinCFreePct -or $freeGB -lt $MinCFreeGB) } else { ($freePct -lt $MinDataFreePct) }
    $status  = if ($warnLow) { 'WARN' } else { 'OK' }
    Add-Line ("  {0}:  Free {1,6} GB / {2,6} GB  ({3,5}%)  [{4}]" -f $dl, $freeGB, $sizeGB, $freePct, $status)
    if ($warnLow) {
        if ($isSys) {
            Add-Alert 'WARN' "${dl}: free space $freeGB GB ($freePct%) below threshold (${MinCFreeGB}GB / ${MinCFreePct}%)"
        } else {
            Add-Alert 'WARN' "${dl}: free space $freeGB GB ($freePct%) below threshold (${MinDataFreePct}%)"
        }
    }
}

$os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
$ramTotalGB = 0.0
if ($os -and $os.TotalVisibleMemorySize -gt 0) {
    $ramTotalGB = [math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
    $ramUsedPct = [math]::Round((($os.TotalVisibleMemorySize - $os.FreePhysicalMemory) / $os.TotalVisibleMemorySize) * 100, 1)
    Add-Line ("  RAM: {0}% used ({1:N1} GB total)" -f $ramUsedPct, $ramTotalGB)
    if ($ramUsedPct -ge 85) { Add-Alert 'INFO' "High RAM pressure ($ramUsedPct% of ${ramTotalGB}GB) — consider windows-perf-ops" }
}

$pfGB = Get-PageFileSizeGB -DriveLetter $sysDriveLetter
if ($null -ne $pfGB) {
    Add-Line ("  {0}:\pagefile.sys: {1} GB" -f $sysDriveLetter, $pfGB)
    if ($pfGB -gt $MaxPageFileGB -or ($ramTotalGB -gt 0 -and $pfGB -ge 16 -and $pfGB -gt $ramTotalGB)) {
        Add-Alert 'WARN' "${sysDriveLetter}:\pagefile.sys is $pfGB GB (cap=${MaxPageFileGB}GB, RAM=${ramTotalGB}GB)"
    }
}

# 2. C-Drive Cache Backflow Traps & Native Config Backstops
Add-Line "`n[2] C-Drive Cache Backflow & Native Config Backstops (warn >= $BackflowWarnGB GB)"
$bfHits = @(Get-CacheBackflowReport -MinWarnGB $BackflowWarnGB)
if ($bfHits.Count -eq 0) {
    Add-Line "  [OK] Zero C-drive cache backflow detected."
} else {
    foreach ($h in $bfHits) {
        if ($h.Kind -eq 'BACKFLOW') {
            Add-Alert 'WARN' ("Backflow detected: {0} = {1} GB at {2} (active {3}={4})" -f $h.Name, $h.GB, $h.Path, $h.EnvVar, $h.EnvValue)
        } else {
            Add-Alert 'INFO' ("Large C: cache [{0}]: {1} = {2} GB ({3})" -f $h.Kind, $h.Name, $h.GB, $h.Path)
        }
    }
}
foreach ($cb in @(Get-NativeConfigBackstops)) {
    if ($cb.NeedsBackstop) {
        Add-Alert 'WARN' ("Missing native config backstop for {0}: {1} is set, but native config file is absent" -f $cb.Tool, $cb.EnvVar)
    }
}

# 3. AI Agent Data & Worktree Footprint (auto-discovered, zero hardcoded user paths)
Add-Line "`n[3] AI Agent Data & Worktree Footprint"
$aiWatch = @(
    @{ Name = 'antigravity\worktrees'; Path = "$env:USERPROFILE\.gemini\antigravity\worktrees"; WarnGB = 1.5 },
    @{ Name = '.claude';               Path = "$env:USERPROFILE\.claude";                       WarnGB = 6.0 },
    @{ Name = '.codex';                Path = "$env:USERPROFILE\.codex";                        WarnGB = 6.0 },
    @{ Name = 'codex-runtimes';        Path = "$env:USERPROFILE\.cache\codex-runtimes";         WarnGB = 3.0 },
    @{ Name = '.t3';                   Path = "$env:USERPROFILE\.t3";                           WarnGB = 5.0 },
    @{ Name = '.workbuddy';            Path = "$env:USERPROFILE\.workbuddy";                    WarnGB = 6.0 },
    @{ Name = '.cursor';               Path = "$env:USERPROFILE\.cursor";                       WarnGB = 5.0 }
)
$aiFound = 0
foreach ($a in $aiWatch) {
    if (Test-Path -LiteralPath $a.Path) {
        $gb = Get-DirGBQuick $a.Path
        if ($gb -ge 0.1) {
            $aiFound++
            $tag = if ($gb -gt $a.WarnGB) { 'WARN' } else { 'OK' }
            Add-Line ("  {0,-24} : {1,5} GB  (budget <= {2} GB) [{3}]" -f $a.Name, $gb, $a.WarnGB, $tag)
            if ($gb -gt $a.WarnGB) {
                $sev = if ($a.Name -match 'worktrees') { 'WARN' } else { 'INFO' }
                Add-Alert $sev ("AI folder {0} ({1} GB) exceeded {2} GB budget" -f $a.Name, $gb, $a.WarnGB)
            }
        }
    }
}
if ($aiFound -eq 0) { Add-Line "  [OK] No large AI agent data directories found." }

# 4. Secondary Git Worktrees (Active Code Roots)
Add-Line "`n[4] Secondary Git Worktrees"
if ($CodeRoots.Count -eq 0) {
    $cands = New-Object System.Collections.Generic.List[string]
    foreach ($dl in $driveLetters) {
        foreach ($rel in @('Dev\active', 'Dev\lab', 'Work\code', 'Projects', 'repos', 'src')) {
            $p = "${dl}:\$rel"
            if (Test-Path -LiteralPath $p) { $cands.Add($p) }
        }
    }
    foreach ($uRel in @('projects', 'Projects', 'source\repos', 'code')) {
        $p = Join-Path $env:USERPROFILE $uRel
        if (Test-Path -LiteralPath $p) { $cands.Add($p) }
    }
    $CodeRoots = @($cands | Sort-Object -Unique)
}
$wtCount = 0; $seenRepos = @{}
foreach ($root in $CodeRoots) {
    if (-not (Test-Path -LiteralPath $root)) { continue }
    foreach ($repo in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
        $rk = $repo.FullName.ToLowerInvariant()
        if ($seenRepos.ContainsKey($rk)) { continue }
        $seenRepos[$rk] = $true
        foreach ($wt in @(Get-GitWorktreesDetailed -RepoPath $repo.FullName)) {
            $wtCount++
            $lockTag = if ($wt.IsLocked) { ' [LOCKED]' } else { '' }
            switch ($wt.State) {
                'MISSING_PRUNABLE' {
                    Add-Alert 'INFO' "Prunable missing worktree$lockTag in $($wt.RepoName): $($wt.WinPath)"
                }
                'UNREADABLE' {
                    Add-Alert 'INFO' "Unreadable/detached worktree$lockTag in $($wt.RepoName): $($wt.WinPath)"
                }
                'DIRTY' {
                    Add-Line ("  [DIRTY=$($wt.DirtyFiles)] $($wt.RepoName) -> $($wt.WinPath)$lockTag (protected)")
                }
                default {
                    Add-Line ("  [CLEAN] $($wt.RepoName) -> $($wt.WinPath) (age ~$($wt.AgeDays)d)$lockTag")
                    if ($null -ne $wt.AgeDays -and $wt.AgeDays -ge $IdleWorktreeDays) {
                        Add-Alert 'WARN' "Idle clean worktree (>=${IdleWorktreeDays}d): $($wt.WinPath)"
                    }
                }
            }
        }
    }
}
if ($wtCount -eq 0) { Add-Line "  [OK] No secondary worktrees in active code roots." }

# 5. Archive Build-Artifact Hygiene
Add-Line "`n[5] Archive Build-Artifact Hygiene"
if ($ArchiveRoots.Count -eq 0) {
    foreach ($v in $fixedVols) {
        foreach ($rel in @('Dev\archive', 'Projects\archive', 'Archive')) {
            $cand = "$($v.DriveLetter):\$rel"
            if (Test-Path -LiteralPath $cand) { $ArchiveRoots += $cand }
        }
    }
}
if ($ArchiveRoots.Count -eq 0) {
    Add-Line "  No archive roots discovered (pass -ArchiveRoots to check specific directories)."
} else {
    foreach ($ar in ($ArchiveRoots | Sort-Object -Unique)) {
        $archArtifacts = @(Get-ChildItem -LiteralPath $ar -Directory -Recurse -Depth 4 -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -in @('node_modules', '.venv', 'venv', 'target') -and $_.FullName -notmatch '(node_modules|\.venv|venv|target).*(\\|/)(node_modules|\.venv|venv|target)' })
        Add-Line ("  $ar -> build artifacts (node_modules/.venv/target): " + $archArtifacts.Count)
        $archArtifacts | Select-Object -First 5 | ForEach-Object { Add-Line "    - $($_.FullName)" }
    }
}

# 6. Migration Backups TTL, Temp, Recycle Bin, Configured Caches & Storage Sense
Add-Line "`n[6] Migration Backups (TTL=${BackupTtlDays}d), Temp, Recycle Bin & Storage Sense"
foreach ($dl in $driveLetters) {
    foreach ($rel in @('Services\docker\migration-backups', 'Services\migration-backups', 'migration-backups')) {
        $br = "${dl}:\$rel"
        if (-not (Test-Path -LiteralPath $br)) { continue }
        foreach ($item in @(Get-ChildItem -LiteralPath $br -Force -ErrorAction SilentlyContinue)) {
            $age = [math]::Round(((Get-Date) - $item.LastWriteTime).TotalDays, 1)
            $szGB = if ($item.PSIsContainer) { Get-DirGBQuick $item.FullName } else { [math]::Round($item.Length / 1GB, 2) }
            if ($szGB -ge 0.5) {
                Add-Line ("  Backup: {0} | {1} GB | age={2}d" -f $item.FullName, $szGB, $age)
                if ($age -gt $BackupTtlDays) {
                    Add-Alert 'WARN' "Expired migration backup (>${BackupTtlDays}d): $($item.FullName) ($szGB GB)"
                }
            }
        }
    }
}

$tempGB = Get-DirGBQuick "$env:LOCALAPPDATA\Temp"
$dlGB   = Get-DirGBQuick "$env:USERPROFILE\Downloads"
$rcTotal = 0.0
$rcParts = New-Object System.Collections.Generic.List[string]
foreach ($dl in $driveLetters) {
    $rcGB = Get-DirGBQuick "${dl}:\`$Recycle.Bin"
    $rcTotal += $rcGB
    $rcParts.Add("${dl}:${rcGB}GB")
}
Add-Line ("  Temp: {0} GB | Downloads: {1} GB | RecycleBin: {2}" -f $tempGB, $dlGB, ($rcParts -join ', '))
if ($tempGB -gt $MaxTempGB) { Add-Alert 'WARN' "Temp is $tempGB GB (> $MaxTempGB GB)" }
if ($rcTotal -gt $MaxRecycleBinGB) { Add-Alert 'WARN' ("Recycle Bins total {0} GB (> $MaxRecycleBinGB GB)" -f [math]::Round($rcTotal, 2)) }

foreach ($extra in $ExtraCacheDirs) {
    if (Test-Path -LiteralPath $extra) {
        Add-Line ("  ExtraCache {0} : {1} GB" -f $extra, (Get-DirGBQuick $extra))
    }
}

$ss = Get-StorageSenseStatus
if ($ss.Available) {
    Add-Line ("  Storage Sense: Enabled=$($ss.Enabled) | Schedule=$($ss.CadenceLabel) | RecycleBin=$($ss.RecycleBinDays)d | Downloads=$($ss.DownloadsDays)d")
    if (-not $ss.Enabled -or $ss.CadenceDays -eq 0) {
        Add-Alert 'INFO' "Windows Storage Sense schedule is $($ss.CadenceLabel) (recommend weekly 2048=7, keep Downloads 32=0)"
    }
}

# 7. Everything Index Health, Dead PATH & Stale Path Env Vars
Add-Line "`n[7] Everything Health, Dead PATH & Stale Env Vars"
$evRoots = @("$env:APPDATA\Everything", "$env:LOCALAPPDATA\Everything")
foreach ($v in $fixedVols) {
    foreach ($sub in @('Program Files', 'Program Files (x86)')) {
        $p = "$($v.DriveLetter):\$sub"
        if (Test-Path -LiteralPath $p) {
            Get-ChildItem -LiteralPath $p -Directory -Filter "*Everything*" -ErrorAction SilentlyContinue | ForEach-Object { $evRoots += $_.FullName }
        }
    }
}
foreach ($er in ($evRoots | Sort-Object -Unique)) {
    if (-not (Test-Path -LiteralPath $er)) { continue }
    Get-ChildItem -LiteralPath $er -Recurse -Depth 2 -Filter "Everything*.db*" -ErrorAction SilentlyContinue | ForEach-Object {
        Add-Line ("  Everything DB {0,-28} : {1,6:N1} MB" -f $_.Name, ($_.Length / 1MB))
    }
    $evIni = Get-ChildItem -LiteralPath $er -Recurse -Depth 2 -Filter "Everything*.ini" -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch 'backup' } | Select-Object -First 1
    if ($evIni) {
        $contentFlag = (Select-String -Path $evIni.FullName -Pattern "^include_file_content=" -ErrorAction SilentlyContinue | Select-Object -First 1).Line
        if ($contentFlag -eq 'include_file_content=1') {
            Add-Alert 'WARN' "Everything INI has include_file_content=1 (eats GBs of RAM & disk)"
        } elseif ($contentFlag) {
            Add-Line "  Everything INI flag: $contentFlag [OK]"
        }
    }
}

foreach ($scope in @('User', 'Machine')) {
    $dead = @(([Environment]::GetEnvironmentVariable('Path', $scope) -split ';') |
        Where-Object { $_ -and $_.Trim() -ne '' -and -not (Test-Path -LiteralPath ([Environment]::ExpandEnvironmentVariables($_))) })
    Add-Line ("  {0,-7} dead PATH entries: {1}" -f $scope, $dead.Count)
    $dead | Select-Object -First 5 | ForEach-Object { Add-Line "    - $_" }

    $vars = [Environment]::GetEnvironmentVariables($scope)
    foreach ($k in ($vars.Keys | Sort-Object)) {
        if ($k -match '(?i)(HOME|DIR|CACHE|MODELS)$' -and $k -notin @('HOMEPATH', 'HOMEDRIVE')) {
            $val = [string]$vars[$k]
            if ($val -match '^[A-Za-z]:\\' -and -not (Test-Path -LiteralPath $val)) {
                Add-Alert 'INFO' "Stale env var [$scope::$k] -> $val (missing)"
            }
        }
    }
}

# 8. WSL2 / Docker VHDX Sizes & Docker Space (Read-Only, never auto-starts Docker)
Add-Line "`n[8] WSL2 / Docker VHDX & Docker Space"
$vhdxList = @(Find-WslAndDockerVhdx -Drives $driveLetters)
foreach ($vx in $vhdxList) {
    Add-Line ("  VHDX: {0} => {1} GB" -f $vx.FullName, $vx.GB)
    if ($vx.IsBackup -and $vx.AgeDays -gt $BackupTtlDays) {
        Add-Alert 'WARN' "Expired VHDX backup (>$BackupTtlDays d): $($vx.FullName) ($($vx.GB) GB)"
    } elseif (-not $vx.IsBackup -and $vx.GB -gt $MaxVhdxGB) {
        Add-Alert 'WARN' "Large VHDX ($($vx.GB) GB > ${MaxVhdxGB} GB): $($vx.FullName) — consider compacting"
    }
}
if (@(Get-Process -Name "com.docker.backend" -ErrorAction SilentlyContinue).Count -gt 0) {
    $dfOut = (docker system df 2>&1 | Out-String).TrimEnd()
    Add-Line $dfOut
} else {
    Add-Line "  Docker Desktop: Stopped (not auto-started)"
}

# 9. Operation Logs & Summary
$logRoot = Join-Path $env:LOCALAPPDATA "windows-storage-ops\logs"
if (Test-Path -LiteralPath $logRoot) {
    $logs = @(Get-ChildItem -LiteralPath $logRoot -File -ErrorAction SilentlyContinue)
    Add-Line ("`n[9] Skill Operation Logs: $($logs.Count) file(s) in $logRoot")
}

$sw.Stop()
$warnCount = @($alerts | Where-Object { $_.StartsWith('[WARN]') }).Count
$statusLabel = if ($alerts.Count -eq 0) {
    'GREEN (ALL CLEAR)'
} elseif ($warnCount -gt 0) {
    "YELLOW ($warnCount warn / $($alerts.Count) total)"
} else {
    "INFO ($($alerts.Count) note(s))"
}
Add-Line ("`n================ SENTINEL RESULT: {0} in {1:N1}s (STRICT READ-ONLY) ================" -f $statusLabel, $sw.Elapsed.TotalSeconds)

if ($ReportPath) {
    $rpDir = Split-Path -Path $ReportPath -Parent
    if ($rpDir -and -not (Test-Path -LiteralPath $rpDir)) { New-Item -ItemType Directory -Path $rpDir -Force | Out-Null }
    $reportText = ($lines -join [Environment]::NewLine) + [Environment]::NewLine
    [System.IO.File]::WriteAllText($ReportPath, $reportText, (New-Object System.Text.UTF8Encoding($false)))
}

if (-not ($QuietIfHealthy -and $alerts.Count -eq 0)) {
    $lines | ForEach-Object { Write-Host $_ }
}
if ($FailOnWarn -and $warnCount -gt 0) { exit 1 }
exit 0
