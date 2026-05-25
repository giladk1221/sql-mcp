#!/usr/bin/env bash
# Provisions the SQL MCP Server demo infrastructure via Bicep.
#
# Creates: RG, VNet (+ NSG + APIM subnet), Log Analytics, App Insights,
#          Key Vault, 2 SQL servers (sqla + sqlb) + 4 DBs (Standard S0),
#          2 UAMIs (sales + finance), ACR (Basic), ACA env (Limited to VNet),
#          APIM (Standard v2) + Application Insights logger.
#
# Prerequisites:
#   - Azure CLI logged in (`az login`) with the right subscription selected
#   - `./scripts/bootstrap-entra.sh` already run (writes .entra-values and
#      updates infra/main.parameters.json with sqlAdminObjectId + clientIp)
#
# Env vars (with defaults):
#   RG       — resource group name (default: rg-sqlmcp-demo)
#   LOCATION — Azure region (default: swedencentral)
#
# APIM Standard v2 takes ~15-25 minutes to provision. That's the long pole.
# Idempotent: re-run safely.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PARAMS="$ROOT/infra/main.parameters.json"

: "${RG:=rg-sqlmcp-demo}"
: "${LOCATION:=swedencentral}"

echo "==> Sanity checks"
command -v az >/dev/null   || { echo "ERROR: az CLI required"; exit 1; }
command -v jq >/dev/null   || { echo "ERROR: jq required";     exit 1; }
az account show >/dev/null || { echo "ERROR: Run 'az login' first"; exit 1; }

# Ensure bootstrap-entra has run (parameters must not contain placeholders)
for needle in "REPLACE_ME_VIA_BOOTSTRAP_ENTRA"; do
  if grep -q "$needle" "$PARAMS"; then
    echo "ERROR: $PARAMS still contains '$needle'."
    echo "       Run ./scripts/bootstrap-entra.sh first to populate it."
    exit 1
  fi
done

[ -f "$ROOT/.entra-values" ] || {
  echo "ERROR: .entra-values not found. Run ./scripts/bootstrap-entra.sh first."
  exit 1
}

echo "==> Creating resource group $RG in $LOCATION (if not exists)"
az group create -n "$RG" -l "$LOCATION" -o none

echo "==> Deploying Bicep (APIM is the long pole — ~15-25 minutes)"
DEPLOYMENT_NAME="sqlmcp-$(date +%Y%m%d-%H%M%S)"
az deployment group create \
  --resource-group "$RG" \
  --template-file "$ROOT/infra/main.bicep" \
  --parameters @"$PARAMS" \
  --parameters location="$LOCATION" \
  --name "$DEPLOYMENT_NAME" \
  --query "properties.outputs" -o json | tee "$ROOT/.last-outputs.json"

echo ""
echo "════════════════════════════════════════════════════════════════"
echo " ✓ Infrastructure deployed"
echo "════════════════════════════════════════════════════════════════"
jq -r 'to_entries[] | "  \(.key) = \(.value.value)"' "$ROOT/.last-outputs.json"

cat <<EOF

Next steps:
  RG=$RG ./scripts/seed-sql.sh            # 3. SQL schemas + data + UAMI grants
  RG=$RG ./scripts/deploy-containers.sh   # 4. DAB images + container apps + APIM type=mcp
  RG=$RG ./scripts/test-e2e.sh            # 5. End-to-end smoke test
EOF
