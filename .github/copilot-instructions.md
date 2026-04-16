# Copilot Instructions — Azure AI Foundry Hosted Agent Deployment

## Architecture Overview

This project deploys a **hosted agent** to Azure AI Foundry using the hubless architecture
(`Microsoft.CognitiveServices/accounts` with `allowProjectManagement: true`).
Hubs (`Microsoft.MachineLearningServices/workspaces`) are **deprecated and no longer supported**.

## Deployment Sequence (Matches AI Toolkit for VS Code)

The deployment follows the exact sequence used by the AI Toolkit extension
(which delegates to the Azure AI Foundry extension `teamsdevapp.vscode-ai-foundry`):

1. **Capability host** — fire-and-forget creation, don't block
2. **ACR image build** — `az acr build` with `--no-logs` on Windows (avoids charmap/cp1252 crash)
3. **Agent version** — `AIProjectClient.agents.create_version()` (proceeds even if cap host still Creating)
4. **Wait for capability host** — poll until Succeeded before starting container
5. **Start container** — data-plane REST call
6. **Poll container status** — until Running

## Critical API Details

### Capability Host (ARM control plane)

- **Provider**: `Microsoft.CognitiveServices` (NOT `Microsoft.MachineLearningServices`)
- **Path**: `/subscriptions/{sub}/resourceGroups/{rg}/providers/Microsoft.CognitiveServices/accounts/{name}/capabilityHosts/accountcaphost`
- **API version**: `2025-04-01-preview`
- **Method**: PUT
- **Body**: `{"properties": {"capabilityHostKind": "Agents"}}`
- **No `enablePublicHostingEnvironment`** — that property causes 400 errors
- **Prerequisites**: The AI Services account MUST have `identity.type: SystemAssigned` or the capability host creation will fail with HTTP 400

### Agent Version (data-plane via Python SDK)

```python
from azure.ai.projects import AIProjectClient
from azure.ai.projects.models import HostedAgentDefinition, ProtocolVersionRecord, AgentProtocol

client = AIProjectClient(endpoint=project_endpoint, credential=DefaultAzureCredential(), allow_preview=True)
client.agents.create_version(
    agent_name=agent_name,
    definition=HostedAgentDefinition(
        container_protocol_versions=[ProtocolVersionRecord(protocol=AgentProtocol.RESPONSES, version="v1")],
        cpu="1", memory="2Gi", image=image,
        environment_variables={"PROJECT_ENDPOINT": ..., "MODEL_DEPLOYMENT_NAME": ...},
    ),
)
```

### Container Start (data-plane REST)

- **URL**: `{project_endpoint}/agents/{name}/versions/{version}/containers/default:start?api-version=2025-11-15-preview`
- **Method**: POST
- **Body**: `{"min_replicas": 1, "max_replicas": 1}`
- **Auth**: Bearer token with audience `https://ai.azure.com`

### Container Status (data-plane REST)

- **URL**: `{project_endpoint}/agents/{name}/versions/{version}/containers/default?api-version=2025-11-15-preview`
- **Method**: GET
- **Response field**: `status` (values: `Starting`, `Running`, `Failed`)

### Container Stop

- **URL**: `{project_endpoint}/agents/{name}/versions/{version}/containers/default:stop?api-version=2025-11-15-preview`

### Operation Status

- **URL**: `{project_endpoint}/agents/{name}/operations/{operationId}?api-version=2025-11-15-preview`

## Bicep Requirements

The AI Services account MUST include:

```bicep
resource aiServices 'Microsoft.CognitiveServices/accounts@2025-04-01-preview' = {
  kind: 'AIServices'
  identity: {
    type: 'SystemAssigned'  // REQUIRED for capability host creation
  }
  properties: {
    allowProjectManagement: true
    disableLocalAuth: true
    publicNetworkAccess: 'Enabled'
  }
}
```

## Common Pitfalls

| Problem | Root Cause | Fix |
|---------|-----------|-----|
| Capability host 400 Bad Request | Missing `SystemAssigned` identity on AI Services account | Add `identity.type: SystemAssigned` to Bicep |
| Capability host 400 Bad Request | Wrong API version (`2025-10-01-preview`) | Use `2025-04-01-preview` |
| Capability host 400 Bad Request | `enablePublicHostingEnvironment: true` in body | Remove it — only pass `capabilityHostKind: Agents` |
| Container start 404 | Wrong URL path (`/containers/start`) | Use `/containers/default:start` |
| Container status 404 | Wrong URL path (`/containers`) | Use `/containers/default` |
| ACR build encoding crash on Windows | Azure CLI colorama issue with cp1252 | Use `--no-logs` flag |
| `subprocess.run(["az", ...])` FileNotFoundError | `az` is a `.cmd` on Windows | Use `shutil.which("az") or shutil.which("az.cmd")` |
| PermissionDenied in Foundry Playground | Project MSI lacks role | Assign **Azure AI User** role on the project |

## Supported Regions

See `infra/supported-regions.json` for the 25 regions that support the Responses API.
The `@allowed()` list in `infra/main.bicep` must be kept in sync.
