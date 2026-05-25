#!/usr/bin/env bash
# Bootstrap Entra identities for the SQL MCP demo.
#
# What it creates in your tenant:
#   1. Security group `sql-mcp-sql-admins`   (used as SQL servers' Entra admin)
#   2. 5 demo role groups: Sales Readers/Writers/Admins, Finance Analysts/Partners
#   3. App reg `sql-mcp-dab-sales`  (single API audience for BOTH /mi-multidb/mcp and /obo/mcp)
#         - v2 tokens with bare-GUID audience
#         - AzureADandPersonalMicrosoftAccount sign-in audience (supports MSA users)
#         - 5 app roles (sales-reader/writer/admin, finance-analyst/partner)
#         - OAuth2 scope `user_impersonation` (consumed by MCP clients)
#         - Delegated permission `Azure SQL/user_impersonation` (REQUIRED for OBO swap)
#         - Admin consent for that delegated permission
#         - Redirect URIs for VS Code, Foundry, and APIM consent flows
#         - Pre-authorized list: Azure CLI + VS Code (no consent prompts)
#         - Client secret (used by OBO DAB container to perform the swap)
#   4. Group → app role assignments (so the JWT's `roles` claim is populated)
#   5. Current user added to ALL demo groups (so the operator can test every role)
#
# Outputs:
#   - .entra-values             (sourced by other scripts; CONTAINS SECRET - do not commit)
#   - infra/main.parameters.json (updated with audience + SQL admin group + client IP)
#
# Idempotent — re-running detects existing objects and reuses them.

set -euo pipefail
PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PARAMS="$ROOT/infra/main.parameters.json"
ENTRA_FILE="$ROOT/.entra-values"

# Azure SQL Database (the resource the OBO swap targets)
AZURE_SQL_RESOURCE_APP_ID="022907d3-0f1b-48f7-badc-1ba6abab6d66"

# Well-known Microsoft public client app IDs (added to Sales App pre-auth list)
AZ_CLI_APP_ID="04b07795-8ddb-461a-bbee-02f9e1bf7b46"
VSCODE_APP_ID="aebc6443-996d-45c2-90f0-388ff96faa56"

# Redirect URIs needed for MCP-client OAuth flows
SALES_APP_REDIRECT_URIS=(
  "http://127.0.0.1:33418"                                     # VS Code MCP local callback
  "https://vscode.dev/redirect"                                # VS Code dev redirect
  "https://ai.azure.com/oauth/callback"                        # Foundry portal OAuth
  "https://ai.azure.com/ext/oauth/callback"                    # Foundry portal extension callback
  "https://login.microsoftonline.com/common/oauth2/nativeclient"  # CLI/native fallback
)
# NOTE: APIM credential-manager flows (`https://global.consent.azure-apim.net/redirect/<id>-<conn>`)
# are dynamic — added per Foundry MCP connection. Add them manually after creating a connection.

TENANT=$(az account show --query tenantId -o tsv)
SUB=$(az account show --query id -o tsv)
ME=$(az ad signed-in-user show --query id -o tsv)
ME_UPN=$(az ad signed-in-user show --query userPrincipalName -o tsv)

echo "==> Bootstrapping Entra in tenant $TENANT"
echo "    user: $ME_UPN ($ME)"
echo "    sub:  $SUB"
echo

# ────────────────────────────────────────────────────────────
# Helpers
# ────────────────────────────────────────────────────────────
get_or_create_group() {
  local name="$1"
  local gid
  gid=$(az ad group list --display-name "$name" --query "[0].id" -o tsv 2>/dev/null)
  if [ -z "$gid" ] || [ "$gid" = "null" ]; then
    gid=$(az ad group create --display-name "$name" --mail-nickname "${name//[^a-zA-Z0-9-]/-}" --query id -o tsv)
    echo "    + created group '$name' → $gid" >&2
  else
    echo "    = reusing group '$name' → $gid" >&2
  fi
  echo "$gid"
}

add_member_if_absent() {
  local gid="$1"; local member="$2"
  local exists
  exists=$(az ad group member check --group "$gid" --member-id "$member" --query value -o tsv 2>/dev/null || echo false)
  if [ "$exists" != "true" ]; then
    az ad group member add --group "$gid" --member-id "$member" 2>/dev/null && \
      echo "      + added current user" >&2 || echo "      ⚠ failed to add member" >&2
  fi
}

# ────────────────────────────────────────────────────────────
# Step 1 — SQL admin group (becomes Entra admin of SQL servers)
# ────────────────────────────────────────────────────────────
echo "==> [1/9] SQL admin group"
SQL_ADMIN_GROUP_ID=$(get_or_create_group "sql-mcp-sql-admins")
add_member_if_absent "$SQL_ADMIN_GROUP_ID" "$ME"

# ────────────────────────────────────────────────────────────
# Step 2 — Demo role groups + add current user to all
# ────────────────────────────────────────────────────────────
echo "==> [2/9] Demo role groups + user membership"
GROUP_SALES_READERS=$(get_or_create_group "Sales Readers")
GROUP_SALES_WRITERS=$(get_or_create_group "Sales Writers")
GROUP_SALES_ADMINS=$(get_or_create_group "Sales Admins")
GROUP_FINANCE_ANALYSTS=$(get_or_create_group "Finance Analysts")
GROUP_FINANCE_PARTNERS=$(get_or_create_group "Finance Partners")

for g in "$GROUP_SALES_READERS" "$GROUP_SALES_WRITERS" "$GROUP_SALES_ADMINS" "$GROUP_FINANCE_ANALYSTS" "$GROUP_FINANCE_PARTNERS"; do
  add_member_if_absent "$g" "$ME"
done

# ────────────────────────────────────────────────────────────
# Step 3 — Sales App registration (single audience for both MCPs)
# ────────────────────────────────────────────────────────────
echo "==> [3/9] Sales App registration"
SALES_APP_ID=$(az ad app list --display-name "sql-mcp-dab-sales" --query "[0].appId" -o tsv 2>/dev/null)
if [ -z "$SALES_APP_ID" ] || [ "$SALES_APP_ID" = "null" ]; then
  SALES_APP_ID=$(az ad app create \
    --display-name "sql-mcp-dab-sales" \
    --sign-in-audience AzureADandPersonalMicrosoftAccount \
    --query appId -o tsv)
  echo "    + created Sales App → $SALES_APP_ID"
  # Wait for replication
  sleep 5
else
  echo "    = reusing Sales App → $SALES_APP_ID"
fi
SALES_APP_OBJ_ID=$(az ad app show --id "$SALES_APP_ID" --query id -o tsv)

# Ensure SP exists
az ad sp show --id "$SALES_APP_ID" >/dev/null 2>&1 || az ad sp create --id "$SALES_APP_ID" -o none 2>/dev/null || true
SALES_SP_ID=$(az ad sp show --id "$SALES_APP_ID" --query id -o tsv)

# Set identifier URI + v2 tokens + supported-account-types if not already
az ad app update --id "$SALES_APP_ID" \
  --identifier-uris "api://$SALES_APP_ID" \
  --sign-in-audience AzureADandPersonalMicrosoftAccount 2>/dev/null

# v2 tokens (bare-GUID audience). Patch via Graph since az CLI doesn't expose this directly.
az rest --method patch \
  --url "https://graph.microsoft.com/v1.0/applications(appId='$SALES_APP_ID')" \
  --headers "Content-Type=application/json" \
  --body '{"api":{"requestedAccessTokenVersion":2}}' 2>/dev/null
echo "    ✓ Set requestedAccessTokenVersion=2 (bare-GUID audience in v2 tokens)"

# Add the 5 app roles (sales + finance) on this single app
EXISTING_ROLES=$(az ad app show --id "$SALES_APP_ID" --query "appRoles[].value" -o tsv 2>/dev/null)
if ! echo "$EXISTING_ROLES" | grep -q "finance-partner"; then
  ROLE_SR=$(uuidgen | tr 'A-Z' 'a-z')
  ROLE_SW=$(uuidgen | tr 'A-Z' 'a-z')
  ROLE_SA=$(uuidgen | tr 'A-Z' 'a-z')
  ROLE_FA=$(uuidgen | tr 'A-Z' 'a-z')
  ROLE_FP=$(uuidgen | tr 'A-Z' 'a-z')
  cat > /tmp/roles.json <<EOF
[
  {"allowedMemberTypes":["User","Application"],"description":"Read-only access to MCP","displayName":"Sales Reader","isEnabled":true,"value":"sales-reader","id":"$ROLE_SR"},
  {"allowedMemberTypes":["User","Application"],"description":"Read+create+update on Sales entities","displayName":"Sales Writer","isEnabled":true,"value":"sales-writer","id":"$ROLE_SW"},
  {"allowedMemberTypes":["User","Application"],"description":"Full access incl. delete on Sales entities","displayName":"Sales Admin","isEnabled":true,"value":"sales-admin","id":"$ROLE_SA"},
  {"allowedMemberTypes":["User","Application"],"description":"Read-only access to Finance entities","displayName":"Finance Analyst","isEnabled":true,"value":"finance-analyst","id":"$ROLE_FA"},
  {"allowedMemberTypes":["User","Application"],"description":"Read+create+update on Finance entities","displayName":"Finance Partner","isEnabled":true,"value":"finance-partner","id":"$ROLE_FP"}
]
EOF
  az ad app update --id "$SALES_APP_ID" --app-roles @/tmp/roles.json 2>/dev/null
  echo "    + added 5 app roles"
else
  echo "    = app roles already configured"
fi
# Re-read role IDs from the app (whether new or existing)
ROLE_SR=$(az ad app show --id "$SALES_APP_ID" --query "appRoles[?value=='sales-reader'].id | [0]" -o tsv)
ROLE_SW=$(az ad app show --id "$SALES_APP_ID" --query "appRoles[?value=='sales-writer'].id | [0]" -o tsv)
ROLE_SA=$(az ad app show --id "$SALES_APP_ID" --query "appRoles[?value=='sales-admin'].id | [0]" -o tsv)
ROLE_FA=$(az ad app show --id "$SALES_APP_ID" --query "appRoles[?value=='finance-analyst'].id | [0]" -o tsv)
ROLE_FP=$(az ad app show --id "$SALES_APP_ID" --query "appRoles[?value=='finance-partner'].id | [0]" -o tsv)

# user_impersonation OAuth2 scope
EXISTING_SCOPES=$(az ad app show --id "$SALES_APP_ID" --query "api.oauth2PermissionScopes[].value" -o tsv 2>/dev/null)
if ! echo "$EXISTING_SCOPES" | grep -q "user_impersonation"; then
  SCOPE_ID=$(uuidgen | tr 'A-Z' 'a-z')
  cat > /tmp/scope.json <<EOF
{
  "api": {
    "oauth2PermissionScopes": [{
      "id": "$SCOPE_ID",
      "adminConsentDescription": "Allow MCP clients to call the SQL MCP server on behalf of the signed-in user",
      "adminConsentDisplayName": "Access SQL MCP server",
      "userConsentDescription": "Allow this app to access the SQL MCP server on your behalf",
      "userConsentDisplayName": "Access SQL MCP server",
      "value": "user_impersonation",
      "type": "User",
      "isEnabled": true
    }]
  }
}
EOF
  az rest --method patch \
    --url "https://graph.microsoft.com/v1.0/applications(appId='$SALES_APP_ID')" \
    --headers "Content-Type=application/json" \
    --body @/tmp/scope.json
  echo "    + added user_impersonation OAuth2 scope"
else
  echo "    = user_impersonation scope already configured"
fi
SCOPE_ID=$(az ad app show --id "$SALES_APP_ID" --query "api.oauth2PermissionScopes[?value=='user_impersonation'].id | [0]" -o tsv)

# ────────────────────────────────────────────────────────────
# Step 4 — Required API Permissions: Azure SQL/user_impersonation
# Required for the OBO container to swap user tokens for SQL tokens.
# ────────────────────────────────────────────────────────────
echo "==> [4/9] Required API permissions (Azure SQL for OBO swap)"
SQL_USER_IMPERSONATION_ID=$(az ad sp show --id "$AZURE_SQL_RESOURCE_APP_ID" --query "oauth2PermissionScopes[?value=='user_impersonation'].id | [0]" -o tsv)
cat > /tmp/rra.json <<EOF
{
  "requiredResourceAccess": [
    {
      "resourceAppId": "$AZURE_SQL_RESOURCE_APP_ID",
      "resourceAccess": [
        { "id": "$SQL_USER_IMPERSONATION_ID", "type": "Scope" }
      ]
    }
  ]
}
EOF
az rest --method patch \
  --url "https://graph.microsoft.com/v1.0/applications(appId='$SALES_APP_ID')" \
  --headers "Content-Type=application/json" \
  --body @/tmp/rra.json
echo "    + requested Azure SQL/user_impersonation delegated permission"

# Grant admin consent for that permission
AZURE_SQL_SP_ID=$(az ad sp show --id "$AZURE_SQL_RESOURCE_APP_ID" --query id -o tsv)
EXISTING_GRANT=$(az rest --method get \
  --url "https://graph.microsoft.com/v1.0/servicePrincipals/$SALES_SP_ID/oauth2PermissionGrants" \
  --query "value[?resourceId=='$AZURE_SQL_SP_ID'].id | [0]" -o tsv 2>/dev/null)
if [ -z "$EXISTING_GRANT" ] || [ "$EXISTING_GRANT" = "null" ]; then
  cat > /tmp/grant.json <<EOF
{
  "clientId": "$SALES_SP_ID",
  "consentType": "AllPrincipals",
  "resourceId": "$AZURE_SQL_SP_ID",
  "scope": "user_impersonation"
}
EOF
  az rest --method post \
    --url "https://graph.microsoft.com/v1.0/oauth2PermissionGrants" \
    --headers "Content-Type=application/json" \
    --body @/tmp/grant.json 2>&1 | grep -E "(id|error)" | head -2
  echo "    + admin-consented Azure SQL/user_impersonation"
else
  echo "    = Azure SQL/user_impersonation already consented"
fi

# ────────────────────────────────────────────────────────────
# Step 5 — Redirect URIs (Web platform) for MCP-client OAuth flows
# ────────────────────────────────────────────────────────────
echo "==> [5/9] Redirect URIs (VS Code + Foundry + APIM consent)"
EXISTING_URIS=$(az ad app show --id "$SALES_APP_ID" --query "web.redirectUris" -o json 2>/dev/null || echo "[]")
python3 -c "
import json, sys
cur = json.loads('''$EXISTING_URIS''')
add = $(printf '%s\n' "${SALES_APP_REDIRECT_URIS[@]}" | python3 -c 'import sys, json; print(json.dumps([l.strip() for l in sys.stdin if l.strip()]))')
for u in add:
    if u not in cur: cur.append(u)
print(json.dumps({'web': {'redirectUris': cur}}))
" > /tmp/redirects.json
az rest --method patch \
  --url "https://graph.microsoft.com/v1.0/applications(appId='$SALES_APP_ID')" \
  --headers "Content-Type=application/json" \
  --body @/tmp/redirects.json 2>/dev/null
echo "    + redirect URIs set (VS Code, Foundry, native client fallback)"

# ────────────────────────────────────────────────────────────
# Step 6 — Pre-authorize well-known MCP clients (no consent prompt)
# ────────────────────────────────────────────────────────────
echo "==> [6/9] Pre-authorize MCP clients (Azure CLI + VS Code)"
cat > /tmp/preauth.json <<EOF
{
  "api": {
    "preAuthorizedApplications": [
      { "appId": "$AZ_CLI_APP_ID", "delegatedPermissionIds": ["$SCOPE_ID"] },
      { "appId": "$VSCODE_APP_ID", "delegatedPermissionIds": ["$SCOPE_ID"] }
    ]
  }
}
EOF
az rest --method patch \
  --url "https://graph.microsoft.com/v1.0/applications(appId='$SALES_APP_ID')" \
  --headers "Content-Type=application/json" \
  --body @/tmp/preauth.json 2>/dev/null
echo "    + Azure CLI + VS Code pre-authorized for user_impersonation"

# ────────────────────────────────────────────────────────────
# Step 7 — Group → app role assignments (populates JWT 'roles' claim)
# ────────────────────────────────────────────────────────────
echo "==> [7/9] Assigning groups to app roles"
assign_group_role() {
  local groupId="$1"; local roleId="$2"; local label="$3"
  local existing
  existing=$(az rest --method GET \
    --uri "https://graph.microsoft.com/v1.0/groups/$groupId/appRoleAssignments" \
    --query "value[?resourceId=='$SALES_SP_ID' && appRoleId=='$roleId'].id | [0]" -o tsv 2>/dev/null || true)
  if [ -z "$existing" ] || [ "$existing" = "None" ]; then
    az rest --method POST \
      --uri "https://graph.microsoft.com/v1.0/groups/$groupId/appRoleAssignments" \
      --body "{\"principalId\":\"$groupId\",\"resourceId\":\"$SALES_SP_ID\",\"appRoleId\":\"$roleId\"}" \
      --headers "Content-Type=application/json" -o none 2>/dev/null && \
      echo "    + $label" || echo "    ⚠ failed: $label"
  else
    echo "    = $label (already assigned)"
  fi
}
assign_group_role "$GROUP_SALES_READERS"    "$ROLE_SR" "Sales Readers → sales-reader"
assign_group_role "$GROUP_SALES_WRITERS"    "$ROLE_SW" "Sales Writers → sales-writer"
assign_group_role "$GROUP_SALES_ADMINS"     "$ROLE_SA" "Sales Admins → sales-admin"
assign_group_role "$GROUP_FINANCE_ANALYSTS" "$ROLE_FA" "Finance Analysts → finance-analyst"
assign_group_role "$GROUP_FINANCE_PARTNERS" "$ROLE_FP" "Finance Partners → finance-partner"

# Also assign sales-reader directly to the Sales SP itself so client-credentials
# tokens (used by test-e2e.sh and CI) include the 'roles' claim that APIM requires.
SALES_SP_EXISTING_ROLE=$(az rest --method GET \
  --uri "https://graph.microsoft.com/v1.0/servicePrincipals/$SALES_SP_ID/appRoleAssignments" \
  --query "value[?resourceId=='$SALES_SP_ID' && appRoleId=='$ROLE_SR'].id | [0]" -o tsv 2>/dev/null || true)
if [ -z "$SALES_SP_EXISTING_ROLE" ] || [ "$SALES_SP_EXISTING_ROLE" = "None" ]; then
  az rest --method POST \
    --uri "https://graph.microsoft.com/v1.0/servicePrincipals/$SALES_SP_ID/appRoleAssignments" \
    --body "{\"principalId\":\"$SALES_SP_ID\",\"resourceId\":\"$SALES_SP_ID\",\"appRoleId\":\"$ROLE_SR\"}" \
    --headers "Content-Type=application/json" -o none 2>/dev/null && \
    echo "    + Sales SP → sales-reader (so client-credentials test tokens carry the roles claim)"
fi

# Emit groups claim too
az ad app update --id "$SALES_APP_ID" --set "groupMembershipClaims=SecurityGroup" 2>/dev/null
# Require app-role assignment (only group members get a token)
az ad sp update --id "$SALES_SP_ID" --set "appRoleAssignmentRequired=true" 2>/dev/null

# ────────────────────────────────────────────────────────────
# Step 8 — Generate client secret (OBO container needs it)
# ────────────────────────────────────────────────────────────
echo "==> [8/9] Generating client secret (used by OBO DAB for token swap)"
# Always create a fresh secret (idempotent runs will rotate)
SECRET_RESULT=$(az ad app credential reset --id "$SALES_APP_ID" --display-name "dab-obo" --years 1 --query "password" -o tsv --only-show-errors 2>/dev/null)
if [[ -n "$SECRET_RESULT" && "$SECRET_RESULT" != ERROR* && "$SECRET_RESULT" != WARNING* ]]; then
  CLIENT_SECRET="$SECRET_RESULT"
  echo "    + generated new client secret (1-year expiry)"
else
  echo "    ⚠ couldn't generate secret: $SECRET_RESULT"
  CLIENT_SECRET=""
fi

# ────────────────────────────────────────────────────────────
# Step 9 — Write .entra-values + update main.parameters.json
# ────────────────────────────────────────────────────────────
echo "==> [9/9] Writing .entra-values and updating main.parameters.json"
MYIP=$(curl -fsS https://api.ipify.org)

[ -f "$ENTRA_FILE" ] && cp "$ENTRA_FILE" "$ENTRA_FILE.backup-$(date +%Y%m%d-%H%M%S)"
[ -f "$PARAMS" ]     && cp "$PARAMS"     "$PARAMS.backup-$(date +%Y%m%d-%H%M%S)"

cat > "$ENTRA_FILE" <<EOF
# Generated by scripts/bootstrap-entra.sh on $(date)
# Tenant: $TENANT
# Sub:    $SUB
#
# SECRET FILE — DO NOT COMMIT (.gitignore covers it)

# Tenant & subscription
TENANT_ID=$TENANT
SUB_ID=$SUB
CLIENT_IP=$MYIP

# Sales App (single audience for both MCPs)
SALES_APP_ID=$SALES_APP_ID
SALES_API_AUDIENCE=api://$SALES_APP_ID
SALES_API_SCOPE_ID=$SCOPE_ID
DAB_OBO_CLIENT_SECRET=$CLIENT_SECRET

# Entra security groups
SQL_ADMIN_GROUP_ID=$SQL_ADMIN_GROUP_ID
GROUP_SALES_READERS=$GROUP_SALES_READERS
GROUP_SALES_WRITERS=$GROUP_SALES_WRITERS
GROUP_SALES_ADMINS=$GROUP_SALES_ADMINS
GROUP_FINANCE_ANALYSTS=$GROUP_FINANCE_ANALYSTS
GROUP_FINANCE_PARTNERS=$GROUP_FINANCE_PARTNERS

# App role IDs (for reference / manual assignments)
ROLE_SALES_READER=$ROLE_SR
ROLE_SALES_WRITER=$ROLE_SW
ROLE_SALES_ADMIN=$ROLE_SA
ROLE_FINANCE_ANALYST=$ROLE_FA
ROLE_FINANCE_PARTNER=$ROLE_FP
EOF
chmod 600 "$ENTRA_FILE"

# Update Bicep parameters: SQL admin group + client IP
jq --arg gid "$SQL_ADMIN_GROUP_ID" \
   --arg ip  "$MYIP" \
   '.parameters.sqlAdminObjectId.value = $gid
    | .parameters.clientIp.value = $ip' \
   "$PARAMS" > "$PARAMS.tmp" && mv "$PARAMS.tmp" "$PARAMS"

echo
echo "═════════════════════════════════════════════════════════════════════════"
echo " ✓ Entra bootstrap complete"
echo "═════════════════════════════════════════════════════════════════════════"
echo "  Sales App:        $SALES_APP_ID  (api://$SALES_APP_ID)"
echo "  SQL admin group:  $SQL_ADMIN_GROUP_ID"
echo "  Client IP:        $MYIP"
echo "  Secret file:      $ENTRA_FILE  (chmod 600)"
echo "  Bicep params:     $PARAMS"
echo
echo "Next step: ./scripts/deploy.sh"
echo
echo "ℹ When you add a Foundry MCP connection later, Foundry returns a redirect URL"
echo "  like  https://global.consent.azure-apim.net/redirect/<id>-<connectionName>"
echo "  You must add that URL to the Sales App's web.redirectUris before the"
echo "  Foundry OAuth flow can complete."
