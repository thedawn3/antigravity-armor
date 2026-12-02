# Antigravity armor -- Windows installer (dry-run unless -Apply is confirmed).
param([switch]$Apply, [switch]$SkipTests, [string]$Model = 'deepseek-chat')
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

function Invoke-NodeStep {
    param([string[]]$Arguments)
    & node @Arguments
    if ($LASTEXITCODE -ne 0) { throw "node $($Arguments -join ' ') failed (exit $LASTEXITCODE)" }
}

function Get-ProxyListener {
    Get-NetTCPConnection -State Listen | Where-Object { $_.LocalPort -eq $port }
}

$checkpoint = $null
$started = $null
Push-Location $root
try {
    Invoke-NodeStep @('src/cli.mjs', 'install')
    if (-not $Apply) { return }
    if ((Read-Host 'Type APPLY to modify the host and start its configured model proxy') -cne 'APPLY') {
        Write-Host 'Cancelled without applying changes.'
        return
    }
    if (-not $SkipTests) { Invoke-NodeStep @('test/run.mjs') }
    $port = [int](Get-Content -LiteralPath 'armor.config.json' -Raw | ConvertFrom-Json).divert.port
    $checkpoint = Invoke-NodeStep @('scripts/install-checkpoint.mjs', 'capture')
    Invoke-NodeStep @('src/cli.mjs', 'install', '--apply', '--strict')

    if (-not (Get-ProxyListener)) {
        $started = Start-Process -FilePath 'node' -ArgumentList @('src/cli.mjs', 'divert', 'run', "--model=$Model") -WorkingDirectory $root -WindowStyle Hidden -PassThru
        for ($attempt = 0; $attempt -lt 20; $attempt++) {
            $started.Refresh()
            if ($started.HasExited) { throw "Model proxy stopped (exit $($started.ExitCode))" }
            if (Get-ProxyListener | Where-Object { $_.OwningProcess -eq $started.Id }) { break }
            Start-Sleep -Milliseconds 250
        }
        if (-not (Get-ProxyListener | Where-Object { $_.OwningProcess -eq $started.Id })) {
            throw "Model proxy did not start on port $port"
        }
    }
    Invoke-NodeStep @('src/cli.mjs', 'status')
    Invoke-NodeStep @('scripts/install-checkpoint.mjs', 'discard', $checkpoint)
    $checkpoint = $null
    Write-Host 'Installation complete. Restart Antigravity for host changes to take effect.'
} catch {
    $failure = $_
    if ($started) {
        try {
            $started.Refresh()
            if (-not $started.HasExited) { Stop-Process -InputObject $started -Force }
        } catch { Write-Warning "Could not stop the new proxy: $_" }
    }
    if ($checkpoint) {
        try { Invoke-NodeStep @('scripts/install-checkpoint.mjs', 'restore', $checkpoint) }
        catch { Write-Warning "Rollback incomplete; checkpoint retained at $checkpoint. $_" }
    }
    [Console]::Error.WriteLine($failure.ToString())
    exit 1
} finally {
    Pop-Location
}
