#requires -Version 7.0
function Write-StorageAuditJson([string[]]$Drives, [string[]]$CodeRoots, [string]$OutJson) {
    $volumes = @(foreach ($letter in $Drives) {
        $letter = $letter.TrimEnd(':\').ToUpperInvariant()
        $row = [ordered]@{ drive_letter = $letter; total_bytes = $null; available_bytes = $null; collection_status = 'unavailable' }
        try {
            if ($letter -cnotmatch '^[A-Z]$') { throw 'Expected a drive letter.' }
            $drive = [IO.DriveInfo]::new("$($letter):\")
            if ($drive.DriveType -eq 'Fixed' -and $drive.IsReady) {
                $total = $drive.TotalSize
                $available = $drive.AvailableFreeSpace
                $row.total_bytes = $total
                $row.available_bytes = $available
                $row.collection_status = 'measured'
            }
        } catch {}
        $row
    })

    $findings = [Collections.Generic.List[object]]::new()
    $coverage = [ordered]@{ volumes = 'measured'; cache_backflow = 'measured'; native_config = 'measured'; git_worktrees = 'measured' }
    $measured = @($volumes | Where-Object collection_status -eq 'measured').Count
    if (-not $measured) { $coverage.volumes = 'unavailable' }
    elseif ($measured -ne $volumes.Count) { $coverage.volumes = 'partial' }
    $cacheCoverage = 'measured'
    try {
        foreach ($hit in @(Get-CacheBackflowReport -MinWarnGB 0.2 -Coverage ([ref]$cacheCoverage))) {
            $findings.Add(@{
                type = $hit.Kind.ToLowerInvariant(); severity = 'warning'
                parameters = @{ name = $hit.Name; path = $hit.Path; size_gib = $hit.GB; env_var = $hit.EnvVar; config_hint = $hit.ConfigHint }
            })
        }
    } catch { $cacheCoverage = 'partial' }
    $coverage.cache_backflow = $cacheCoverage

    $nativeConfigs = @(try {
        foreach ($row in @(Get-NativeConfigBackstops -ReportReadErrors)) {
            if (-not $row.Collected) { $coverage.native_config = 'partial' }
            if ($row.NeedsBackstop) {
                $findings.Add(@{ type = 'native_config_missing'; severity = 'warning'; parameters = @{ name = $row.Tool; env_var = $row.EnvVar } })
            }
            @{
                tool = $row.Tool; env_var = $row.EnvVar; config_path = $row.ConfigPath
                status = if (-not $row.Collected) { 'unknown' } elseif ($row.NeedsBackstop) { 'missing' } elseif ($row.ConfigValue) { 'configured' } else { 'not_detected' }
            }
        }
    } catch { $coverage.native_config = 'partial' })

    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $worktrees = @(if (-not (Get-Command git.exe -ErrorAction SilentlyContinue)) {
        $coverage.git_worktrees = 'unavailable'
    } else {
        foreach ($root in $CodeRoots) {
            try {
                foreach ($repo in @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction Stop)) {
                    if (-not $seen.Add($repo.FullName) -or ($repo.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
                    foreach ($tree in @(Get-GitWorktreesDetailed -RepoPath $repo.FullName)) {
                        if ($tree.State -eq 'UNREADABLE') { $coverage.git_worktrees = 'partial' }
                        @{
                            repository = $tree.RepoName; path = $tree.WinPath; branch = $tree.Branch; status = $tree.State
                            is_locked = $tree.IsLocked
                            dirty_files = if ($tree.DirtyFiles -lt 0) { $null } else { $tree.DirtyFiles }
                        }
                    }
                }
            } catch { $coverage.git_worktrees = 'partial' }
        }
    })
    $report = [ordered]@{
        schema_version = 1; collected_at = [DateTimeOffset]::UtcNow.ToString('o')
        volumes = $volumes; coverage = $coverage; findings = $findings.ToArray()
        native_configs = $nativeConfigs; worktrees = $worktrees
    }
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($OutJson)))
    Write-AtomicPlanJson $OutJson $report -NoClobber
}
