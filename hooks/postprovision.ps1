#!/usr/bin/env pwsh
# postprovision.ps1 - Build image, create hosted agent, start container

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

Write-Host "`n=== Post-provision: Building and deploying hosted agent ===" -ForegroundColor Cyan

# ── Read environment ────────────────────────────────────────────────────────
$acrName = $env:AZURE_ACR_NAME
$acrLoginServer = $env:AZURE_ACR_LOGIN_SERVER
$projectEndpoint = $env:PROJECT_ENDPOINT
$modelDeploymentName = $env:MODEL_DEPLOYMENT_NAME
$agentName = $env:AGENT_NAME
$resourceGroup = $env:AZURE_RESOURCE_GROUP
$aiServicesName = $env:AZURE_AI_SERVICES_NAME

if (-not $acrName -or -not $projectEndpoint -or -not $agentName) {
    Write-Error "Missing required environment variables. Ensure azd provision completed successfully."
    exit 1
}

# ── Resolve Python ──────────────────────────────────────────────────────────
$venvPython = Join-Path $PSScriptRoot ".." ".venv" "Scripts" "python.exe"
if (Test-Path $venvPython) {
    $python = $venvPython
} else {
    $python = "python"
}

Write-Host "Installing deployment dependencies..." -ForegroundColor Yellow
& $python -m pip install "azure-ai-projects>=2.0.0" "azure-identity" --quiet 2>&1 | Out-Null

# ── Step 1: ACR cloud build ────────────────────────────────────────────────
$imageTag = Get-Date -Format "yyyyMMddHHmmss"
$imageName = "hostedagent"
$fullImage = "${acrLoginServer}/${imageName}:${imageTag}"

Write-Host "`nStep 1: Building container image: $fullImage" -ForegroundColor Yellow

# Use --no-logs to avoid Windows charmap/cp1252 encoding crash in Azure CLI's colorama
az acr build `
    --registry $acrName `
    --image "${imageName}:${imageTag}" `
    --platform linux/amd64 `
    --file Dockerfile `
    --no-logs `
    .

if ($LASTEXITCODE -ne 0) {
    Write-Error "ACR build failed"
    exit 1
}

Write-Host "Image built and pushed: $fullImage" -ForegroundColor Green

# ── Steps 2-4: Deploy agent via Python SDK ──────────────────────────────────
Write-Host "`nDeploying agent via Python SDK..." -ForegroundColor Yellow
$deployScript = Join-Path $PSScriptRoot "deploy_agent.py"
& $python $deployScript $fullImage

if ($LASTEXITCODE -ne 0) {
    Write-Warning "Agent deployment returned non-zero exit code: $LASTEXITCODE"
    Write-Host "Infrastructure was provisioned. You may need to deploy the agent manually via the Foundry portal."
}

# ── Update .env ─────────────────────────────────────────────────────────────
Write-Host "`nUpdating .env file..." -ForegroundColor Yellow
$envFile = Join-Path $PSScriptRoot ".." ".env"
$envContent = @"
# IMPORTANT: Never commit .env to version control - add it to .gitignore
# Updated by azd postprovision hook on $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')

PROJECT_ENDPOINT=$projectEndpoint
MODEL_DEPLOYMENT_NAME=$modelDeploymentName
AZURE_RESOURCE_GROUP=$resourceGroup
AZURE_AI_SERVICES_NAME=$aiServicesName
AZURE_ACR_NAME=$acrName
AZURE_ACR_LOGIN_SERVER=$acrLoginServer
AGENT_NAME=$agentName
"@
$envContent | Set-Content -Path $envFile -Encoding UTF8
Write-Host ".env updated" -ForegroundColor Green

Write-Host "`n=== Post-provision complete ===" -ForegroundColor Cyan

Write-Host ""
Write-Host "=== Deployment complete ===" -ForegroundColor Cyan
Write-Host "Agent: $agentName" -ForegroundColor White
Write-Host "Project Endpoint: $projectEndpoint" -ForegroundColor White
Write-Host "Image: $fullImage" -ForegroundColor White
