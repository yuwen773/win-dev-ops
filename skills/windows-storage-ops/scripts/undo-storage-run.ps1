#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$RunId,
    [Parameter(Mandatory)][string]$OutJson,
    [string]$LogDir = (Join-Path $env:LOCALAPPDATA 'windows-storage-ops\logs'),
    [switch]$ReadOnly
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'plan-journal.ps1')
. (Join-Path $PSScriptRoot 'storage-contract.ps1')
exit (Invoke-StorageRecordedUndo -RunId $RunId -OutJson $OutJson -LogDir $LogDir -ReadOnly:$ReadOnly)
