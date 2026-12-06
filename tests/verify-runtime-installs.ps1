#requires -Version 7.0
param(
    [ValidateSet('Codex', 'Claude', 'SkillsSh', 'Antigravity')]
    [string[]]$Runtime = @('Codex', 'Claude', 'SkillsSh'),
    [string]$Bundle = (Split-Path -Parent $PSScriptRoot)
)

$ErrorActionPreference = 'Stop'
$Bundle = (Resolve-Path -LiteralPath $Bundle).Path
$temp = (Resolve-Path -LiteralPath $env:TEMP).Path
$fixture = Join-Path $temp ('win-dev-ops-install-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $fixture
$previousClaudeDir = $env:CLAUDE_CONFIG_DIR
try {
    Push-Location $fixture
    try {
        $null = git init --quiet
        if ($LASTEXITCODE -ne 0) { throw 'Could not initialize the installation fixture.' }

        foreach ($target in $Runtime) {
            switch ($target) {
                'Codex' {
                    # Run on a dedicated CI account or after selecting the same local marketplace.
                    $null = codex plugin marketplace add $Bundle --json
                    if ($LASTEXITCODE -ne 0) { throw 'Codex rejected the marketplace.' }
                    $result = codex plugin add win-dev-ops@win-dev-ops --json
                    if ($LASTEXITCODE -ne 0) { throw 'Codex native plugin installation failed.' }
                    $installed = ($result | ConvertFrom-Json).installedPath
                    foreach ($skill in Get-ChildItem -LiteralPath (Join-Path $Bundle 'skills') -Directory) {
                        $path = Join-Path $installed ('skills/' + $skill.Name + '/SKILL.md')
                        if ((Get-FileHash -LiteralPath $path).Hash -ne (Get-FileHash -LiteralPath (Join-Path $skill.FullName 'SKILL.md')).Hash) {
                            throw "Codex installed a different $($skill.Name) skill."
                        }
                    }
                }
                'Claude' {
                    $env:CLAUDE_CONFIG_DIR = Join-Path $fixture 'claude-config'
                    $result = claude plugin marketplace add $Bundle --scope project --json
                    if ($LASTEXITCODE -ne 0) { throw "Claude rejected the marketplace: $($result | Select-Object -Last 1)" }
                    $result = claude plugin install win-dev-ops@win-dev-ops --scope project --json
                    if ($LASTEXITCODE -ne 0) { throw "Claude plugin installation failed: $($result | Select-Object -Last 1)" }
                    $plugins = claude plugin list --json | ConvertFrom-Json
                    if ($LASTEXITCODE -ne 0 -or @($plugins | Where-Object id -eq 'win-dev-ops@win-dev-ops').Count -eq 0) {
                        throw 'Claude did not list the installed plugin.'
                    }
                }
                'SkillsSh' {
                    $null = npm exec --yes --package skills@1.10.0 -- skills add $Bundle --agent codex --yes --copy
                    if ($LASTEXITCODE -ne 0) { throw 'skills.sh package installation failed.' }
                    foreach ($skill in Get-ChildItem -LiteralPath (Join-Path $Bundle 'skills') -Directory) {
                        $path = Join-Path $fixture ('.agents/skills/' + $skill.Name + '/SKILL.md')
                        if (-not (Test-Path -LiteralPath $path)) { throw "skills.sh did not install $($skill.Name)." }
                    }
                }
                'Antigravity' {
                    $null = agy plugin validate $Bundle --strict --json
                    if ($LASTEXITCODE -ne 0) { throw 'Antigravity rejected the plugin package.' }
                    $null = agy plugin install $Bundle
                    if ($LASTEXITCODE -ne 0) { throw 'Antigravity native plugin installation failed.' }
                    $installed = Join-Path $env:USERPROFILE '.gemini/config/plugins/win-dev-ops'
                    foreach ($skill in Get-ChildItem -LiteralPath (Join-Path $Bundle 'skills') -Directory) {
                        $path = Join-Path $installed ('skills/' + $skill.Name + '/SKILL.md')
                        if ((Get-FileHash -LiteralPath $path).Hash -ne (Get-FileHash -LiteralPath (Join-Path $skill.FullName 'SKILL.md')).Hash) {
                            throw "Antigravity installed a different $($skill.Name) skill."
                        }
                    }
                }
            }
            Write-Output "[PASS] $target installation"
        }
    } finally {
        Pop-Location
    }
} finally {
    $env:CLAUDE_CONFIG_DIR = $previousClaudeDir
    if ((Resolve-Path -LiteralPath $fixture).Path -eq $fixture -and (Split-Path -Parent $fixture) -eq $temp) {
        Remove-Item -LiteralPath $fixture -Recurse -Force
    }
}
