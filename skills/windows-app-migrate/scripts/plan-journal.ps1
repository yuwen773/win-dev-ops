#requires -Version 7.0

function Write-AtomicPlanText([string]$Path, [string]$Text, [switch]$NoClobber) {
    $Path = [IO.Path]::GetFullPath($Path)
    $temporaryPath = $Path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        $stream = [IO.File]::Open($temporaryPath, 'CreateNew', 'Write', 'None')
        try {
            $bytes = [Text.Encoding]::UTF8.GetBytes($Text)
            $stream.Write($bytes, 0, $bytes.Length)
            $stream.Flush($true)
        } finally {
            $stream.Dispose()
        }
        [IO.File]::Move($temporaryPath, $Path, -not $NoClobber)
    } finally {
        [IO.File]::Delete($temporaryPath)
    }
}

function Write-AtomicPlanJson([string]$Path, $Value, [switch]$NoClobber) {
    Write-AtomicPlanText -Path $Path -Text (ConvertTo-Json -InputObject $Value -Depth 32) -NoClobber:$NoClobber
}

function Get-PlanRunOutcome($Phases, $Steps) {
    $applied = @($Steps | Where-Object status -in @('APPLIED', 'IRREVERSIBLE')).Count
    if (@($Phases | Where-Object status -eq 'CANCELLED').Count) {
        return $(if ($applied) { 'PARTIAL' } else { 'CANCELLED' })
    }
    if (@($Phases | Where-Object status -eq 'INTERRUPTED').Count) { return 'INTERRUPTED' }
    if (@($Phases | Where-Object status -ne 'SUCCEEDED').Count -eq 0) { return 'SUCCEEDED' }
    return $(if ($applied) { 'PARTIAL' } else { 'FAILED' })
}

function Get-PlanUndoOrder($Steps) {
    for ($i = $Steps.Count - 1; $i -ge 0; $i--) {
        if ($Steps[$i].reversible -and $Steps[$i].status -in @('APPLIED', 'UNDO_CONFLICT', 'UNDO_PREPARED')) {
            $i
        }
    }
}

function Save-PlanUndo([string]$Path, [string[]]$Header, [string[]]$Steps, [string[]]$Footer = @()) {
    $reverseSteps = [string[]]@()
    if ($Steps) { $reverseSteps = $Steps.Clone() }
    [array]::Reverse($reverseSteps)
    $body = @('$undoFailures = 0')
    foreach ($step in $reverseSteps) {
        $body += 'try {'
        $body += $step
        $body += '} catch { $undoFailures++; Write-Warning $_.Exception.Message }'
    }
    $body += $Footer
    $body += 'if ($undoFailures -gt 0) { throw "$undoFailures rollback step(s) failed." }'
    Write-AtomicPlanText -Path $Path -Text (($Header + $body) -join [Environment]::NewLine)
}

function Register-GeneratedPlanStep(
    [System.Collections.Generic.List[string]]$Apply,
    [System.Collections.Generic.List[string]]$Undo,
    [int]$ApplyStart, [int]$UndoStart, [int]$Index, [string]$Type
) {
    if ($Apply.Count -eq $ApplyStart) { return }
    $argsText = " -Directory (Join-Path `$PSScriptRoot 'admin-steps') -Index $Index -Type '$Type'"
    $Apply.Insert($ApplyStart, "Write-PlanStepStatus$argsText -Status 'PREPARED'")
    $Apply.Insert($ApplyStart + 1, 'try {')
    $Apply.Add("Write-PlanStepStatus$argsText -Status 'APPLIED'")
    $Apply.Add("} catch { Write-PlanStepStatus$argsText -Status 'FAILED'; throw }")
    $count = $Undo.Count - $UndoStart
    if ($count -gt 0) {
        $steps = $Undo.GetRange($UndoStart, $count).ToArray()
        [array]::Reverse($steps)
        $Undo.RemoveRange($UndoStart, $count)
        $marker = 'admin-steps/step-{0:D4}.json' -f $Index
        $Undo.Add("if (Test-Path -LiteralPath (Join-Path `$PSScriptRoot '$marker')) { $($steps -join [Environment]::NewLine) }")
    }
}

function Write-PlanElevationLauncher([string]$CmdPath, [string]$RunnerPath, [string]$Title) {
    $dispatch = [IO.Path]::ChangeExtension($CmdPath, '.launcher.ps1')
    $runnerName = [IO.Path]::GetFileName($RunnerPath).Replace("'", "''")
    $body = @(
        '#requires -Version 7.0'
        '$ErrorActionPreference = "Stop"'
        ('$runner = Join-Path $PSScriptRoot ' + "'" + $runnerName + "'")
        '$arguments = ''-NoLogo -NoProfile -ExecutionPolicy Bypass -File "{0}"'' -f $runner'
        '$child = Start-Process -FilePath (Join-Path $PSHOME ''pwsh.exe'') -Verb RunAs -ArgumentList $arguments -PassThru -Wait'
        'exit $child.ExitCode'
    )
    Write-AtomicPlanText -Path $dispatch -Text ($body -join [Environment]::NewLine)
    $safeTitle = $Title -replace '[^A-Za-z0-9 ()_-]', ''
    $cmd = @('@echo off', "title $safeTitle",
        'pwsh.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dpn0.launcher.ps1"',
        'exit /b %ERRORLEVEL%')
    Write-AtomicPlanText -Path $CmdPath -Text (($cmd -join "`r`n") + "`r`n")
}

function Write-PlanStepStatus([string]$Directory, [int]$Index, [string]$Type, [string]$Status) {
    $record = @{ index = $Index; type = $Type; status = $Status; updated_at = (Get-Date).ToString('o') }
    $path = Join-Path $Directory ('step-{0:D4}.json' -f $Index)
    Write-AtomicPlanText -Path $path -Text ($record | ConvertTo-Json -Compress)
}
