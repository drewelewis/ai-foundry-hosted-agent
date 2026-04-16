#!/usr/bin/env python3
"""Deploy a hosted agent to Azure AI Foundry.

Called by the postprovision hook after the ACR image build.
Follows the exact sequence used by AI Toolkit for VS Code:
  1. Fire-and-forget capability host creation (don't block)
  2. Create agent version via SDK (proceeds regardless of cap host state)
  3. Wait for capability host to reach Succeeded before starting container
  4. Start container and poll for Running status

Usage: python deploy_agent.py <full-image-url>

Required environment variables:
  PROJECT_ENDPOINT, MODEL_DEPLOYMENT_NAME, AGENT_NAME,
  AZURE_RESOURCE_GROUP, AZURE_AI_SERVICES_NAME
"""

import json
import os
import shutil
import subprocess
import sys
import time
import urllib.request

# ──────────────────────────────────────────────────────────────
# The capability host ARM API lives under CognitiveServices
# (NOT MachineLearningServices — hubs are deprecated).
#
# Path:  Microsoft.CognitiveServices/accounts/{name}/capabilityHosts/accountcaphost
# API version: 2025-04-01-preview
# Body:  {"properties": {"capabilityHostKind": "Agents"}}
# ──────────────────────────────────────────────────────────────
CAP_HOST_API_VERSION = "2025-04-01-preview"
CAP_HOST_NAME = "accountcaphost"
DATA_PLANE_API_VERSION = "2025-11-15-preview"


def run_az(*args):
    """Run an az CLI command and return (stdout, returncode, stderr)."""
    az_path = shutil.which("az") or shutil.which("az.cmd") or "az"
    cmd = [az_path] + list(args)
    result = subprocess.run(cmd, capture_output=True, text=True)
    return result.stdout.strip(), result.returncode, result.stderr.strip()


def step(num, msg):
    print(f"\n{'='*60}")
    print(f"  Step {num}: {msg}")
    print(f"{'='*60}")


def cap_host_url(sub_id, resource_group, ai_services_name):
    return (
        f"https://management.azure.com/subscriptions/{sub_id}"
        f"/resourceGroups/{resource_group}"
        f"/providers/Microsoft.CognitiveServices/accounts/{ai_services_name}"
        f"/capabilityHosts/{CAP_HOST_NAME}"
        f"?api-version={CAP_HOST_API_VERSION}"
    )


def get_cap_host_state(url):
    """Return (state_string, found_bool)."""
    out, rc, _ = run_az("rest", "--method", "get", "--url", url, "-o", "json")
    if rc != 0:
        return None, False
    state = json.loads(out).get("properties", {}).get("provisioningState", "Unknown")
    return state, True


def ensure_cap_host_started(sub_id, resource_group, ai_services_name):
    """Fire-and-forget: create the capability host if missing. Does NOT wait."""
    url = cap_host_url(sub_id, resource_group, ai_services_name)

    state, found = get_cap_host_state(url)
    if found:
        print(f"  Capability host state: {state}")
        if state == "Failed":
            print("  Capability host previously failed. Deleting and recreating...")
            run_az("rest", "--method", "delete", "--url", url)
            time.sleep(5)
        elif state in ("Succeeded", "Creating"):
            return
    else:
        print("  Capability host not found, creating a new one...")

    body = json.dumps({"properties": {"capabilityHostKind": "Agents"}})
    _, rc, err = run_az(
        "rest", "--method", "put", "--url", url,
        "--headers", "content-type=application/json",
        "--body", body,
    )
    if rc != 0:
        print(f"  WARNING: Capability host PUT returned: {err}")
    else:
        print("  Capability host creation initiated (fire-and-forget)")


def wait_for_cap_host(sub_id, resource_group, ai_services_name, timeout_seconds=300):
    """Poll until capability host reaches Succeeded. Called before container start."""
    url = cap_host_url(sub_id, resource_group, ai_services_name)
    deadline = time.time() + timeout_seconds

    while time.time() < deadline:
        state, found = get_cap_host_state(url)
        if found:
            if state == "Succeeded":
                print(f"  Capability host ready (Succeeded)")
                return True
            if state == "Failed":
                print("ERROR: Capability host creation failed", file=sys.stderr)
                return False
            print(f"  Capability host state: {state} (waiting...)")
        else:
            print("  Waiting for capability host...")
        time.sleep(10)

    print("ERROR: Capability host did not reach Succeeded within timeout", file=sys.stderr)
    return False


def main():
    if len(sys.argv) < 2:
        print("Usage: python deploy_agent.py <image-url>", file=sys.stderr)
        sys.exit(1)

    image = sys.argv[1]
    project_endpoint = os.environ["PROJECT_ENDPOINT"]
    model_deployment = os.environ["MODEL_DEPLOYMENT_NAME"]
    agent_name = os.environ["AGENT_NAME"]
    resource_group = os.environ["AZURE_RESOURCE_GROUP"]
    ai_services_name = os.environ["AZURE_AI_SERVICES_NAME"]

    sub_id, rc, _ = run_az("account", "show", "--query", "id", "-o", "tsv")
    if rc != 0:
        print("ERROR: Failed to get subscription ID", file=sys.stderr)
        sys.exit(1)

    # ── Step 1: Fire-and-forget capability host creation ────────────
    # Matches AI Toolkit behavior: kick off creation, don't block.
    step(1, "Ensuring capability host exists")
    ensure_cap_host_started(sub_id, resource_group, ai_services_name)

    # ── Step 2: Create agent version (proceeds even if cap host still creating)
    step(2, f"Creating agent version: {agent_name}")

    from azure.ai.projects import AIProjectClient
    from azure.ai.projects.models import (
        HostedAgentDefinition,
        ProtocolVersionRecord,
        AgentProtocol,
    )
    from azure.identity import DefaultAzureCredential

    client = AIProjectClient(
        endpoint=project_endpoint,
        credential=DefaultAzureCredential(),
        allow_preview=True,
    )

    agent = client.agents.create_version(
        agent_name=agent_name,
        definition=HostedAgentDefinition(
            container_protocol_versions=[
                ProtocolVersionRecord(protocol=AgentProtocol.RESPONSES, version="v1")
            ],
            cpu="1",
            memory="2Gi",
            image=image,
            environment_variables={
                "PROJECT_ENDPOINT": project_endpoint,
                "MODEL_DEPLOYMENT_NAME": model_deployment,
            },
        ),
    )
    version = agent.version
    print(f"  Agent version created: {version}")

    # ── Step 3: Wait for capability host THEN start container ───────
    # Matches AI Toolkit: checks cap host state right before container start.
    step(3, "Starting agent container")

    print("  Waiting for capability host before starting container...")
    if not wait_for_cap_host(sub_id, resource_group, ai_services_name):
        sys.exit(1)

    token, rc, _ = run_az(
        "account", "get-access-token",
        "--resource", "https://ai.azure.com",
        "--query", "accessToken", "-o", "tsv",
    )
    if rc != 0:
        print("ERROR: Failed to get access token for ai.azure.com", file=sys.stderr)
        sys.exit(1)

    # URL pattern from Azure AI Foundry extension:
    #   POST .../containers/default:start  (NOT /containers/start)
    #   Body: {"min_replicas": 1, "max_replicas": 1}
    start_url = (
        f"{project_endpoint}/agents/{agent_name}/versions/{version}"
        f"/containers/default:start?api-version={DATA_PLANE_API_VERSION}"
    )
    start_body = json.dumps({"min_replicas": 1, "max_replicas": 1}).encode()

    print("  Starting container...")
    operation_id = None
    for attempt in range(3):
        try:
            req = urllib.request.Request(start_url, method="POST", data=start_body)
            req.add_header("Authorization", f"Bearer {token}")
            req.add_header("Content-Type", "application/json")
            with urllib.request.urlopen(req, timeout=60) as resp:
                body = resp.read().decode()
                print(f"  Container start initiated")
                if body:
                    try:
                        data = json.loads(body)
                        if "id" in data:
                            operation_id = data["id"]
                            print(f"  Operation ID: {operation_id}")
                    except json.JSONDecodeError:
                        pass
            break
        except Exception as e:
            print(f"  Attempt {attempt + 1}/3: {e}")
            if attempt < 2:
                print("  Retrying in 15 seconds...")
                time.sleep(15)

    # ── Step 4: Poll for Running status ─────────────────────────────
    step(4, "Waiting for container to be ready")

    # Container details URL: .../containers/default (NOT /containers)
    status_url = (
        f"{project_endpoint}/agents/{agent_name}/versions/{version}"
        f"/containers/default?api-version={DATA_PLANE_API_VERSION}"
    )

    for i in range(30):
        time.sleep(10)
        try:
            req = urllib.request.Request(status_url)
            req.add_header("Authorization", f"Bearer {token}")
            with urllib.request.urlopen(req, timeout=30) as resp:
                data = json.loads(resp.read().decode())
                status = data.get("status", "Unknown")
                print(f"  Container status: {status}")
                if status == "Running":
                    print("\n  Agent container is running!")
                    return
                if status == "Failed":
                    print("\nERROR: Container failed to start", file=sys.stderr)
                    sys.exit(1)
        except Exception as e:
            print(f"  Status check: {e}")

    print("\nWARNING: Container did not reach Running state within timeout.")
    print("  The agent may still be starting. Check the Foundry portal.")


if __name__ == "__main__":
    main()
