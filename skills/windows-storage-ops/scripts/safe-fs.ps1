#requires -Version 5.1
<#
.SYNOPSIS
    Safe Windows PowerShell 5.1 file, process, env, git-worktree, and console primitives (v2).
    Dot-source this file inside operational scripts:
        . (Join-Path $PSScriptRoot "safe-fs.ps1")
#>

function Disable-ConsoleQuickEdit {
    <# Prevents accidental mouse clicks in PowerShell console from freezing long-running scripts. #>
    try {
        if (-not ('Win32.ConsoleQuickEdit' -as [type])) {
            Add-Type -Namespace Win32 -Name ConsoleQuickEdit -MemberDefinition @'
                [DllImport("kernel32.dll", SetLastError = true)]
                public static extern IntPtr GetStdHandle(int nStdHandle);
                [DllImport("kernel32.dll", SetLastError = true)]
                public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);
                [DllImport("kernel32.dll", SetLastError = true)]
                public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
'@
        }
        $handle = [Win32.ConsoleQuickEdit]::GetStdHandle(-10)
        [uint32]$mode = 0
        if ([Win32.ConsoleQuickEdit]::GetConsoleMode($handle, [ref]$mode)) {
            $ENABLE_QUICK_EDIT = 0x0040
            $ENABLE_EXTENDED_FLAGS = 0x0080
            $newMode = ($mode -band (-bnot $ENABLE_QUICK_EDIT)) -bor $ENABLE_EXTENDED_FLAGS
            [void][Win32.ConsoleQuickEdit]::SetConsoleMode($handle, $newMode)
        }
    } catch { }
}

function Find-FileLockers {
    <# Uses Windows Restart Manager (rstrtmgr.dll) to find exact PIDs holding file handles (catches GUI apps like Typora/IDE). #>
    param(
        [Parameter(Mandatory = $true)][string[]]$FilePaths
    )
    $valid = @($FilePaths | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) })
    if ($valid.Count -eq 0) { return @() }

    if (-not ('Win32.RestartManagerLocker' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Collections.Generic;
namespace Win32 {
    public class RestartManagerLocker {
        [StructLayout(LayoutKind.Sequential)]
        struct RM_UNIQUE_PROCESS { public int dwProcessId; public System.Runtime.InteropServices.ComTypes.FILETIME ProcessStartTime; }
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct RM_PROCESS_INFO {
            public RM_UNIQUE_PROCESS Process;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string strAppName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)]  public string strServiceShortName;
            public int ApplicationType; public uint AppStatus; public uint TSSessionId;
            [MarshalAs(UnmanagedType.Bool)] public bool bRestartable;
        }
        [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)] static extern int RmStartSession(out uint pSessionHandle, int dwSessionFlags, string strSessionKey);
        [DllImport("rstrtmgr.dll")] static extern int RmEndSession(uint pSessionHandle);
        [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)] static extern int RmRegisterResources(uint pSessionHandle, uint nFiles, string[] rgsFilenames, uint nApplications, IntPtr rgApplications, uint nServices, string[] rgsServiceNames);
        [DllImport("rstrtmgr.dll")] static extern int RmGetList(uint dwSessionHandle, out uint pnProcInfoNeeded, ref uint pnProcInfo, [In, Out] RM_PROCESS_INFO[] rgAffectedApps, ref uint lpdwRebootReasons);
        public static List<string> WhoLocks(string[] paths) {
            var res = new List<string>();
            uint handle; string key = Guid.NewGuid().ToString();
            if (RmStartSession(out handle, 0, key) != 0) return res;
            try {
                if (RmRegisterResources(handle, (uint)paths.Length, paths, 0, IntPtr.Zero, 0, null) != 0) return res;
                uint needed = 0, count = 0, reasons = 0;
                RmGetList(handle, out needed, ref count, null, ref reasons);
                if (needed > 0) {
                    var infos = new RM_PROCESS_INFO[needed]; count = needed;
                    if (RmGetList(handle, out needed, ref count, infos, ref reasons) == 0) {
                        for (int i = 0; i < count; i++) res.Add("PID=" + infos[i].Process.dwProcessId + " (" + infos[i].strAppName + ")");
                    }
                }
            } finally { RmEndSession(handle); }
            return res;
        }
    }
}
'@
    }
    return @([Win32.RestartManagerLocker]::WhoLocks($valid) | Sort-Object -Unique)
}

function Move-DirAtomic {
    <# All-or-nothing same-volume directory move. Never partial-splits a directory on lock/ACL error. #>
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination
    )
    if (-not (Test-Path -LiteralPath $Source)) { return [PSCustomObject]@{ Ok = $false; Status = 'MISSING_SRC'; Message = $Source } }
    if (Test-Path -LiteralPath $Destination)   { return [PSCustomObject]@{ Ok = $false; Status = 'EXISTS_DST';  Message = $Destination } }
    try {
        [System.IO.Directory]::Move($Source, $Destination)
        return [PSCustomObject]@{ Ok = $true; Status = 'MOVED'; Message = "$Source -> $Destination" }
    } catch {
        return [PSCustomObject]@{ Ok = $false; Status = 'LOCKED_OR_DENIED'; Message = $_.Exception.Message }
    }
}

if (-not ('WinDevOps.StoragePath' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;

namespace WinDevOps
{
    public static class StoragePath
    {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern uint GetLongPathName(string shortPath, StringBuilder longPath, uint bufferLength);

        public static string ExpandExistingPath(string path)
        {
            string input = path.StartsWith(@"\\?\") || path.Length < 248 ? path : @"\\?\" + path;
            uint capacity = (uint)Math.Max(input.Length + 1, 260);
            var buffer = new StringBuilder((int)capacity);
            uint length = GetLongPathName(input, buffer, capacity);
            if (length == 0) return path;
            if (length >= capacity)
            {
                buffer = new StringBuilder((int)length + 1);
                length = GetLongPathName(input, buffer, (uint)buffer.Capacity);
                if (length == 0 || length >= buffer.Capacity) return path;
            }
            string expanded = buffer.ToString();
            return expanded.StartsWith(@"\\?\") ? expanded.Substring(4) : expanded;
        }
    }
}
'@
}

function Expand-StorageDeletionPath([string]$Path) {
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    $suffix = [Collections.Generic.List[string]]::new()
    $current = $full
    while (-not [IO.Directory]::Exists($current) -and -not [IO.File]::Exists($current)) {
        $parent = [IO.Path]::GetDirectoryName($current)
        if (-not $parent -or $parent -eq $current) { return $full }
        $suffix.Add([IO.Path]::GetFileName($current))
        $current = $parent
    }
    $expanded = [WinDevOps.StoragePath]::ExpandExistingPath($current)
    for ($index = $suffix.Count - 1; $index -ge 0; $index--) {
        $expanded = [IO.Path]::Combine($expanded, $suffix[$index])
    }
    return [IO.Path]::GetFullPath($expanded).TrimEnd('\')
}

function Assert-StorageDeletionPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    $candidate = if ($Path.StartsWith('\\?\')) { $Path.Substring(4) } else { $Path }
    if ($candidate -notmatch '^[A-Za-z]:\\[^\\]' -or $candidate.Substring(2) -match '[:*?"<>|/\x00-\x1f]') {
        throw 'Protected or invalid deletion target.'
    }
    $full = $candidate.TrimEnd('\')
    $validationPath = Expand-StorageDeletionPath $full
    foreach ($segment in $validationPath.Substring(3).TrimEnd('\').Split('\')) {
        if (-not $segment -or $segment -match '(?i)[. ]$|~\d+(?:\.[^.]+)?$|^(?:CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|$)') {
            throw 'Protected or invalid deletion target.'
        }
    }
    $profile = [Environment]::GetFolderPath('UserProfile').TrimEnd('\')
    $protectedTrees = @($env:windir, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432, $env:ProgramData)
    foreach ($tree in $protectedTrees) {
        if (-not $tree) { continue }
        $protected = $tree.TrimEnd('\')
        if ($validationPath.Equals($protected, 'OrdinalIgnoreCase') -or $validationPath.StartsWith("$protected\", 'OrdinalIgnoreCase') -or
            $protected.StartsWith("$validationPath\", 'OrdinalIgnoreCase')) {
            throw 'Protected deletion target.'
        }
    }
    if ($profile -and ($validationPath.Equals($profile, 'OrdinalIgnoreCase') -or $profile.StartsWith("$validationPath\", 'OrdinalIgnoreCase'))) {
        throw 'Protected deletion target.'
    }
    for ($parent = [IO.Path]::GetDirectoryName($validationPath); $parent; $parent = [IO.Path]::GetDirectoryName($parent)) {
        try { $item = Get-Item -LiteralPath $parent -Force -ErrorAction Stop }
        catch [System.Management.Automation.ItemNotFoundException] { continue }
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Deletion through a reparse point is blocked.' }
    }
    return $full
}

function Remove-LongPathDir {
    <# Safely deletes deep trees (>260 char MAX_PATH) without ever traversing Directory Junctions or symlinks. #>
    param([Parameter(Mandatory = $true)][string]$Path)
    $Path = Assert-StorageDeletionPath $Path
    if (-not (Test-Path -LiteralPath $Path)) { return $true }
    $cleanPath = $Path.TrimEnd('\')
    $item = Get-Item -LiteralPath $cleanPath -Force -ErrorAction SilentlyContinue
    if ($item -and ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) {
        if ($item.PSIsContainer) { [System.IO.Directory]::Delete($cleanPath, $false) }
        else { [System.IO.File]::Delete($cleanPath) }
        return (-not (Test-Path -LiteralPath $cleanPath))
    }

    $longPath = if ($cleanPath.StartsWith('\\?\')) { $cleanPath } else { "\\?\$cleanPath" }

    # Phase 1: Unlink all nested Directory Junctions/Symlinks BEFORE robocopy /MIR
    # (Windows robocopy /MIR /PURGE can traverse destination junctions even with /XJ!)
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($longPath)
    $unlinkFailures = 0
    while ($stack.Count -gt 0) {
        $cur = $stack.Pop()
        try { $subs = [System.IO.Directory]::GetDirectories($cur) } catch { continue }
        foreach ($sub in $subs) {
            try {
                $attrs = [System.IO.File]::GetAttributes($sub)
                if (($attrs -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                    [System.IO.Directory]::Delete($sub, $false)
                } else {
                    $stack.Push($sub)
                }
            } catch {
                $unlinkFailures++
            }
        }
    }
    if ($unlinkFailures -gt 0) { return $false }

    # Phase 2: Now zero ReparsePoints remain inside $cleanPath; safe to mirror-purge >260-char paths
    $empty = Join-Path $env:TEMP ("empty_del_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $empty -Force | Out-Null
    try {
        robocopy $empty $cleanPath /MIR /XJ /XJD /R:1 /W:0 /NFL /NDL /NJH /NJS /NP | Out-Null
        cmd.exe /c "rd /s /q `"$longPath`"" 2>&1 | Out-Null
        return (-not (Test-Path -LiteralPath $cleanPath))
    } finally {
        Remove-Item -LiteralPath $empty -Force -ErrorAction SilentlyContinue
    }
}

function Remove-FilesBestEffort {
    <# Deletes unlocked files inside a live cache directory without aborting on active locks or traversing ReparsePoints/Junctions. #>
    param([Parameter(Mandatory = $true)][string]$Directory)
    $Directory = Assert-StorageDeletionPath $Directory
    $deleted = 0; $locked = 0
    if (-not (Test-Path -LiteralPath $Directory)) {
        return [PSCustomObject]@{ Deleted = 0; Locked = 0 }
    }
    $rootItem = Get-Item -LiteralPath $Directory -Force -ErrorAction SilentlyContinue
    if ($rootItem -and (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)) {
        return [PSCustomObject]@{ Deleted = 0; Locked = 0 }
    }

    $stack = New-Object System.Collections.Generic.Stack[string]
    $dirsToPrune = New-Object System.Collections.Generic.List[string]
    $stack.Push($Directory.TrimEnd('\'))
    while ($stack.Count -gt 0) {
        $cur = $stack.Pop()
        foreach ($entry in @(Get-ChildItem -LiteralPath $cur -Force -ErrorAction SilentlyContinue)) {
            if (($entry.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                continue
            }
            if ($entry.PSIsContainer) {
                $stack.Push($entry.FullName)
                $dirsToPrune.Add($entry.FullName)
            } else {
                try {
                    Remove-Item -LiteralPath $entry.FullName -Force -ErrorAction Stop
                    $deleted++
                } catch {
                    $locked++
                }
            }
        }
    }
    foreach ($d in @($dirsToPrune | Sort-Object Length -Descending)) {
        if ((Get-ChildItem -LiteralPath $d -Force -ErrorAction SilentlyContinue | Measure-Object).Count -eq 0) {
            Remove-Item -LiteralPath $d -Force -ErrorAction SilentlyContinue
        }
    }
    return [PSCustomObject]@{ Deleted = $deleted; Locked = $locked }
}

function Set-EnvVarIdempotent {
    <# Updates User/Machine env var ONLY if value changed (supports empty/$null removal) and syncs current process. #>
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][AllowNull()][AllowEmptyString()][string]$Value,
        [ValidateSet('User','Machine')][string]$Scope = 'User'
    )
    $effective = if ([string]::IsNullOrEmpty($Value)) { $null } else { $Value }
    $current = [Environment]::GetEnvironmentVariable($Name, $Scope)
    if ($current -ne $effective) {
        [Environment]::SetEnvironmentVariable($Name, $effective, $Scope)
        [Environment]::SetEnvironmentVariable($Name, $effective, 'Process')
        return [PSCustomObject]@{ Name = $Name; Scope = $Scope; Changed = $true; Value = $effective }
    }
    [Environment]::SetEnvironmentVariable($Name, $effective, 'Process')
    return [PSCustomObject]@{ Name = $Name; Scope = $Scope; Changed = $false; Value = $effective }
}

function Sync-ProcessEnv {
    <# Refreshes current PowerShell process env vars & Path from Machine + User Registry so CLI verifications never use stale inherited vars. #>
    $preserve = @('Path','USERNAME','USERDOMAIN','USERDOMAIN_ROAMINGPROFILE','USERPROFILE','COMPUTERNAME','LOGONSERVER','HOMEDRIVE','HOMEPATH')
    foreach ($scope in @('Machine','User')) {
        $vars = [Environment]::GetEnvironmentVariables($scope)
        foreach ($k in $vars.Keys) {
            if ($preserve -notcontains $k) {
                [Environment]::SetEnvironmentVariable($k, $vars[$k], 'Process')
            }
        }
    }
    $mPath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $uPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = (@($mPath, $uPath) | Where-Object { $_ }) -join ';'
}

function Repair-GitWorktreesSafe {
    <# Repairs Git worktree bidirectional pointers after a repo move. Immune to PowerShell 5.1 single-item scalar collapse. #>
    param(
        [Parameter(Mandatory = $true)][string]$RepoPath,
        [Parameter(Mandatory = $true)][string[]]$WorktreePaths,
        [string]$OldPrefixPattern = ''
    )
    $existing = @($WorktreePaths | Where-Object { $_ -and (Test-Path -LiteralPath $_) })
    foreach ($wt in $existing) {
        git -C $RepoPath worktree repair $wt 2>&1 | Out-Null
    }
    $list = @(git -C $RepoPath worktree list 2>$null)
    $stale = if ($OldPrefixPattern) { @($list | Where-Object { $_ -match $OldPrefixPattern }) } else { @() }
    return [PSCustomObject]@{
        Repo          = $RepoPath
        TotalCount    = $list.Count
        StaleOldCount = $stale.Count
        StaleEntries  = $stale
    }
}

function Get-DirStatsFast {
    <# Multi-threaded native NTFS size + file count via robocopy /L /XJ (supports en-US & zh-CN). #>
    param([Parameter(Mandatory = $true)][string]$Path, [switch]$RequireMeasured)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    if ($RequireMeasured) {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if ($item.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline)) {
            throw 'Directory is a reparse point or offline.'
        }
    }
    $out = @(robocopy $Path "NULL" /L /E /BYTES /NFL /NDL /NJH /XJ /R:0 /W:0 /MT:8 2>$null)
    $copyExit = $LASTEXITCODE
    $files = 0L; $bytes = 0L
    $filesMeasured = $false; $bytesMeasured = $false
    foreach ($line in $out) {
        if ($line -match '^\s*(?:Files|文件)\s*:\s*(\d+)') { $files = [int64]$Matches[1]; $filesMeasured = $true }
        elseif ($line -match '^\s*(?:Bytes|字节)\s*:\s*(\d+)') { $bytes = [int64]$Matches[1]; $bytesMeasured = $true }
    }
    if ($RequireMeasured -and ($copyExit -ge 8 -or -not ($filesMeasured -and $bytesMeasured))) {
        throw "Directory measurement is incomplete (robocopy exit $copyExit)."
    }
    return [PSCustomObject]@{
        Path  = $Path
        Files = $files
        GB    = [math]::Round($bytes / 1GB, 2)
        Bytes = $bytes
    }
}

function Get-PageFileSizeGB {
    <# Non-admin, PS 5.1 + pwsh 7 compatible pagefile.sys size probe via directory enumeration + CIM fallback. #>
    param([string]$DriveLetter = 'C')
    $dl = $DriveLetter.TrimEnd(':', '\')
    $entry = Get-ChildItem -LiteralPath "${dl}:\" -Filter 'pagefile.sys' -Force -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($entry -and $entry.Length -gt 0) {
        return [math]::Round($entry.Length / 1GB, 2)
    }
    $pf = Get-CimInstance Win32_PageFileUsage -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -like "${dl}:*" } | Select-Object -First 1
    if ($pf -and $pf.AllocatedBaseSize -gt 0) {
        return [math]::Round($pf.AllocatedBaseSize / 1024.0, 2)
    }
    return $null
}

function Get-GitWorktreesDetailed {
    <# Parses `git worktree list --porcelain` safely, distinguishing CLEAN, DIRTY, MISSING/PRUNABLE, LOCKED, and UNREADABLE secondary worktrees. #>
    param([Parameter(Mandatory = $true)][string]$RepoPath)
    if (-not (Test-Path -LiteralPath (Join-Path $RepoPath '.git\worktrees'))) { return @() }
    $rawLines = @(git -C $RepoPath worktree list --porcelain 2>$null)
    if ($LASTEXITCODE -ne 0 -or $rawLines.Count -eq 0) { return @() }

    $records = New-Object System.Collections.Generic.List[object]
    $cur = $null
    foreach ($line in ($rawLines + @(''))) {
        if ($line -match '^worktree (.+)$') {
            $cur = [ordered]@{
                RawPath    = $Matches[1].Trim()
                WinPath    = ($Matches[1].Trim() -replace '/', '\')
                Branch     = ''
                IsDetached = $false
                IsLocked   = $false
                LockReason = ''
                IsPrunable = $false
                PruneReason = ''
            }
        } elseif ($null -ne $cur) {
            if ($line -match '^branch refs/heads/(.+)$') { $cur.Branch = $Matches[1] }
            elseif ($line -match '^branch (.+)$')       { $cur.Branch = $Matches[1] }
            elseif ($line -eq 'detached')               { $cur.IsDetached = $true; if (-not $cur.Branch) { $cur.Branch = 'HEAD(detached)' } }
            elseif ($line -match '^locked(?:\s+(.*))?$')   { $cur.IsLocked = $true; $cur.LockReason = [string]$Matches[1] }
            elseif ($line -match '^prunable(?:\s+(.*))?$') { $cur.IsPrunable = $true; $cur.PruneReason = [string]$Matches[1] }
            elseif ($line.Trim() -eq '') {
                $records.Add([PSCustomObject]$cur)
                $cur = $null
            }
        }
    }

    $results = New-Object System.Collections.Generic.List[object]
    for ($i = 1; $i -lt $records.Count; $i++) {
        $rec = $records[$i]
        $exists = Test-Path -LiteralPath $rec.WinPath -PathType Container
        $state = 'CLEAN'
        $dirtyCount = -1
        $ageDays = $null

        if (-not $exists -or $rec.IsPrunable) {
            $state = 'MISSING_PRUNABLE'
        } else {
            try {
                $item = Get-Item -LiteralPath $rec.WinPath -Force -ErrorAction Stop
                $ageDays = [math]::Round(((Get-Date) - $item.LastWriteTime).TotalDays, 0)
            } catch {}
            $stOut = @(git --no-optional-locks -C $rec.WinPath status --porcelain 2>$null)
            if ($LASTEXITCODE -ne 0) {
                $state = 'UNREADABLE'
            } else {
                $dirtyCount = $stOut.Count
                $state = if ($dirtyCount -gt 0) { 'DIRTY' } else { 'CLEAN' }
            }
        }

        $results.Add([PSCustomObject]@{
            RepoPath    = $RepoPath
            RepoName    = (Split-Path -Path $RepoPath -Leaf)
            RawPath     = $rec.RawPath
            WinPath     = $rec.WinPath
            Branch      = $(if ($rec.Branch) { $rec.Branch } else { 'unknown' })
            Exists      = $exists
            IsLocked    = $rec.IsLocked
            IsPrunable  = $rec.IsPrunable
            State       = $state
            DirtyFiles  = $dirtyCount
            AgeDays     = $ageDays
        })
    }
    return @($results.ToArray())
}

function Get-EffectiveEnvVar {
    param([Parameter(Mandatory = $true)][string]$Name)
    $u = [Environment]::GetEnvironmentVariable($Name, 'User')
    if (-not [string]::IsNullOrWhiteSpace($u)) { return $u }
    $m = [Environment]::GetEnvironmentVariable($Name, 'Machine')
    if (-not [string]::IsNullOrWhiteSpace($m)) { return $m }
    return $null
}

function Get-CacheBackflowReport {
    <# Detects C-drive cache backflow (env var points off C:, yet default C: path regrew) and large unredirected dev caches. #>
    param([double]$MinWarnGB = 0.2, [ref]$Coverage)
    $sysDrive = if ($env:SystemDrive) { $env:SystemDrive } else { 'C:' }
    $pairs = @(
        @{ Name = '.rustup';          EnvVar = 'RUSTUP_HOME';              DefaultPath = "$env:USERPROFILE\.rustup";            ConfigHint = '' },
        @{ Name = '.cargo';           EnvVar = 'CARGO_HOME';               DefaultPath = "$env:USERPROFILE\.cargo";             ConfigHint = '' },
        @{ Name = 'uv\cache';         EnvVar = 'UV_CACHE_DIR';             DefaultPath = "$env:LOCALAPPDATA\uv\cache";          ConfigHint = '%APPDATA%\uv\uv.toml' },
        @{ Name = 'pip\cache';        EnvVar = 'PIP_CACHE_DIR';            DefaultPath = "$env:LOCALAPPDATA\pip\cache";         ConfigHint = '%APPDATA%\pip\pip.ini' },
        @{ Name = 'ms-playwright';    EnvVar = 'PLAYWRIGHT_BROWSERS_PATH'; DefaultPath = "$env:LOCALAPPDATA\ms-playwright";     ConfigHint = '' },
        @{ Name = '.cache\puppeteer'; EnvVar = 'PUPPETEER_CACHE_DIR';      DefaultPath = "$env:USERPROFILE\.cache\puppeteer";   ConfigHint = '' },
        @{ Name = 'trivy';            EnvVar = 'TRIVY_CACHE_DIR';          DefaultPath = "$env:LOCALAPPDATA\trivy";             ConfigHint = '' },
        @{ Name = 'npm-cache';        EnvVar = 'NPM_CONFIG_CACHE';         DefaultPath = "$env:APPDATA\npm-cache";              ConfigHint = '%USERPROFILE%\.npmrc' },
        @{ Name = 'npm-cache(local)'; EnvVar = 'NPM_CONFIG_CACHE';         DefaultPath = "$env:LOCALAPPDATA\npm-cache";         ConfigHint = '%USERPROFILE%\.npmrc' },
        @{ Name = 'pnpm\store';       EnvVar = 'PNPM_STORE_DIR';           DefaultPath = "$env:LOCALAPPDATA\pnpm\store";        ConfigHint = '%LOCALAPPDATA%\pnpm\config\rc' },
        @{ Name = '.gradle';          EnvVar = 'GRADLE_USER_HOME';         DefaultPath = "$env:USERPROFILE\.gradle";            ConfigHint = '' },
        @{ Name = 'huggingface';      EnvVar = 'HF_HOME';                  DefaultPath = "$env:USERPROFILE\.cache\huggingface"; ConfigHint = '' },
        @{ Name = 'Code VSIX cache';  EnvVar = '';                         DefaultPath = "$env:APPDATA\Code\CachedExtensionVSIXs"; ConfigHint = '' }
    )

    $hits = New-Object System.Collections.Generic.List[object]
    foreach ($p in $pairs) {
        $defPath = $p.DefaultPath
        try {
            if (-not (Test-Path -LiteralPath $defPath)) { continue }
            $st = Get-DirStatsFast -Path $defPath -RequireMeasured:($null -ne $Coverage)
            if ($null -eq $st -and $null -ne $Coverage) { $Coverage.Value = 'partial' }
        } catch {
            if ($null -eq $Coverage) { throw }
            $Coverage.Value = 'partial'
            continue
        }
        if (-not $st -or $st.GB -lt $MinWarnGB) { continue }
        $envVal = if ($p.EnvVar) { Get-EffectiveEnvVar -Name $p.EnvVar } else { $null }
        $normDef = $defPath.TrimEnd('\').ToLowerInvariant()
        $normEnv = if ($envVal) { $envVal.TrimEnd('\').ToLowerInvariant() } else { '' }
        $kind = 'APP_CACHE'
        if ($p.EnvVar) {
            if ($normEnv -and $normEnv -ne $normDef) {
                $kind = 'BACKFLOW'
            } elseif (-not $normEnv -and $defPath.StartsWith("$sysDrive\", [System.StringComparison]::OrdinalIgnoreCase)) {
                $kind = 'UNREDIRECTED'
            } else {
                continue
            }
        }
        $hits.Add([PSCustomObject]@{
            Kind       = $kind
            Name       = $p.Name
            Path       = $defPath
            GB         = $st.GB
            EnvVar     = $p.EnvVar
            EnvValue   = $envVal
            ConfigHint = $p.ConfigHint
        })
    }

    # Also catch Electron *-updater caches in LocalAppData >= $MinWarnGB
    $updaterErrors = @()
    foreach ($upd in @(Get-ChildItem -LiteralPath $env:LOCALAPPDATA -Directory -Filter '*-updater' -ErrorAction SilentlyContinue -ErrorVariable updaterErrors)) {
        try {
            $st = Get-DirStatsFast -Path $upd.FullName -RequireMeasured:($null -ne $Coverage)
            if ($null -eq $st -and $null -ne $Coverage) { $Coverage.Value = 'partial' }
        } catch {
            if ($null -eq $Coverage) { throw }
            $Coverage.Value = 'partial'
            continue
        }
        if ($st -and $st.GB -ge $MinWarnGB) {
            $hits.Add([PSCustomObject]@{
                Kind       = 'UPDATER_CACHE'
                Name       = $upd.Name
                Path       = $upd.FullName
                GB         = $st.GB
                EnvVar     = ''
                EnvValue   = $null
                ConfigHint = ''
            })
        }
    }
    if ($null -ne $Coverage -and $updaterErrors.Count) { $Coverage.Value = 'partial' }
    return @($hits.ToArray())
}

function Get-NativeConfigBackstops {
    <# Read-only metadata check for native cache config files that prevent subprocesses from ignoring User env vars. #>
    param([switch]$ReportReadErrors)
    $checks = @(
        @{ Tool = 'uv';    EnvVar = 'UV_CACHE_DIR';     Paths = @("$env:APPDATA\uv\uv.toml");                                       Pattern = '(?i)^\s*cache-dir\s*=\s*(.+)$' },
        @{ Tool = 'pip';   EnvVar = 'PIP_CACHE_DIR';    Paths = @("$env:APPDATA\pip\pip.ini");                                      Pattern = '(?i)^\s*cache-dir\s*=\s*(.+)$' },
        @{ Tool = 'npm';   EnvVar = 'NPM_CONFIG_CACHE'; Paths = @("$env:USERPROFILE\.npmrc");                                       Pattern = '(?i)^\s*cache\s*=\s*(.+)$' },
        @{ Tool = 'pnpm';  EnvVar = 'PNPM_STORE_DIR';   Paths = @("$env:LOCALAPPDATA\pnpm\config\rc", "$env:LOCALAPPDATA\pnpm\rc", "$env:USERPROFILE\.config\pnpm\rc", "$env:USERPROFILE\.npmrc"); Pattern = '(?i)^\s*store-dir\s*=\s*(.+)$' },
        @{ Tool = 'maven'; EnvVar = '';                 Paths = @("$env:USERPROFILE\.m2\settings.xml");                             Pattern = '(?i)<localRepository>([^<]+)</localRepository>' }
    )
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($c in $checks) {
        $envVal = if ($c.EnvVar) { Get-EffectiveEnvVar -Name $c.EnvVar } else { $null }
        $foundPath = $null; $settingVal = $null
        $collected = $true
        foreach ($cand in $c.Paths) {
            try {
                if (Test-Path -LiteralPath $cand -PathType Leaf) {
                    $foundPath = $cand
                    $onError = if ($ReportReadErrors) { 'Stop' } else { 'SilentlyContinue' }
                    $m = Select-String -LiteralPath $cand -Pattern $c.Pattern -ErrorAction $onError | Select-Object -First 1
                    if ($m -and $m.Matches.Count -gt 0) {
                        $settingVal = $m.Matches[0].Groups[1].Value.Trim().Trim('"', "'")
                    }
                    break
                }
            } catch {
                if (-not $ReportReadErrors) { throw }
                $collected = $false
                break
            }
        }
        $needsBackstop = ($collected -and $null -ne $envVal -and -not $settingVal)
        $rows.Add([PSCustomObject]@{
            Tool          = $c.Tool
            EnvVar        = $c.EnvVar
            EnvValue      = $envVal
            ConfigPath    = $foundPath
            ConfigValue   = $settingVal
            NeedsBackstop = $needsBackstop
            Collected     = $collected
        })
    }
    return @($rows.ToArray())
}

function Get-StorageSenseStatus {
    <# Read-only check of Windows Storage Sense cadence and Recycle Bin / Downloads retention policy. #>
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy'
    if (-not (Test-Path -LiteralPath $key)) {
        return [PSCustomObject]@{ Available = $false; Enabled = $false; CadenceDays = $null; RecycleBinDays = $null; DownloadsDays = $null; CadenceLabel = 'NotConfigured' }
    }
    $props = Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
    $enabled = ($null -ne $props.'01' -and [int]$props.'01' -eq 1)
    $cadence = if ($null -ne $props.'2048') { [int]$props.'2048' } else { $null }
    $recycle = if ($null -ne $props.'256')  { [int]$props.'256' }  else { $null }
    $dlDays  = if ($null -ne $props.'32')   { [int]$props.'32' }   else { $null }
    $label = switch ($cadence) {
        0  { 'LowDiskOnly(0)' }
        1  { 'Daily(1d)' }
        7  { 'Weekly(7d)' }
        30 { 'Monthly(30d)' }
        default { if ($null -eq $cadence) { 'Default(LowDiskOnly)' } else { "${cadence}d" } }
    }
    return [PSCustomObject]@{
        Available      = $true
        Enabled        = $enabled
        CadenceDays    = $cadence
        CadenceLabel   = $label
        RecycleBinDays = $recycle
        DownloadsDays  = $dlDays
    }
}

function Find-WslAndDockerVhdx {
    <# Auto-discovers WSL2 and Docker Desktop VHDX files without hardcoded user paths or starting Docker/WSL. #>
    param([string[]]$Drives = @())
    $candidates = New-Object System.Collections.Generic.List[string]
    # 1. WSL2 registry BasePath entries
    $lxssKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss'
    if (Test-Path -LiteralPath $lxssKey) {
        foreach ($sub in @(Get-ChildItem -LiteralPath $lxssKey -ErrorAction SilentlyContinue)) {
            $bp = (Get-ItemProperty -LiteralPath $sub.PSPath -Name BasePath -ErrorAction SilentlyContinue).BasePath
            if ($bp) {
                $cleanBp = $bp -replace '^\\\\\?\\', ''
                if (Test-Path -LiteralPath $cleanBp) { $candidates.Add($cleanBp) }
            }
        }
    }
    # 2. Docker Desktop settings dataFolder (read-only metadata)
    foreach ($sf in @("$env:APPDATA\Docker\settings-store.json", "$env:APPDATA\Docker\settings.json")) {
        if (Test-Path -LiteralPath $sf -PathType Leaf) {
            try {
                $dj = Get-Content -LiteralPath $sf -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($dj.dataFolder -and (Test-Path -LiteralPath $dj.dataFolder)) { $candidates.Add([string]$dj.dataFolder) }
                if ($dj.DataFolder -and (Test-Path -LiteralPath $dj.DataFolder)) { $candidates.Add([string]$dj.DataFolder) }
            } catch {}
        }
    }
    # 3. Standard Docker LocalAppData & Services roots on fixed drives
    if (Test-Path -LiteralPath "$env:LOCALAPPDATA\Docker\wsl") { $candidates.Add("$env:LOCALAPPDATA\Docker\wsl") }
    foreach ($dl in $Drives) {
        foreach ($rel in @('Services', 'WSL', 'Docker')) {
            $p = "${dl}:\$rel"
            if (Test-Path -LiteralPath $p) { $candidates.Add($p) }
        }
    }

    $seen = @{}
    $found = New-Object System.Collections.Generic.List[object]
    foreach ($root in ($candidates | Sort-Object -Unique)) {
        foreach ($f in @(Get-ChildItem -LiteralPath $root -Recurse -Depth 4 -Filter '*.vhdx' -File -ErrorAction SilentlyContinue)) {
            $k = $f.FullName.ToLowerInvariant()
            if ($seen.ContainsKey($k)) { continue }
            $seen[$k] = $true
            $found.Add([PSCustomObject]@{
                Name      = $f.Name
                FullName  = $f.FullName
                GB        = [math]::Round($f.Length / 1GB, 2)
                IsBackup  = ($f.FullName -match '(?i)migration-backups|\.bak')
                AgeDays   = [math]::Round(((Get-Date) - $f.LastWriteTime).TotalDays, 1)
            })
        }
    }
    return @($found.ToArray() | Sort-Object GB -Descending)
}
