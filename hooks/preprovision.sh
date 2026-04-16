#!/bin/bash
# preprovision.sh - Validate region selection and display hosted agent region info

set -euo pipefail

# ── Generate resource suffix if not already set ─────────────────────────────
SUFFIX="${AZURE_RESOURCE_SUFFIX:-}"
if [ -z "$SUFFIX" ]; then
    SUFFIX=$(cat /dev/urandom | tr -dc 'a-z0-9' | head -c 3)
    echo "Generated resource suffix: $SUFFIX"
    azd env set AZURE_RESOURCE_SUFFIX "$SUFFIX"
else
    echo "Using existing resource suffix: $SUFFIX"
fi

# ── Load supported regions from config ──────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CONFIG_PATH="$SCRIPT_DIR/../infra/supported-regions.json"

if [ ! -f "$CONFIG_PATH" ]; then
    echo "ERROR: Supported regions config not found at: $CONFIG_PATH"
    exit 1
fi

# Extract region names from JSON
SUPPORTED_REGIONS=$(python3 -c "
import json, sys
with open('$CONFIG_PATH') as f:
    data = json.load(f)
for r in data['regions']:
    print(r['name'])
" 2>/dev/null || jq -r '.regions[].name' "$CONFIG_PATH")

# ── Display region guidance ─────────────────────────────────────────────────
echo ""
echo "╔══════════════════════════════════════════════════════════════════╗"
echo "║  HOSTED AGENT REGION NOTICE                                    ║"
echo "║                                                                ║"
echo "║  Not all Azure regions support Foundry hosted agents.          ║"
echo "║  Only regions with Responses API support can be used.          ║"
echo "║                                                                ║"
echo "║  See: infra/supported-regions.json for the full list.          ║"
echo "║  Docs: https://aka.ms/foundry-hosted-agents-regions            ║"
echo "╚══════════════════════════════════════════════════════════════════╝"
echo ""

# ── Validate selected region ────────────────────────────────────────────────
LOCATION="${AZURE_LOCATION:-}"

if [ -z "$LOCATION" ]; then
    echo "Supported regions:"
    python3 -c "
import json
with open('$CONFIG_PATH') as f:
    data = json.load(f)
for r in data['regions']:
    print(f\"  - {r['name']} ({r['displayName']})\")
" 2>/dev/null || jq -r '.regions[] | "  - \(.name) (\(.displayName))"' "$CONFIG_PATH"
    echo ""
    echo "Region will be selected during provisioning."
else
    if echo "$SUPPORTED_REGIONS" | grep -qx "$LOCATION"; then
        echo "Region '$LOCATION' is supported for hosted agents."
    else
        echo ""
        echo "ERROR: Region '$LOCATION' does NOT support Foundry hosted agents."
        echo ""
        echo "Supported regions:"
        python3 -c "
import json
with open('$CONFIG_PATH') as f:
    data = json.load(f)
for r in data['regions']:
    print(f\"  - {r['name']} ({r['displayName']})\")
" 2>/dev/null || jq -r '.regions[] | "  - \(.name) (\(.displayName))"' "$CONFIG_PATH"
        echo ""
        echo "To change your region, run:"
        echo "  azd env set AZURE_LOCATION <region>"
        echo ""
        exit 1
    fi
fi
