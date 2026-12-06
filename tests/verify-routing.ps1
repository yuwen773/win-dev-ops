#requires -Version 7.0
param([switch]$RunModel)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$fixture = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'test-prompts.json') -Raw | ConvertFrom-Json
$skills = @(Get-ChildItem -LiteralPath (Join-Path $repo 'skills') -Directory | Select-Object -ExpandProperty Name)
$cases = @($fixture.routing_cases)
if ($fixture.plugin -ne 'win-dev-ops' -or $cases.Count -lt $skills.Count) { throw 'Routing fixture is incomplete.' }
foreach ($case in $cases) {
    if ($case.expected_skill -notin $skills -or [string]::IsNullOrWhiteSpace($case.prompt)) {
        throw 'Routing fixtures must have a prompt and name a bundled skill.'
    }
}
foreach ($skill in $skills) {
    if ($skill -notin $cases.expected_skill) { throw "Missing a routing fixture for $skill." }
}
Write-Output "[PASS] $($cases.Count) prompt fixtures cover $($skills.Count) skills"
if (-not $RunModel) { return }

$temp = (Resolve-Path -LiteralPath $env:TEMP).Path
$scratch = Join-Path $temp ('win-dev-ops-routing-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $scratch
try {
    $schemaPath = Join-Path $scratch 'schema.json'
    $replyPath = Join-Path $scratch 'reply.json'
    @{
        type = 'object'; additionalProperties = $false; required = @('routes')
        properties = @{ routes = @{ type = 'array'; items = @{ type = 'string' } } }
    } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $schemaPath
    $numbered = for ($i = 0; $i -lt $cases.Count; $i++) { "$($i + 1). $($cases[$i].prompt)" }
    $prompt = @(
        'Select the best matching installed win-dev-ops skill for each example, in order.'
        'This is a classification exercise. Use the installed skill descriptions. Do not use tools or perform the example requests.'
        'Return one bare skill name per example in the routes array.'
        $numbered
    ) -join [Environment]::NewLine
    & codex -a never exec --ephemeral --sandbox read-only --skip-git-repo-check -C $scratch --output-schema $schemaPath -o $replyPath $prompt *> (Join-Path $scratch 'codex.log')
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $replyPath)) { throw 'Codex did not complete the model routing check.' }
    $routes = @( (Get-Content -LiteralPath $replyPath -Raw | ConvertFrom-Json).routes )
    if ($routes.Count -ne $cases.Count) { throw 'The model did not classify every prompt.' }
    for ($i = 0; $i -lt $cases.Count; $i++) {
        if ($routes[$i] -ne $cases[$i].expected_skill) { throw "Misrouted case $($i + 1): expected $($cases[$i].expected_skill)." }
    }
    Write-Output "[PASS] Codex selected the expected skill for $($cases.Count)/$($cases.Count) prompts"
} finally {
    if ((Resolve-Path -LiteralPath $scratch).Path -eq $scratch -and (Split-Path -Parent $scratch) -eq $temp) {
        Remove-Item -LiteralPath $scratch -Recurse -Force
    }
}
