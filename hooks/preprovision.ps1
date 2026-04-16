#!/usr/bin/env pwsh
# preprovision.ps1 - Validate region selection and display hosted agent region info

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ── Generate resource suffix if not already set ─────────────────────────────
$suffix = $env:AZURE_RESOURCE_SUFFIX
if (-not $suffix) {
    $chars = 'abcdefghijklmnopqrstuvwxyz0123456789'
    $suffix = -join (1..3 | ForEach-Object { $chars[(Get-Random -Maximum $chars.Length)] })
    Write-Host "Generated resource suffix: $suffix" -ForegroundColor Cyan
    azd env set AZURE_RESOURCE_SUFFIX $suffix
}
else {
    Write-Host "Using existing resource suffix: $suffix" -ForegroundColor Cyan
}

# ── Load supported regions from config ──────────────────────────────────────
$configPath = Join-Path $PSScriptRoot ".." "infra" "supported-regions.json"
if (-not (Test-Path $configPath)) {
    Write-Error "Supported regions config not found at: $configPath"
    exit 1
}
$config = Get-Content $configPath -Raw | ConvertFrom-Json
$supportedRegions = $config.regions | ForEach-Object { $_.name }

# ── Display region guidance ─────────────────────────────────────────────────
Write-Host ""
Write-Host "╔══════════════════════════════════════════════════════════════════╗" -ForegroundColor Yellow
Write-Host "║  HOSTED AGENT REGION NOTICE                                    ║" -ForegroundColor Yellow
Write-Host "║                                                                ║" -ForegroundColor Yellow
Write-Host "║  Not all Azure regions support Foundry hosted agents.          ║" -ForegroundColor Yellow
Write-Host "║  Only regions with Responses API support can be used.          ║" -ForegroundColor Yellow
Write-Host "║                                                                ║" -ForegroundColor Yellow
Write-Host "║  See: infra/supported-regions.json for the full list.          ║" -ForegroundColor Yellow
Write-Host "║  Docs: https://aka.ms/foundry-hosted-agents-regions            ║" -ForegroundColor Yellow
Write-Host "╚══════════════════════════════════════════════════════════════════╝" -ForegroundColor Yellow
Write-Host ""

# ── Validate selected region ────────────────────────────────────────────────
$location = $env:AZURE_LOCATION

if (-not $location) {
    Write-Host "Supported regions:" -ForegroundColor Cyan
    $config.regions | ForEach-Object {
        Write-Host "  - $($_.name) ($($_.displayName))" -ForegroundColor Gray
    }
    Write-Host ""
    Write-Host "Region will be selected during provisioning." -ForegroundColor Cyan
}
else {
    if ($supportedRegions -contains $location) {
        Write-Host "Region '$location' is supported for hosted agents." -ForegroundColor Green
    }
    else {
        Write-Host ""
        Write-Host "ERROR: Region '$location' does NOT support Foundry hosted agents." -ForegroundColor Red
        Write-Host ""
        Write-Host "Supported regions:" -ForegroundColor Cyan
        $config.regions | ForEach-Object {
            Write-Host "  - $($_.name) ($($_.displayName))" -ForegroundColor Gray
        }
        Write-Host ""
        Write-Host "To change your region, run:" -ForegroundColor Yellow
        Write-Host "  azd env set AZURE_LOCATION <region>" -ForegroundColor White
        Write-Host ""
        exit 1
    }
}
