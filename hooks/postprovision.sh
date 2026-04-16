#!/bin/bash
# postprovision.sh - Build image, create hosted agent, start container

set -euo pipefail

echo ""
echo "=== Post-provision: Building and deploying hosted agent ==="

ACR_NAME="${AZURE_ACR_NAME:?Missing AZURE_ACR_NAME}"
ACR_LOGIN_SERVER="${AZURE_ACR_LOGIN_SERVER:?Missing AZURE_ACR_LOGIN_SERVER}"
PROJECT_EP="${PROJECT_ENDPOINT:?Missing PROJECT_ENDPOINT}"
MODEL_DEPLOY="${MODEL_DEPLOYMENT_NAME:?Missing MODEL_DEPLOYMENT_NAME}"
AGENT="${AGENT_NAME:?Missing AGENT_NAME}"
RG="${AZURE_RESOURCE_GROUP:?Missing AZURE_RESOURCE_GROUP}"
AI_SVC="${AZURE_AI_SERVICES_NAME:?Missing AZURE_AI_SERVICES_NAME}"

# ── Resolve Python ──────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
VENV_PYTHON="$SCRIPT_DIR/../.venv/bin/python"
if [ -x "$VENV_PYTHON" ]; then
    PYTHON="$VENV_PYTHON"
else
    PYTHON="python3"
fi

echo "Installing deployment dependencies..."
$PYTHON -m pip install "azure-ai-projects>=2.0.0" "azure-identity" --quiet 2>/dev/null

# ── Step 1: ACR cloud build ────────────────────────────────────────────────
IMAGE_TAG=$(date +%Y%m%d%H%M%S)
IMAGE_NAME="hostedagent"
FULL_IMAGE="${ACR_LOGIN_SERVER}/${IMAGE_NAME}:${IMAGE_TAG}"

echo ""
echo "Step 1: Building container image: $FULL_IMAGE"

az acr build \
    --registry "$ACR_NAME" \
    --image "${IMAGE_NAME}:${IMAGE_TAG}" \
    --platform linux/amd64 \
    --file Dockerfile \
    .

echo "Image built and pushed: $FULL_IMAGE"

# ── Steps 2-4: Deploy agent via Python SDK ──────────────────────────────────
echo ""
echo "Deploying agent via Python SDK..."
$PYTHON "$SCRIPT_DIR/deploy_agent.py" "$FULL_IMAGE"

# ── Update .env ─────────────────────────────────────────────────────────────
echo ""
echo "Updating .env file..."
ENV_FILE="$SCRIPT_DIR/../.env"
cat > "$ENV_FILE" <<ENVEOF
# IMPORTANT: Never commit .env to version control - add it to .gitignore
# Updated by azd postprovision hook on $(date '+%Y-%m-%d %H:%M:%S')

PROJECT_ENDPOINT=${PROJECT_EP}
MODEL_DEPLOYMENT_NAME=${MODEL_DEPLOY}
AZURE_RESOURCE_GROUP=${RG}
AZURE_AI_SERVICES_NAME=${AI_SVC}
AZURE_ACR_NAME=${ACR_NAME}
AZURE_ACR_LOGIN_SERVER=${ACR_LOGIN_SERVER}
AGENT_NAME=${AGENT}
ENVEOF
echo ".env updated"

echo ""
echo "=== Post-provision complete ==="
