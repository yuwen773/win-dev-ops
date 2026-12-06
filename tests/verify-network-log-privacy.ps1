#requires -Version 7.0
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../skills/windows-network-ops/scripts/net-common.ps1')

$log = New-TemporaryFile
try {
    $lines = @(
        '  [User]: HTTPS_PROXY=https://fixture-user:fixture%40password@proxy.example.test:8443 ; ALL_PROXY=socks5://fixture-token@[::1]:1080'
        'Plane 2 (WinINET): ProxyEnable=1 | ProxyServer=http=plain.example.test:80;https=fixture-user:fixture;password@proxy.example.test:443 | AutoConfigURL=https://pac.example.test/private/fixture-pac?key=fixture-query'
        'Plane 3 (WinHTTP): Proxy Server(s) : fixture-user:fixture-password@proxy.example.test:8080'
        '[WARN] Stale User proxy env vars detected (bypassed via --noproxy *): http_proxy=fixture-user:fixture-password@proxy.example.test:3128; https_proxy=clean.example.test:8080'
    )
    $console = @(& {
        foreach ($line in $lines) { Write-NetLog -Text $line -LogFile $log.FullName }
    } 6>&1) -join "`r`n"
    $saved = Get-Content -LiteralPath $log.FullName -Raw

    foreach ($output in @($console, $saved)) {
        if ($output -match 'fixture-(?:user|token|password|pac|query)|fixture[%]|fixture;password') {
            throw 'A synthetic credential reached the console or saved network log.'
        }
        foreach ($expected in @('https://[REDACTED]@proxy.example.test:8443', 'socks5://[REDACTED]@[::1]:1080',
                'http=plain.example.test:80;https=[REDACTED]@proxy.example.test:443', 'AutoConfigURL=[CONFIGURED]',
                '[REDACTED]@proxy.example.test:8080', '[REDACTED]@proxy.example.test:3128', 'https_proxy=clean.example.test:8080')) {
            if (-not $output.Contains($expected)) { throw "Expected sanitized diagnostic detail missing: $expected" }
        }
    }
    Write-Output '[PASS] Proxy credentials and PAC URL secrets are absent from console and saved network logs.'
} finally {
    Remove-Item -LiteralPath $log.FullName -Force
}
