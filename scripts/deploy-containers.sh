#!/usr/bin/env bash
# Build the 2 DAB images, deploy them as Container Apps, and configure APIM
# with `type=mcp` APIs that front each backend with OAuth.
#
# What this script does:
#   1. Builds 2 images in ACR (parallel): sql-mcp-mi, sql-mcp-obo
#   2. Deploys 2 container apps with the correct UAMI attachments + env vars
#   3. Configures APIM:
#        - Creates 2 backends pointing at the container FQDNs
#        - Creates 2 `type=mcp` APIs (mi-multidb-mcp, obo-mcp) with
#          mcpProperties.endpoints registering `/mcp` as the MCP route
#        - Creates 1 custom `well-known` API serving the PRM doc (RFC 9728)
#        - Creates the OIDC provider `entra-sales`
#        - Applies the JWT-validation policy template (apim/mcp-policy.xml)
#          to both MCP APIs
#   4. Smoke-tests both endpoints return 401 with proper WWW-Authenticate
#
# Both DAB containers are deployed with `external: true` on an internal ACA
# environment = "Limited to VNet" — they're reachable from APIM (in the same
# VNet) but NOT from the internet.
#
# Idempotent — safe to re-run.

set -euo pipefail
PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
: "${RG:?Set RG env var (e.g., export RG=rg-sqlmcp-demo)}"

# Required env-values from bootstrap-entra.sh
# shellcheck disable=SC1091
source "$ROOT/.entra-values"

APIM_API_VER="2025-09-01-preview"   # type=mcp requires preview API
SUB=$(az account show --query id -o tsv)

# ────────────────────────────────────────────────────────────
# Discover deployed infra (from Bicep outputs)
# ────────────────────────────────────────────────────────────
ACR=$(az acr list -g "$RG" --query "[0].name" -o tsv)
ACR_SERVER=$(az acr show -n "$ACR" --query loginServer -o tsv)
ACA_ENV_ID=$(az containerapp env list -g "$RG" --query "[0].id" -o tsv)
ACA_ENV_NAME=$(az containerapp env list -g "$RG" --query "[0].name" -o tsv)
SQLA=$(az sql server list -g "$RG" --query "[?contains(name, 'sqla')].name | [0]" -o tsv)
SQLB=$(az sql server list -g "$RG" --query "[?contains(name, 'sqlb')].name | [0]" -o tsv)
UAMI_SALES_ID=$(az identity show -g "$RG" -n sqlmcp-uami-sales --query id -o tsv)
UAMI_SALES_CLIENT=$(az identity show -g "$RG" -n sqlmcp-uami-sales --query clientId -o tsv)
UAMI_FIN_ID=$(az identity show -g "$RG" -n sqlmcp-uami-finance --query id -o tsv)
UAMI_FIN_CLIENT=$(az identity show -g "$RG" -n sqlmcp-uami-finance --query clientId -o tsv)
APPI_NAME=$(az resource list -g "$RG" --resource-type "Microsoft.Insights/components" --query "[0].name" -o tsv)
APPI_CONN=$(az resource show -g "$RG" -n "$APPI_NAME" --resource-type "Microsoft.Insights/components" --query "properties.ConnectionString" -o tsv)
APIM=$(az apim list -g "$RG" --query "[0].name" -o tsv)
APIM_BASE="https://management.azure.com/subscriptions/$SUB/resourceGroups/$RG/providers/Microsoft.ApiManagement/service/$APIM"
GATEWAY="https://$APIM.azure-api.net"

cat <<EOF
═══════════════════════════════════════════════════════════════
 Context
═══════════════════════════════════════════════════════════════
  RG:               $RG
  ACR:              $ACR ($ACR_SERVER)
  ACA env:          $ACA_ENV_NAME
  SQL Server A:     $SQLA
  SQL Server B:     $SQLB
  UAMI sales:       $UAMI_SALES_CLIENT
  UAMI finance:     $UAMI_FIN_CLIENT
  APIM:             $APIM
  Gateway:          $GATEWAY
  Sales App:        $SALES_APP_ID
  Tenant:           $TENANT_ID
═══════════════════════════════════════════════════════════════

EOF

# ────────────────────────────────────────────────────────────
# Step 1 — Build 2 DAB images in ACR (parallel)
# ────────────────────────────────────────────────────────────
echo "═══ Step 1/5 — build images in ACR (parallel, ~30s each) ═══"
az acr build --registry "$ACR" --image sql-mcp-mi:1  \
  --file "$ROOT/dab/mi-multidb/Dockerfile" "$ROOT/dab/mi-multidb/" > /tmp/build-mi.log 2>&1 &
MI_PID=$!
az acr build --registry "$ACR" --image sql-mcp-obo:1 \
  --file "$ROOT/dab/obo/Dockerfile"        "$ROOT/dab/obo/"        > /tmp/build-obo.log 2>&1 &
OBO_PID=$!

wait $MI_PID  && echo "  ✓ sql-mcp-mi:1 built"  || { echo "✗ mi build failed";  tail /tmp/build-mi.log;  exit 1; }
wait $OBO_PID && echo "  ✓ sql-mcp-obo:1 built" || { echo "✗ obo build failed"; tail /tmp/build-obo.log; exit 1; }

# ────────────────────────────────────────────────────────────
# Step 2 — Create or update the 2 Container Apps
# ────────────────────────────────────────────────────────────
echo ""
echo "═══ Step 2/5 — deploy container apps ═══"

deploy_or_update_ca() {
  local name="$1"; local image="$2"; local uamis="$3"; local registry_identity="$4"; shift 4
  local env_vars=("$@")
  if az containerapp show -g "$RG" -n "$name" --query name -o tsv >/dev/null 2>&1; then
    echo "  = $name exists — updating image + env"
    az containerapp update -g "$RG" -n "$name" \
      --image "$image" \
      --set-env-vars "${env_vars[@]}" -o none
  else
    echo "  + creating $name"
    # shellcheck disable=SC2086
    az containerapp create \
      --name "$name" \
      --resource-group "$RG" \
      --environment "$ACA_ENV_ID" \
      --image "$image" \
      --registry-server "$ACR_SERVER" \
      --registry-identity "$registry_identity" \
      --user-assigned $uamis \
      --ingress external --transport auto --target-port 5000 \
      --min-replicas 1 --max-replicas 3 --cpu 1.0 --memory 2.0Gi \
      --env-vars "${env_vars[@]}" -o none
  fi
}

# MI container — 2 UAMIs attached, two base connection strings (Server A + B)
deploy_or_update_ca "sqlmcp-dab-multi" "$ACR_SERVER/sql-mcp-mi:1" "$UAMI_SALES_ID $UAMI_FIN_ID" "$UAMI_SALES_ID" \
  "ASPNETCORE_URLS=http://+:5000" \
  "DAB_AUDIENCE=${SALES_APP_ID}" \
  "DAB_TENANT_ID=${TENANT_ID}" \
  "AZURE_CLIENT_ID=${UAMI_SALES_CLIENT}" \
  "OTEL_SERVICE_NAME=sqlmcp-dab-multi" \
  "APPLICATIONINSIGHTS_CONNECTION_STRING=${APPI_CONN}" \
  "SQL_CONN_SALES=Server=tcp:${SQLA}.database.windows.net,1433;Authentication=Active Directory Managed Identity;User Id=${UAMI_SALES_CLIENT};Encrypt=True" \
  "SQL_CONN_FINANCE=Server=tcp:${SQLB}.database.windows.net,1433;Authentication=Active Directory Managed Identity;User Id=${UAMI_FIN_CLIENT};Encrypt=True"

# OBO container — 1 UAMI (only for ACR pull), connection string has no Authentication= clause
deploy_or_update_ca "sqlmcp-dab-obo" "$ACR_SERVER/sql-mcp-obo:1" "$UAMI_FIN_ID" "$UAMI_FIN_ID" \
  "ASPNETCORE_URLS=http://+:5000" \
  "DAB_AUDIENCE=${SALES_APP_ID}" \
  "DAB_TENANT_ID=${TENANT_ID}" \
  "AZURE_CLIENT_ID=${UAMI_FIN_CLIENT}" \
  "OTEL_SERVICE_NAME=sqlmcp-dab-obo" \
  "APPLICATIONINSIGHTS_CONNECTION_STRING=${APPI_CONN}" \
  "DAB_OBO_CLIENT_ID=${SALES_APP_ID}" \
  "DAB_OBO_TENANT_ID=${TENANT_ID}" \
  "DAB_OBO_CLIENT_SECRET=${DAB_OBO_CLIENT_SECRET}" \
  "SQL_CONN=Server=tcp:${SQLB}.database.windows.net,1433;Database=GLDb;Encrypt=True;"

MULTI_FQDN=$(az containerapp show -g "$RG" -n sqlmcp-dab-multi --query "properties.configuration.ingress.fqdn" -o tsv)
OBO_FQDN=$(az containerapp show   -g "$RG" -n sqlmcp-dab-obo   --query "properties.configuration.ingress.fqdn" -o tsv)
echo "  ✓ sqlmcp-dab-multi  → $MULTI_FQDN"
echo "  ✓ sqlmcp-dab-obo    → $OBO_FQDN"

# ────────────────────────────────────────────────────────────
# Step 3 — APIM backends (named, addressable by MCP APIs)
# ────────────────────────────────────────────────────────────
echo ""
echo "═══ Step 3/5 — APIM backends ═══"
for entry in "mi-multidb-backend|$MULTI_FQDN" "obo-backend|$OBO_FQDN"; do
  IFS='|' read -r BNAME FQDN <<< "$entry"
  az rest --method put \
    --url "$APIM_BASE/backends/$BNAME?api-version=$APIM_API_VER" \
    --body "{\"properties\":{\"url\":\"https://$FQDN\",\"protocol\":\"http\"}}" \
    --query "{name:name,url:properties.url}" -o tsv > /dev/null
  echo "  ✓ backend $BNAME → https://$FQDN"
done

# ────────────────────────────────────────────────────────────
# Step 4 — APIM `type=mcp` APIs + custom well-known PRM API
# ────────────────────────────────────────────────────────────
echo ""
echo "═══ Step 4/5 — APIM type=mcp APIs + custom PRM API ═══"

# OIDC provider so APIM knows what authority validates the JWT (optional but cleaner)
cat > /tmp/oidc.json <<EOF
{
  "properties": {
    "displayName": "Entra ID - Sales App",
    "metadataEndpoint": "https://login.microsoftonline.com/$TENANT_ID/v2.0/.well-known/openid-configuration",
    "clientId": "$SALES_APP_ID"
  }
}
EOF
az rest --method put \
  --url "$APIM_BASE/openidConnectProviders/entra-sales?api-version=$APIM_API_VER" \
  --body @/tmp/oidc.json -o none && echo "  ✓ OIDC provider entra-sales"

# Render the policy template for each API (the file is shared; just text-replace placeholders)
render_policy() {
  local prm_url="$1"; local out="$2"
  sed \
    -e "s|__TENANT_ID__|$TENANT_ID|g" \
    -e "s|__AUDIENCE__|api://$SALES_APP_ID|g" \
    -e "s|__AUDIENCE_GUID__|$SALES_APP_ID|g" \
    -e "s|__PRM_URL__|$prm_url|g" \
    "$ROOT/apim/mcp-policy.xml" > "$out"
}

# Create the 2 MCP APIs
for entry in "mi-multidb-mcp|MI Multi-DB MCP|mi-multidb|mi-multidb-backend" "obo-mcp|OBO MCP|obo|obo-backend"; do
  IFS='|' read -r APINAME DISPLAY APIPATH BEID <<< "$entry"
  PRM_URL="$GATEWAY/well-known/oauth-protected-resource/$APIPATH/mcp"
  cat > /tmp/api.json <<EOF
{
  "properties": {
    "displayName": "$DISPLAY",
    "path": "$APIPATH",
    "protocols": ["https"],
    "type": "mcp",
    "subscriptionRequired": false,
    "backendId": "$BEID",
    "mcpProperties": {
      "transportType": "streamable",
      "endpoints": { "mcp": { "uriTemplate": "/mcp" } }
    }
  }
}
EOF
  az rest --method put --url "$APIM_BASE/apis/$APINAME?api-version=$APIM_API_VER" \
    --body @/tmp/api.json -o none && echo "  ✓ API $APINAME (type=mcp, path=/$APIPATH/mcp)"

  # Apply the JWT policy
  render_policy "$PRM_URL" /tmp/policy.xml
  python3 -c "
import json
xml=open('/tmp/policy.xml').read()
open('/tmp/policy.json','w').write(json.dumps({'properties':{'format':'rawxml','value':xml}}))"
  az rest --method put \
    --url "$APIM_BASE/apis/$APINAME/policies/policy?api-version=$APIM_API_VER" \
    --body @/tmp/policy.json -o none && echo "    ✓ policy applied"
done

# Custom well-known API serving the PRM doc per RFC 9728
echo ""
echo "  ── PRM (well-known) API ──"
az rest --method put \
  --url "$APIM_BASE/apis/well-known?api-version=$APIM_API_VER" \
  --body '{"properties":{"displayName":"OAuth Protected Resource Metadata","path":"well-known","protocols":["https"],"subscriptionRequired":false,"serviceUrl":"https://example.com"}}' \
  -o none && echo "  ✓ well-known API"

for entry in "prm-mi-multidb|/oauth-protected-resource/mi-multidb/mcp|mi-multidb/mcp" "prm-obo|/oauth-protected-resource/obo/mcp|obo/mcp"; do
  IFS='|' read -r OPNAME URLT RES <<< "$entry"
  az rest --method put \
    --url "$APIM_BASE/apis/well-known/operations/$OPNAME?api-version=$APIM_API_VER" \
    --body "{\"properties\":{\"displayName\":\"$OPNAME\",\"method\":\"GET\",\"urlTemplate\":\"$URLT\",\"responses\":[{\"statusCode\":200}]}}" -o none

  PRM_DOC=$(cat <<EOF
{
  "resource": "$GATEWAY/$RES",
  "authorization_servers": ["https://login.microsoftonline.com/$TENANT_ID/v2.0"],
  "scopes_supported": ["api://$SALES_APP_ID/user_impersonation"],
  "bearer_methods_supported": ["header"]
}
EOF
)
  cat > /tmp/prm-policy.xml <<XML
<policies>
  <inbound>
    <base />
    <return-response>
      <set-status code="200" reason="OK" />
      <set-header name="Content-Type" exists-action="override"><value>application/json</value></set-header>
      <set-header name="Cache-Control" exists-action="override"><value>public, max-age=3600</value></set-header>
      <set-body>$PRM_DOC</set-body>
    </return-response>
  </inbound>
  <backend><base /></backend>
  <outbound><base /></outbound>
  <on-error><base /></on-error>
</policies>
XML
  python3 -c "
import json
xml=open('/tmp/prm-policy.xml').read()
open('/tmp/prm-policy.json','w').write(json.dumps({'properties':{'format':'rawxml','value':xml}}))"
  az rest --method put \
    --url "$APIM_BASE/apis/well-known/operations/$OPNAME/policies/policy?api-version=$APIM_API_VER" \
    --body @/tmp/prm-policy.json -o none && echo "  ✓ $OPNAME PRM operation"
done

# ────────────────────────────────────────────────────────────
# Step 5 — Smoke test
# ────────────────────────────────────────────────────────────
echo ""
echo "═══ Step 5/5 — smoke test ═══"
sleep 10
for ep in mi-multidb obo; do
  CODE=$(curl -sS -o /dev/null -w "%{http_code}" -X POST "$GATEWAY/$ep/mcp" \
    -H "Content-Type: application/json" -d '{}' --max-time 15)
  if [ "$CODE" = "401" ]; then
    echo "  ✓ /$ep/mcp returns 401 (expected — no token)"
  else
    echo "  ⚠ /$ep/mcp returned $CODE (expected 401)"
  fi
done

# Check PRM doc is served
for ep in mi-multidb obo; do
  CODE=$(curl -sS -o /dev/null -w "%{http_code}" "$GATEWAY/well-known/oauth-protected-resource/$ep/mcp")
  [ "$CODE" = "200" ] && echo "  ✓ PRM /$ep served (200)" || echo "  ⚠ PRM /$ep returned $CODE"
done

cat <<EOF

═══════════════════════════════════════════════════════════════
 ✓ Containers + APIM configuration complete
═══════════════════════════════════════════════════════════════
  MCP endpoints (require Bearer token):
    $GATEWAY/mi-multidb/mcp
    $GATEWAY/obo/mcp

  PRM endpoints (public):
    $GATEWAY/well-known/oauth-protected-resource/mi-multidb/mcp
    $GATEWAY/well-known/oauth-protected-resource/obo/mcp

Next: ./scripts/test-e2e.sh   (full end-to-end MCP session test)

═══════════════════════════════════════════════════════════════
EOF
