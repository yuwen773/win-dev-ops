#requires -Version 7.0
# The structured Desktop contract has its own allowlist. The legacy CLI preserves its existing input and behavior.

. (Join-Path $PSScriptRoot 'desktop-run.ps1')

function Read-StorageJson([string]$Path) {
    return [IO.File]::ReadAllText($Path) | ConvertFrom-Json -AsHashtable
}

function Get-StorageContractPath([string]$Path, [string]$LogDir) {
    if ($Path -notmatch '^[A-Za-z]:\\' -or $Path.Substring(2) -match '[:*?"<>|/\x00-\x1f]' -or
        $Path -match '(?i)(?:^|\\)(?:CON|CONIN\$|CONOUT\$|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|\\|$)|\.win-dev-ops-quarantine-') {
        throw 'INVALID_PATH'
    }
    foreach ($segment in $Path.Substring(3).Split('\')) {
        if (-not $segment -or $segment.EndsWith('.') -or $segment.EndsWith(' ')) { throw 'INVALID_PATH' }
    }
    $full = [IO.Path]::GetFullPath($Path)
    $profile = [IO.Path]::GetFullPath($env:USERPROFILE).TrimEnd('\')
    $temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
    $inTemp = $temp.StartsWith("$profile\", 'OrdinalIgnoreCase') -and $full.StartsWith("$temp\", 'OrdinalIgnoreCase')
    $inProfile = $full.StartsWith("$profile\", 'OrdinalIgnoreCase')
    if (-not $inProfile -or (-not $inTemp -and $full.Substring($profile.Length + 1) -match '(?i)^AppData\\|^NTUSER\.') -or
        ($inProfile -and $full.Substring($profile.Length + 1) -match '(?:^|\\)\.')) {
        throw 'PROTECTED_TARGET'
    }
    foreach ($root in @($LogDir, $PSScriptRoot)) {
        $protected = [IO.Path]::GetFullPath($root).TrimEnd('\')
        if ($full.Equals($protected, 'OrdinalIgnoreCase') -or $full.StartsWith("$protected\", 'OrdinalIgnoreCase') -or
            $protected.StartsWith("$full\", 'OrdinalIgnoreCase')) {
            throw 'PROTECTED_TARGET'
        }
    }
    Assert-StoragePlainPath $full
    return $full
}

function Assert-StoragePlainPath([string]$Path) {
    for ($part = $Path; $part; $part = [IO.Path]::GetDirectoryName($part)) {
        try { $item = Get-Item -LiteralPath $part -Force -ErrorAction Stop }
        catch [System.Management.Automation.ItemNotFoundException] { continue }
        if ($null -ne $item -and ($item.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline))) {
            throw 'REPARSE_POINT'
        }
    }
}

function Open-StorageMutationLock([string]$LogDir) {
    $lockPath = Join-Path $LogDir 'desktop-storage-mutation.lock'
    return Open-DesktopWriteLock $lockPath
}

function Get-StorageObjectIdentity([string]$Path) {
    Assert-StoragePlainPath $Path
    if (-not ('WinDevOps.StorageIdentity' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace WinDevOps {
    public static class StorageIdentity {
        [StructLayout(LayoutKind.Sequential)]
        private struct FileInfo {
            public uint Attributes, CreationLow, CreationHigh, AccessLow, AccessHigh, WriteLow, WriteHigh;
            public uint Volume, SizeHigh, SizeLow, LinkCount, IndexHigh, IndexLow;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern SafeFileHandle CreateFileW(string path, uint access, uint share,
            IntPtr security, uint disposition, uint flags, IntPtr template);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GetFileInformationByHandle(SafeFileHandle file, out FileInfo info);

        public static string Read(string path) {
            const uint OpenExisting = 3, ShareAll = 7;
            const uint BackupSemantics = 0x02000000, OpenReparsePoint = 0x00200000;
            using (var handle = CreateFileW(path, 0, ShareAll, IntPtr.Zero, OpenExisting,
                BackupSemantics | OpenReparsePoint, IntPtr.Zero)) {
                FileInfo info;
                if (handle.IsInvalid || !GetFileInformationByHandle(handle, out info))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                if ((info.Attributes & 0x1400) != 0 || (info.IndexHigh == 0 && info.IndexLow == 0))
                    throw new InvalidOperationException("Object identity unavailable");
                return $"{info.Volume:x8}:{info.IndexHigh:x8}{info.IndexLow:x8}:{info.CreationHigh:x8}{info.CreationLow:x8}";
            }
        }
    }
}
'@
    }
    return [WinDevOps.StorageIdentity]::Read('\\?\' + $Path)
}

function Get-StorageSafeCacheDirPath([string]$Path, [string]$LogDir) {
    if ($Path -notmatch '^[A-Za-z]:\\' -or $Path.Substring(2) -match '[:*?"<>|/\x00-\x1f]' -or
        $Path -match '(?i)(?:^|\\)(?:CON|CONIN\$|CONOUT\$|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?:\.|\\|$)|\.win-dev-ops-quarantine-') {
        throw 'INVALID_PATH'
    }
    foreach ($segment in $Path.Substring(3).TrimEnd('\').Split('\')) {
        if (-not $segment -or $segment.EndsWith('.') -or $segment.EndsWith(' ')) { throw 'INVALID_PATH' }
    }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    $localApp = [IO.Path]::GetFullPath($env:LOCALAPPDATA).TrimEnd('\')
    if (-not $full.StartsWith("$localApp\", 'OrdinalIgnoreCase')) {
        throw 'PROTECTED_TARGET'
    }
    $rel = $full.Substring($localApp.Length + 1)
    $allowed = (
        $rel -match '(?i)^[^\\]+-updater$' -or
        $rel -match '(?i)^(?:pip\\cache|uv\\cache|npm-cache|pnpm-store|ms-playwright|NuGet\\v3-cache|Yarn\\Cache|CrashDumps|D3DSCache)$' -or
        $rel -match '(?i)^Temp\\[^\\]+$'
    )
    if (-not $allowed -or $rel -match '(?i)^windows-storage-ops(?:\\|$)') {
        throw 'PROTECTED_TARGET'
    }
    foreach ($root in @($LogDir, $PSScriptRoot)) {
        $protected = [IO.Path]::GetFullPath($root).TrimEnd('\')
        if ($full.Equals($protected, 'OrdinalIgnoreCase') -or $full.StartsWith("$protected\", 'OrdinalIgnoreCase') -or
            $protected.StartsWith("$full\", 'OrdinalIgnoreCase')) {
            throw 'PROTECTED_TARGET'
        }
    }
    Assert-StoragePlainPath $full
    return $full
}

function Get-StorageDirState([string]$Path) {
    Assert-StoragePlainPath $Path
    if (-not [IO.Directory]::Exists($Path)) { throw 'DIR_UNAVAILABLE' }
    $dirInfo = [IO.DirectoryInfo]::new($Path)
    if ($dirInfo.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline)) {
        throw 'REPARSE_POINT'
    }
    try {
        $total = [long]0
        $fileCount = 0
        $maxTicks = [long]$dirInfo.LastWriteTimeUtc.Ticks
        $lines = [Collections.Generic.List[string]]::new()
        $stack = [Collections.Generic.Stack[string]]::new()
        $stack.Push($Path)
        $prefixLen = $Path.TrimEnd('\').Length + 1
        while ($stack.Count -gt 0) {
            $cur = $stack.Pop()
            Assert-StoragePlainPath $cur
            foreach ($sub in [IO.Directory]::EnumerateDirectories($cur)) {
                $di = [IO.DirectoryInfo]::new($sub)
                if ($di.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline)) { throw 'REPARSE_POINT' }
                if ($di.LastWriteTimeUtc.Ticks -gt $maxTicks) { $maxTicks = $di.LastWriteTimeUtc.Ticks }
                $lines.Add("dir|$($sub.Substring($prefixLen))")
                $stack.Push($sub)
            }
            foreach ($file in [IO.Directory]::EnumerateFiles($cur)) {
                $fi = [IO.FileInfo]::new($file)
                if ($fi.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline)) { throw 'REPARSE_POINT' }
                $total += $fi.Length
                if ($fi.LastWriteTimeUtc.Ticks -gt $maxTicks) { $maxTicks = $fi.LastWriteTimeUtc.Ticks }
                $relFile = $file.Substring($prefixLen)
                $content = (Get-FileHash -LiteralPath $file -Algorithm SHA256 -ErrorAction Stop).Hash
                $lines.Add("file|$relFile|$($fi.Length)|$($fi.LastWriteTimeUtc.Ticks)|$content")
                $fileCount++
            }
        }
        $lines.Sort([StringComparer]::Ordinal)
        $manifestBytes = [Text.Encoding]::UTF8.GetBytes(($lines -join "`n"))
        $hash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($manifestBytes)).ToLowerInvariant()
        return [ordered]@{
            state = 'present'
            kind = 'dir'
            size_bytes = $total
            modified_ticks = $maxTicks
            file_count = $fileCount
            sha256 = $hash
        }
    } catch {
        if ($_.Exception.Message -ceq 'REPARSE_POINT') { throw 'REPARSE_POINT' }
        throw 'DIR_UNAVAILABLE'
    }
}

function Get-StorageFileState([string]$Path) {
    Assert-StoragePlainPath $Path
    if (-not [IO.File]::Exists($Path)) { throw 'FILE_UNAVAILABLE' }
    $item = [IO.FileInfo]::new($Path)
    if ($item.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline)) {
        throw 'REPARSE_POINT'
    }
    try {
        return [ordered]@{
            state = 'present'
            size_bytes = $item.Length
            modified_ticks = $item.LastWriteTimeUtc.Ticks
            sha256 = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
        }
    } catch { throw 'FILE_UNAVAILABLE' }
}

function Save-StorageResult([string]$OutJson, $Result, [int]$Code) {
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($OutJson)))
    Write-AtomicPlanJson -Path $OutJson -Value $Result -NoClobber
    return $Code
}

function Assert-StorageResultDestination([string]$Path) {
    $destination = [IO.Path]::GetFullPath($Path)
    if (Test-Path -LiteralPath $destination) { throw 'The structured result requires a new output file.' }
    Assert-StoragePlainPath $destination
}

function New-StoragePreview([string]$Id, [string]$Hash, [string]$Reason = '') {
    return [ordered]@{
        schema_version = 1; domain = 'storage'; preview_id = $Id; plan_sha256 = $Hash
        approvable = $false; reason_code = $Reason; actions = @()
    }
}

function Get-StoragePreviewActions($Plan, [string]$LogDir) {
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    for ($i = 0; $i -lt $Plan.actions.Count; $i++) {
        $item = $Plan.actions[$i]
        $action = [ordered]@{
            step_id = [string]($i + 1); type = ''; target = ''; before = @{ state = 'unknown' }
            after = @{ state = 'unknown' }; scope = 'user'; risk = 'unknown'; reversible = $false
            requires_permanent_confirmation = $false; preconditions = @(); status = 'BLOCKED'; reason_code = ''
        }
        try {
            if ($item -isnot [Collections.IDictionary]) { throw 'INVALID_ACTION' }
            if ($item.type -is [string]) { $action.type = $item.type }
            if ($item.path -is [string]) { $action.target = $item.path }
            if (($item.scope -isnot [string] -or $item.scope -cne 'user') -and $item.Contains('scope')) {
                if ($item.scope -in @('admin', 'machine')) { $action.scope = 'admin'; throw 'ADMIN_UNAVAILABLE' }
                throw 'INVALID_SCOPE'
            }
            if ($item.type -isnot [string] -or $item.type -cnotin @('remove_file', 'quarantine_cache_dir')) { throw 'UNSUPPORTED_ACTION' }
            if ($item.path -isnot [string] -or
                ($item.Contains('description') -and $item.description -isnot [string]) -or
                ($item.Contains('disposition') -and ($item.disposition -isnot [string] -or $item.disposition -cnotin @('quarantine', 'permanent'))) -or
                @($item.Keys | Where-Object { $_ -cnotin @('type', 'path', 'scope', 'disposition', 'description') }).Count) {
                throw 'INVALID_ACTION'
            }
            if ($item.type -ceq 'quarantine_cache_dir') {
                if ($item.disposition -ceq 'permanent') { throw 'INVALID_ACTION' }
                $action.target = Get-StorageSafeCacheDirPath $item.path $LogDir
                if (-not $seen.Add($action.target)) { throw 'DUPLICATE_TARGET' }
                $action.before = Get-StorageDirState $action.target
                $action.after = @{ state = 'quarantined' }
                $action.risk = 'reversible'
                $action.reversible = $true
                $action.requires_permanent_confirmation = $false
                $action.preconditions = @(@{ code = 'DIR_FINGERPRINT'; passed = $true })
                $action.status = 'READY'
            } else {
                $action.target = Get-StorageContractPath $item.path $LogDir
                if (-not $seen.Add($action.target)) { throw 'DUPLICATE_TARGET' }
                $action.before = Get-StorageFileState $action.target
                $permanent = $item.disposition -ceq 'permanent'
                $action.after = @{ state = if ($permanent) { 'deleted' } else { 'quarantined' } }
                $action.risk = if ($permanent) { 'permanent' } else { 'reversible' }
                $action.reversible = -not $permanent
                $action.requires_permanent_confirmation = $permanent
                $action.preconditions = @(@{ code = 'FILE_FINGERPRINT'; passed = $true })
                $action.status = 'READY'
            }
        } catch {
            $action.reason_code = if ($_.Exception.Message -cmatch '^[A-Z_]+$') { $_.Exception.Message } else { 'TARGET_UNAVAILABLE' }
            $action.preconditions = @(@{ code = $action.reason_code; passed = $false })
        }
        $action
    }
}

function Invoke-StoragePreview([string]$PlanPath, [string]$LogDir, [string]$OutJson, [switch]$Execute) {
    Assert-StorageResultDestination $OutJson
    $id = [guid]::NewGuid().ToString('N')
    $result = New-StoragePreview $id ''
    if ($Execute) {
        $result.reason_code = 'SNAPSHOT_REQUIRED'
        return Save-StorageResult $OutJson $result 2
    }
    try {
        if ([IO.FileInfo]::new($PlanPath).Length -gt 1MB) { throw 'PLAN_TOO_LARGE' }
        $bytes = [IO.File]::ReadAllBytes($PlanPath)
        if ($bytes.Length -gt 1MB) { throw 'PLAN_TOO_LARGE' }
        $result.plan_sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
        $raw = [Text.UTF8Encoding]::new($false, $true).GetString($bytes).TrimStart([char]0xFEFF)
        $plan = ConvertFrom-Json -InputObject $raw -AsHashtable
        if ($plan -isnot [Collections.IDictionary] -or $plan.schema_version -isnot [long]) { throw 'INVALID_PLAN' }
        if ($plan.schema_version -ne 1) { throw 'UNSUPPORTED_PLAN_VERSION' }
        if ($plan.actions -isnot [array] -or $plan.actions.Count -lt 1 -or $plan.actions.Count -gt 100) { throw 'INVALID_PLAN' }
        $result.actions = @(Get-StoragePreviewActions $plan $LogDir)
        $result.approvable = @($result.actions | Where-Object status -ne 'READY').Count -eq 0
        if (-not $result.approvable) { throw 'PREFLIGHT_BLOCKED' }
        $dir = Join-Path $LogDir "desktop-previews/$id"
        $null = [IO.Directory]::CreateDirectory($dir)
        [IO.File]::WriteAllBytes((Join-Path $dir 'plan.json'), $bytes)
        Write-AtomicPlanJson (Join-Path $dir 'preview.json') $result
        return Save-StorageResult $OutJson $result 0
    } catch {
        $result.approvable = $false
        $result.reason_code = if ($_.Exception.Message -cmatch '^[A-Z_]+$') { $_.Exception.Message } else { 'INVALID_PLAN' }
        return Save-StorageResult $OutJson $result 2
    }
}

function New-StorageRun([string]$Id, [string]$Hash, [string]$Reason, [string]$Status = 'REJECTED') {
    return [ordered]@{
        schema_version = 1; run_id = $Id; domain = 'storage'; preview_id = $Id; plan_sha256 = $Hash
        created_at = [DateTime]::UtcNow.ToString('o'); status = $Status; reason_code = $Reason
        phases = @([ordered]@{ scope = 'user'; status = 'NOT_RUN' }); steps = @()
        quarantine_items = @(); rollback = [ordered]@{ availability = 'none' }
        summary = [ordered]@{ quarantined_bytes = 0; purged_item_bytes = 0 }
    }
}

function Set-StorageRollback($Run) {
    $Run.rollback.availability = Get-DesktopRollbackAvailability $Run.steps
}

function Update-StorageQuarantineSummary($Run) {
    $quarantinedBytes = [long]0
    $purgedBytes = [long]0
    foreach ($item in @($Run.quarantine_items)) {
        if ($item.state -eq 'held') {
            $quarantinedBytes += [long]$item.size_bytes
        } elseif ($item.state -eq 'purge_interrupted') {
            $residual = if ($item.Contains('residual_size_bytes')) {
                [long]$item.residual_size_bytes
            } else {
                [long]$item.size_bytes
            }
            $quarantinedBytes += $residual
            if ($item.Contains('purged_bytes')) { $purgedBytes += [long]$item.purged_bytes }
        } elseif ($item.state -eq 'purged') {
            $itemPurged = if ($item.Contains('purged_bytes')) {
                [long]$item.purged_bytes
            } else {
                [long]$item.size_bytes
            }
            $purgedBytes += $itemPurged
        }
    }
    # Direct permanent deletions have no quarantine item; count their recorded bytes so
    # Save-StorageRun's recomputation does not overwrite them back to zero.
    foreach ($step in @($Run.steps)) {
        if ($step.status -ceq 'IRREVERSIBLE' -and $step.Contains('purged_bytes')) {
            $purgedBytes += [long]$step.purged_bytes
        }
    }
    $Run.summary.quarantined_bytes = $quarantinedBytes
    $Run.summary.purged_item_bytes = $purgedBytes
}

function Save-StorageRun([string]$Path, $Run, $Step = $null) {
    Update-StorageQuarantineSummary $Run
    Set-StorageRollback $Run
    Write-AtomicPlanJson $Path $Run
    if ($null -ne $Step) {
        [Console]::Out.WriteLine('WIN_DEV_OPS_STEP ' + (@{
            run_id = $Run.run_id; step_id = $Step.step_id; status = $Step.status
        } | ConvertTo-Json -Compress))
        [Console]::Out.Flush()
    }
}

function Assert-StorageFingerprint($Action, [string]$LogDir) {
    if ($Action.type -ceq 'quarantine_cache_dir') {
        $path = Get-StorageSafeCacheDirPath $Action.target $LogDir
        $state = Get-StorageDirState $path
    } else {
        $path = Get-StorageContractPath $Action.target $LogDir
        $state = Get-StorageFileState $path
    }
    if ($state.sha256 -cne $Action.before.sha256 -or $state.modified_ticks -ne $Action.before.modified_ticks -or
        $state.size_bytes -ne $Action.before.size_bytes) { throw 'TARGET_CHANGED' }
}

function Assert-StorageMovedState([string]$Path, $Before, [string]$Identity, [bool]$Directory) {
    $state = if ($Directory) { Get-StorageDirState $Path } else { Get-StorageFileState $Path }
    if ($state.sha256 -cne $Before.sha256 -or $state.size_bytes -ne $Before.size_bytes -or
        ($Identity -and (Get-StorageObjectIdentity $Path) -cne $Identity)) {
        throw 'TARGET_CHANGED'
    }
}

function Move-StorageObject([string]$From, [string]$To, [bool]$Directory) {
    Assert-StoragePlainPath $From
    Assert-StoragePlainPath $To
    if ($Directory) { [IO.Directory]::Move($From, $To) } else { [IO.File]::Move($From, $To) }
}

function Undo-StorageMoveIfVerified(
    [string]$From, [string]$To, $Before, [string]$Identity, [bool]$Directory
) {
    if (-not (Test-Path -LiteralPath $From -ErrorAction Stop) -or
        (Test-Path -LiteralPath $To -ErrorAction Stop)) { return }
    try {
        Assert-StorageMovedState $From $Before $Identity $Directory
        Move-StorageObject $From $To $Directory
    } catch {}
}

function Remove-StorageVerifiedFile([string]$Path, $Before) {
    $identity = Get-StorageObjectIdentity $Path
    $tombstone = Join-Path ([IO.Path]::GetDirectoryName($Path)) ('.win-dev-ops-delete-' + [guid]::NewGuid().ToString('N'))
    Move-StorageObject $Path $tombstone $false
    try {
        $state = Get-StorageFileState $tombstone
        if ($state.sha256 -cne $Before.sha256 -or $state.size_bytes -ne $Before.size_bytes -or
            (Get-StorageObjectIdentity $tombstone) -cne $identity) {
            throw 'TARGET_CHANGED'
        }
        [IO.File]::Delete($tombstone)
    } catch {
        Undo-StorageMoveIfVerified $tombstone $Path $Before $identity $false
        throw
    }
}

function Get-HeldCacheDirectoryInventory([string]$Directory) {
    Assert-StoragePlainPath $Directory
    if (-not [IO.Directory]::Exists($Directory)) { throw 'QUARANTINE_CHANGED' }
    $root = [IO.Path]::GetFullPath($Directory).TrimEnd('\')
    $entries = [Collections.Generic.List[object]]::new()
    $stack = [Collections.Generic.Stack[string]]::new()
    $stack.Push($root)
    while ($stack.Count -gt 0) {
        $current = $stack.Pop()
        Assert-StoragePlainPath $current
        foreach ($subdirectory in [IO.Directory]::EnumerateDirectories($current)) {
            Assert-StoragePlainPath $subdirectory
            $info = [IO.DirectoryInfo]::new($subdirectory)
            if ($info.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Offline)) {
                throw 'REPARSE_POINT'
            }
            $entries.Add([ordered]@{
                relative_path = [IO.Path]::GetRelativePath($root, $subdirectory)
                kind = 'dir'
                identity = Get-StorageObjectIdentity $subdirectory
            })
            $stack.Push($subdirectory)
        }
        foreach ($file in [IO.Directory]::EnumerateFiles($current)) {
            $state = Get-StorageFileState $file
            $entries.Add([ordered]@{
                relative_path = [IO.Path]::GetRelativePath($root, $file)
                kind = 'file'
                size_bytes = $state.size_bytes
                sha256 = $state.sha256
                identity = Get-StorageObjectIdentity $file
            })
        }
    }
    return @($entries | Sort-Object relative_path)
}

function Get-HeldCacheInventoryMap($Inventory) {
    $expected = @{}
    foreach ($entry in @($Inventory)) {
        if ($entry -isnot [Collections.IDictionary] -or $entry.relative_path -isnot [string] -or
            $entry.kind -cnotin @('dir', 'file') -or $entry.identity -isnot [string]) {
            throw 'UNDO_RECORD_INVALID'
        }
        if ($expected.ContainsKey($entry.relative_path)) { throw 'UNDO_RECORD_INVALID' }
        $expected[$entry.relative_path] = $entry
    }
    return $expected
}

function Assert-HeldCacheDirectoryInventory([string]$Directory, [string]$Identity, $Inventory) {
    if (-not $Identity -or (Get-StorageObjectIdentity $Directory) -cne $Identity) { throw 'QUARANTINE_CHANGED' }
    $expected = Get-HeldCacheInventoryMap $Inventory
    foreach ($entry in @(Get-HeldCacheDirectoryInventory $Directory)) {
        if (-not $expected.ContainsKey($entry.relative_path)) { throw 'QUARANTINE_CHANGED' }
        $original = $expected[$entry.relative_path]
        if ($entry.kind -cne $original.kind -or $entry.identity -cne $original.identity -or
            ($entry.kind -eq 'file' -and
                ($entry.size_bytes -ne $original.size_bytes -or $entry.sha256 -cne $original.sha256))) {
            throw 'QUARANTINE_CHANGED'
        }
    }
}

function Assert-StoragePreviewMatches($Recorded, $Fresh) {
    if ($Recorded.Count -ne $Fresh.Count) { throw 'TARGET_CHANGED' }
    for ($i = 0; $i -lt $Fresh.Count; $i++) {
        $a = $Recorded[$i]
        $b = $Fresh[$i]
        if ($a.status -cne 'READY' -or $b.status -cne 'READY' -or
            $a.step_id -cne $b.step_id -or $a.target -cne $b.target -or $a.type -cne $b.type -or
            $a.scope -cne $b.scope -or $a.risk -cne $b.risk -or $a.reversible -cne $b.reversible -or
            $a.requires_permanent_confirmation -cne $b.requires_permanent_confirmation -or $a.after.state -cne $b.after.state -or
            $a.before.state -cne $b.before.state -or $a.before.size_bytes -cne $b.before.size_bytes -or
            $a.before.modified_ticks -cne $b.before.modified_ticks -or $a.before.sha256 -cne $b.before.sha256) {
            throw 'TARGET_CHANGED'
        }
    }
}

function Invoke-StorageApprovedPlan(
    [string]$PreviewId, [string]$PlanSha256, [string]$LogDir, [string]$OutJson,
    [switch]$Execute, [switch]$ConfirmedByUser, [switch]$ConfirmPermanentDeletion
) {
    Assert-StorageResultDestination $OutJson
    $validId = $PreviewId -cmatch '^[0-9a-f]{32}$'
    $run = New-StorageRun $(if ($validId) { $PreviewId } else { '' }) '' 'APPROVAL_REQUIRED'
    if (-not $validId -or $PlanSha256 -cnotmatch '^[0-9a-f]{64}$' -or -not ($Execute -and $ConfirmedByUser)) {
        return Save-StorageResult $OutJson $run 2
    }
    $run.plan_sha256 = $PlanSha256
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        $run.reason_code = 'USER_CONTEXT_REQUIRED'
        return Save-StorageResult $OutJson $run 2
    }
    $dir = Join-Path $LogDir "desktop-previews/$PreviewId"
    $files = Get-DesktopRunFiles $LogDir $PreviewId
    $manifestPath = $files.manifest
    $lock = $null
    $mutationLock = $null
    try {
        $run.reason_code = 'PREVIEW_UNAVAILABLE'
        if (-not [IO.Directory]::Exists($dir)) { return Save-StorageResult $OutJson $run 2 }
        Assert-StoragePlainPath $manifestPath
        Assert-StoragePlainPath (Join-Path $dir 'preview.json')
        Assert-StoragePlainPath (Join-Path $dir 'plan.json')
        $mutationLock = Open-StorageMutationLock $LogDir
        $lock = Open-DesktopWriteLock $files.lock
        Assert-DesktopApprovalUnused $files
        $preview = Read-StorageJson (Join-Path $dir 'preview.json')
        if ($preview.schema_version -ne 1) { throw 'UNSUPPORTED_PREVIEW_VERSION' }
        $snapshotPath = Join-Path $dir 'plan.json'
        $bytes = [IO.File]::ReadAllBytes($snapshotPath)
        $actual = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
        if (-not $preview.approvable -or $preview.preview_id -cne $PreviewId -or
            $actual -cne $PlanSha256 -or $preview.plan_sha256 -cne $PlanSha256) { throw 'SNAPSHOT_MISMATCH' }
        $plan = [Text.UTF8Encoding]::new($false, $true).GetString($bytes).TrimStart([char]0xFEFF) | ConvertFrom-Json -AsHashtable
        $fresh = @(Get-StoragePreviewActions $plan $LogDir)
        Assert-StoragePreviewMatches $preview.actions $fresh
        if (-not $ConfirmPermanentDeletion -and @($fresh | Where-Object requires_permanent_confirmation).Count) {
            throw 'PERMANENT_CONFIRMATION_REQUIRED'
        }

        $run = New-StorageRun $PreviewId $PlanSha256 '' 'RUNNING'
        $run.approval = @{ preview_id = $PreviewId; plan_sha256 = $PlanSha256; permanent_confirmed = $ConfirmPermanentDeletion.IsPresent }
        $run.phases[0].status = 'RUNNING'
        $run.steps = @($fresh | ForEach-Object {
            [ordered]@{ step_id = $_.step_id; type = $_.type; scope = 'user'; status = 'NOT_RUN'; reversible = $_.reversible }
        })
        $runDir = [IO.Path]::GetDirectoryName($manifestPath)
        Start-DesktopRun $files $run
        $null = [IO.Directory]::CreateDirectory((Join-Path $runDir 'undo'))
        for ($i = 0; $i -lt $fresh.Count; $i++) {
            $action = $fresh[$i]
            $step = $run.steps[$i]
            try { Assert-StorageFingerprint $action $LogDir }
            catch {
                $step.status = 'FAILED'; $step.reason_code = 'TARGET_CHANGED'
                Save-StorageRun $manifestPath $run $step
                break
            }
            $step.target = $action.target
            if ($action.reversible) {
                $id = [guid]::NewGuid().ToString('N')
                $hold = Join-Path ([IO.Path]::GetDirectoryName($action.target)) ".win-dev-ops-quarantine-$id"
                $isDirAction = $action.type -ceq 'quarantine_cache_dir'
                $item = [ordered]@{
                    id = $id; step_id = $step.step_id; size_bytes = $action.before.size_bytes
                    eligible_for_purge_at = [DateTime]::UtcNow.AddDays(7).ToString('o')
                    state = 'prepared'; original_path = $action.target; quarantine_path = $hold
                    sha256 = $action.before.sha256
                    identity = Get-StorageObjectIdentity $action.target
                }
                if ($isDirAction) { $item.kind = 'dir' }
                $run.quarantine_items += $item
                $step.undo_ref = 'undo/step-{0:D4}.json' -f ($i + 1)
                Write-AtomicPlanJson (Join-Path $runDir $step.undo_ref) @{
                    schema_version = 1; run_id = $run.run_id; scope = 'user'; item = $item
                } -NoClobber
                $step.status = 'PREPARED'
            } else {
                $step.status = 'IRREVERSIBLE_STARTED'
            }
            Save-StorageRun $manifestPath $run $step
            try {
                Assert-StorageFingerprint $action $LogDir
                if ($action.reversible) {
                    if ((Get-StorageObjectIdentity $action.target) -cne $item.identity) { throw 'TARGET_CHANGED' }
                    if ($action.type -ceq 'quarantine_cache_dir') {
                        Move-StorageObject $action.target $hold $true
                    } else {
                        Move-StorageObject $action.target $hold $false
                    }
                    try { Assert-StorageMovedState $hold $action.before $item.identity $isDirAction }
                    catch {
                        Undo-StorageMoveIfVerified $hold $action.target $action.before $item.identity $isDirAction
                        throw
                    }
                    $item.state = 'held'
                    $step.status = 'APPLIED'
                    $run.summary.quarantined_bytes += $item.size_bytes
                } else {
                    # Claim the object first so a same-path replacement is verified before deletion.
                    Remove-StorageVerifiedFile $action.target $action.before
                    $step.status = 'IRREVERSIBLE'
                    $step.purged_bytes = [long]$action.before.size_bytes
                }
            } catch {
                $step.reason_code = if ($_.Exception.Message -cmatch '^[A-Z_]+$') { $_.Exception.Message } else { 'WRITE_FAILED' }
                # If the original object is verifiably intact (e.g. sharing-violation on a
                # locked file, or a failed move that was undone), this step is resolved as
                # FAILED rather than left PREPARED for reconciliation. A killed process never
                # reaches this handler, so durable PREPARED journal entries are preserved.
                $resolved = $false
                try {
                    if ($action.reversible) {
                        Assert-StorageFingerprint $action $LogDir
                        if (-not (Test-Path -LiteralPath $hold)) { $resolved = $true }
                    } elseif (Test-Path -LiteralPath $action.target) {
                        Assert-StorageFingerprint $action $LogDir
                        $resolved = $true
                    }
                } catch { $resolved = $false }
                if ($resolved) {
                    $step.status = 'FAILED'
                    if ($action.reversible) {
                        $run.quarantine_items = @($run.quarantine_items | Where-Object { $_.id -ne $item.id })
                    }
                }
                Save-StorageRun $manifestPath $run $step
                break
            }
            Save-StorageRun $manifestPath $run $step
        }
        $finished = @($run.steps | Where-Object status -in @('APPLIED', 'IRREVERSIBLE')).Count
        if ($finished -eq $fresh.Count) {
            $run.phases[0].status = 'SUCCEEDED'
        } elseif ($run.rollback.availability -eq 'unknown') {
            $run.phases[0].status = 'INTERRUPTED'; $run.reason_code = 'RECONCILIATION_REQUIRED'
        } else {
            $run.phases[0].status = 'FAILED'
            $run.reason_code = 'STEP_FAILED'
        }
        $run.status = Get-PlanRunOutcome $run.phases $run.steps
        Save-StorageRun $manifestPath $run
        return Save-StorageResult $OutJson $run $(if ($run.status -eq 'SUCCEEDED') { 0 } else { 1 })
    } catch {
        if ($run.status -eq 'RUNNING') {
            $run.status = 'INTERRUPTED'; $run.reason_code = 'RECONCILIATION_REQUIRED'
            $run.phases[0].status = 'INTERRUPTED'
            Set-StorageRollback $run
        } else {
            $run.reason_code = if ($_.Exception.Message -cmatch '^[A-Z_]+$') { $_.Exception.Message } else { 'PREVIEW_UNAVAILABLE' }
        }
        return Save-StorageResult $OutJson $run 2
    } finally {
        if ($lock) { $lock.Dispose() }
        if ($mutationLock) { $mutationLock.Dispose() }
    }
}

function Get-StorageUndoEvidence($Run, [int]$Index, [string]$Manifest, [string]$LogDir) {
    $step = $Run.steps[$Index]
    $items = @($Run.quarantine_items | Where-Object step_id -ceq $step.step_id)
    $reference = 'undo/step-{0:D4}.json' -f ($Index + 1)
    if ($items.Count -ne 1 -or $step.scope -cne 'user' -or $step.undo_ref -cne $reference) { throw 'UNDO_RECORD_INVALID' }
    $item = $items[0]
    if ($item.id -cnotmatch '^[0-9a-f]{32}$') { throw 'UNDO_RECORD_INVALID' }
    $record = Read-DesktopRunJson (Join-Path ([IO.Path]::GetDirectoryName($Manifest)) $reference)
    if ($record.schema_version -ne 1 -or $record.run_id -cne $Run.run_id -or $record.scope -cne 'user') { throw 'UNDO_RECORD_INVALID' }
    foreach ($key in @('step_id', 'id', 'sha256', 'original_path', 'quarantine_path', 'identity', 'size_bytes')) {
        if ($record.item[$key] -cne $item[$key]) { throw 'UNDO_RECORD_INVALID' }
    }
    $directory = $step.type -ceq 'quarantine_cache_dir'
    $original = if ($directory) { Get-StorageSafeCacheDirPath $item.original_path $LogDir } else { Get-StorageContractPath $item.original_path $LogDir }
    $held = Join-Path ([IO.Path]::GetDirectoryName($original)) ".win-dev-ops-quarantine-$($item.id)"
    if ($held -cne $item.quarantine_path) { throw 'UNDO_RECORD_INVALID' }
    Assert-StoragePlainPath $held
    return @{ item = $item; directory = $directory; original = $original; held = $held }
}

function Assert-StorageHeldState($Evidence, [string]$Path) {
    $state = if ($Evidence.directory) { Get-StorageDirState $Path } else { Get-StorageFileState $Path }
    if ($state.sha256 -cne $Evidence.item.sha256 -or
        ($Evidence.item.identity -and (Get-StorageObjectIdentity $Path) -cne $Evidence.item.identity)) {
        throw 'QUARANTINE_CHANGED'
    }
}

function Update-StorageRecoveredSteps($Run, [string]$Manifest, [string]$LogDir) {
    $unverified = $false
    for ($i = 0; $i -lt $Run.steps.Count; $i++) {
        $step = $Run.steps[$i]
        if (-not $step.reversible -or $step.status -cnotin @('PREPARED', 'UNDO_PREPARED', 'APPLIED', 'UNDO_CONFLICT')) { continue }
        try {
            $evidence = Get-StorageUndoEvidence $Run $i $Manifest $LogDir
            $originalExists = Test-Path -LiteralPath $evidence.original -ErrorAction Stop
            $heldExists = Test-Path -LiteralPath $evidence.held -ErrorAction Stop
            if ($step.status -ceq 'APPLIED') {
                if ($originalExists -and $heldExists) {
                    $step.status = 'UNDO_CONFLICT'
                    $step.undo_reason_code = 'RESTORE_TARGET_OCCUPIED'
                    $unverified = $true
                    continue
                }
                if ($originalExists -or -not $heldExists) { $unverified = $true; continue }
                Assert-StorageHeldState $evidence $evidence.held
                $evidence.item.state = 'held'
                continue
            }
            if ($step.status -ceq 'UNDO_CONFLICT') {
                if ($originalExists -and $heldExists) { $unverified = $true; continue }
                if (-not $originalExists -and -not $heldExists) { $unverified = $true; continue }
                if ($heldExists) {
                    Assert-StorageHeldState $evidence $evidence.held
                    $step.status = 'APPLIED'
                    $evidence.item.state = 'held'
                } else {
                    Assert-StorageHeldState $evidence $evidence.original
                    $step.status = 'UNDONE'
                    $evidence.item.state = 'restored'
                }
                $null = $step.Remove('undo_reason_code')
                continue
            }
            if (-not $evidence.item.identity) { $unverified = $true; continue } # Old prepared records lack object identity.
            if ($originalExists -eq $heldExists) { $unverified = $true; continue }
            if ($heldExists) {
                Assert-StorageHeldState $evidence $evidence.held
                $step.status = 'APPLIED'
                $evidence.item.state = 'held'
            } elseif ($step.status -ceq 'UNDO_PREPARED') {
                Assert-StorageHeldState $evidence $evidence.original
                $step.status = 'UNDONE'
                $evidence.item.state = 'restored'
            } else {
                # PREPARED steps are only left behind by a killed process; keep them
                # unresolved (availability 'unknown') for explicit reconciliation. A live
                # failure that leaves the target intact is marked FAILED at execution time.
                $unverified = $true
                continue
            }
            $null = $step.Remove('undo_reason_code')
        } catch {
            $unverified = $true
        }
    }
    foreach ($item in @($Run.quarantine_items | Where-Object state -eq 'purge_interrupted')) {
        try {
            $indices = @(for ($i = 0; $i -lt $Run.steps.Count; $i++) {
                if ($Run.steps[$i].step_id -ceq $item.step_id) { $i }
            })
            if ($indices.Count -ne 1) { throw 'UNDO_RECORD_INVALID' }
            $evidence = Get-StorageUndoEvidence $Run $indices[0] $Manifest $LogDir
            $heldExists = Test-Path -LiteralPath $evidence.held -ErrorAction Stop
            if (-not $heldExists) {
                $residual = [long]0
            } elseif ($evidence.directory) {
                if (-not $item.Contains('purge_identity') -or -not $item.Contains('purge_inventory')) {
                    throw 'PURGE_EVIDENCE_MISSING'
                }
                Assert-HeldCacheDirectoryInventory $evidence.held $item.purge_identity $item.purge_inventory
                $residual = Get-HeldByteCount $evidence.held $true
            } else {
                Assert-StorageHeldState $evidence $evidence.held
                $residual = [long]([IO.FileInfo]::new($evidence.held)).Length
            }
            $item.residual_size_bytes = $residual
            $item.purged_bytes = [Math]::Max([long]0, [long]$item.size_bytes - $residual)
        } catch {
            $unverified = $true
        }
    }
    Update-StorageQuarantineSummary $Run
    Set-StorageRollback $Run
    if ($unverified) {
        Set-DesktopRunUnverified $Run
    } elseif ($Run.Contains('observation')) {
        $null = $Run.Remove('observation')
    }
}

function Invoke-StorageRecordedUndo([string]$RunId, [string]$LogDir, [string]$OutJson, [switch]$ReadOnly) {
    Assert-StorageResultDestination $OutJson
    if ($RunId -cnotmatch '^[0-9a-f]{32}$') {
        return Save-StorageResult $OutJson (New-StorageRun '' '' 'INVALID_RUN_ID') 2
    }
    $files = Get-DesktopRunFiles $LogDir $RunId
    $lock = $null
    $mutationLock = $null
    try {
        if ($ReadOnly) {
            $view = Get-DesktopRunView $files 'storage' $RunId ${function:New-StorageRun} {
                param($Run, $Manifest)
                if (@($Run.steps | Where-Object scope -eq 'admin').Count -eq 0) {
                    Update-StorageRecoveredSteps $Run $Manifest $LogDir
                }
            }
            return Save-StorageResult $OutJson $view 0
        }
        $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
        if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'USER_CONTEXT_REQUIRED' }
        $mutationLock = Open-StorageMutationLock $LogDir
        $run = Read-DesktopRunJson $files.manifest
        if ($run.schema_version -ne 1) { return Save-StorageResult $OutJson $run 2 }
        $lock = Open-DesktopWriteLock (Get-DesktopRunLockPath $files $run) -Existing
        $run = Read-DesktopRunJson $files.manifest
        Assert-DesktopRecordedRun $files $run 'storage' $RunId
        if (@($run.steps | Where-Object scope -ne 'user').Count) { throw 'UNDO_RECORD_INVALID' }
        Set-DesktopRunStopped $run
        Update-StorageRecoveredSteps $run $files.manifest $LogDir
        if ($run.rollback.availability -eq 'unknown') {
            $run.undo_status = 'NEEDS_ATTENTION'
            return Save-StorageResult $OutJson $run 1
        }
        $run.undo_status = 'RUNNING'
        Save-StorageRun $files.manifest $run
        $conflict = $false
        foreach ($i in @(Get-PlanUndoOrder $run.steps)) {
            $step = $run.steps[$i]
            try {
                $evidence = Get-StorageUndoEvidence $run $i $files.manifest $LogDir
                if (Test-Path -LiteralPath $evidence.original -ErrorAction Stop) { throw 'RESTORE_TARGET_OCCUPIED' }
                Assert-StorageHeldState $evidence $evidence.held
                $step.status = 'UNDO_PREPARED'
                Save-StorageRun $files.manifest $run $step
                Assert-StoragePlainPath $evidence.original
                Assert-StorageHeldState $evidence $evidence.held
                Move-StorageObject $evidence.held $evidence.original $evidence.directory
                try { Assert-StorageHeldState $evidence $evidence.original }
                catch {
                    Undo-StorageMoveIfVerified $evidence.original $evidence.held $evidence.item $evidence.item.identity $evidence.directory
                    throw
                }
                $step.status = 'UNDONE'
                $evidence.item.state = 'restored'
                $run.summary.quarantined_bytes -= $evidence.item.size_bytes
                $null = $step.Remove('undo_reason_code')
            } catch {
                if ($step.status -ne 'UNDO_PREPARED') { $step.status = 'UNDO_CONFLICT' }
                $step.undo_reason_code = if ($_.Exception.Message -cmatch '^[A-Z_]+$') { $_.Exception.Message } else { 'RESTORE_FAILED' }
                $conflict = $true
            }
            Save-StorageRun $files.manifest $run $step
            if ($conflict) { break }
        }
        $run.undo_status = if ($conflict) { 'NEEDS_ATTENTION' } else { 'SUCCEEDED' }
        Save-StorageRun $files.manifest $run
        return Save-StorageResult $OutJson $run $(if ($conflict) { 1 } else { 0 })
    } catch {
        $reason = if ($_.Exception.Message -cmatch '^[A-Z_]+$') { $_.Exception.Message } else { 'RUN_UNAVAILABLE' }
        if ($ReadOnly) {
            $observation = if ($reason -ceq 'RUN_ACTIVE') { 'ACTIVE' } else { 'NEEDS_VERIFICATION' }
            $view = New-DesktopRunFallback $files 'storage' $RunId ${function:New-StorageRun} $reason $observation
            return Save-StorageResult $OutJson $view 0
        }
        $observation = if ($reason -ceq 'RUN_ACTIVE') { 'ACTIVE' } else { 'NEEDS_VERIFICATION' }
        return Save-StorageResult $OutJson (New-DesktopRunFallback $files 'storage' $RunId ${function:New-StorageRun} $reason $observation) 2
    } finally {
        if ($lock) { $lock.Dispose() }
        if ($mutationLock) { $mutationLock.Dispose() }
    }
}
