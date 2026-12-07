#requires -Version 7.0
[CmdletBinding()]
param(
    [string]$StorageScripts = (Join-Path (Split-Path -Parent $PSScriptRoot) 'skills/windows-storage-ops/scripts'),
    [string]$NetworkScripts = (Join-Path (Split-Path -Parent $PSScriptRoot) 'skills/windows-network-ops/scripts')
)

$ErrorActionPreference = 'Stop'
$scratch = Join-Path $env:TEMP ('win-dev-ops-release-guard-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $scratch
try {
    . (Join-Path $StorageScripts 'safe-fs.ps1')
    $planPath = Join-Path $scratch 'plan.json'
    $log = Join-Path $scratch 'storage-logs'
    $protected = @(
        "$($env:SystemDrive)\"
        (Join-Path $env:windir 'System32')
        $env:ProgramFiles
        [Environment]::GetFolderPath('UserProfile')
    )
    foreach ($target in $protected) {
        $rejected = $false
        try { $null = Assert-StorageDeletionPath $target }
        catch {
            if ($_.Exception.Message -notmatch 'Protected') { throw }
            $rejected = $true
        }
        if (-not $rejected) { throw 'A protected target passed deletion preflight.' }

        @{ name = 'protected target'; actions = @(@{ type = 'remove_longpath_dir'; path = $target; disposition = 'permanent' }) } |
            ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $planPath -Encoding utf8
        $output = & pwsh.exe -NoLogo -NoProfile -File (Join-Path $StorageScripts 'invoke-storage-plan.ps1') -PlanPath $planPath -LogDir $log 2>&1
        if ($LASTEXITCODE -eq 0 -or ($output -join ' ') -notmatch 'Protected' -or (Test-Path -LiteralPath $log)) {
            throw 'Protected Storage preview must fail before creating a log or touching the target.'
        }
    }
    if ((Assert-StorageDeletionPath (Join-Path $scratch 'removable')) -ne (Join-Path $scratch 'removable')) {
        throw 'A normal temporary path must remain admissible.'
    }
    $disposable = Join-Path $scratch 'disposable.txt'
    'guard fixture' | Set-Content -LiteralPath $disposable
    @{ name = 'unconfirmed deletion'; actions = @(@{ type = 'remove_file'; path = $disposable; disposition = 'permanent' }) } |
        ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $planPath -Encoding utf8
    $output = & pwsh.exe -NoLogo -NoProfile -File (Join-Path $StorageScripts 'invoke-storage-plan.ps1') -PlanPath $planPath -LogDir $log -Execute -ConfirmedByUser 2>&1
    if ($LASTEXITCODE -eq 0 -or ($output -join ' ') -notmatch 'ConfirmPermanentDeletion' -or
        -not (Test-Path -LiteralPath $disposable) -or (Test-Path -LiteralPath $log)) {
        throw 'Permanent deletion must require its own confirmation before any plan action.'
    }
    'Storage protected targets rejected before Dry-Run writes.'

    . (Join-Path $NetworkScripts 'net-common.ps1')
    $mock = Join-Path $scratch 'mock-tuner.ps1'
    @'
param([switch]$Execute, [switch]$ConfirmedByUser, [switch]$Elevated, [string]$EthernetName)
if (-not ($Execute -and $ConfirmedByUser -and $Elevated) -or $EthernetName -cne "O'Brien 以太网") { exit 9 }
exit 23
'@ | Set-Content -LiteralPath $mock -Encoding utf8
    $launcher = New-NetworkElevationLauncher -Directory $scratch -ScriptPath $mock -Arguments @{
        Execute = $true; ConfirmedByUser = $true; Elevated = $true; EthernetName = "O'Brien 以太网"
    }
    $dispatcher = [IO.Path]::ChangeExtension($launcher, '.ps1')
    $runner = [IO.Path]::ChangeExtension($launcher, '.run.ps1')
    $null = [Management.Automation.Language.Parser]::ParseFile($dispatcher, [ref]$null, [ref]$null)
    $uac = [regex]::Matches((Get-Content -LiteralPath $dispatcher -Raw), '-Verb RunAs')
    if ($uac.Count -ne 1 -or (Get-Content -LiteralPath $launcher -Raw) -notmatch '%~dpn0\.ps1') {
        throw 'Expected a .cmd dispatcher with exactly one UAC launch.'
    }
    & pwsh.exe -NoLogo -NoProfile -File $runner
    if ($LASTEXITCODE -ne 23) { throw 'Network runner did not preserve Unicode arguments and the child exit code.' }
    'Network launcher contains one UAC dispatch and preserves arguments and exit status.'
} finally {
    foreach ($file in Get-ChildItem -LiteralPath $scratch -File) { Remove-Item -LiteralPath $file.FullName }
    if (-not (Test-Path -LiteralPath $log)) { [IO.Directory]::Delete($scratch) }
}
