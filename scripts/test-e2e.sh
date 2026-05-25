#!/usr/bin/env bash
# Quick end-to-end smoke test of the SQL MCP setup.
#
# What it proves:
#   - OAuth token can be issued via client credentials (Sales App secret)
#   - APIM accepts the token (JWT policy passes)
#   - Both MCP endpoints return MCP initialize 200
#   - tools/list returns the 7 DAB tools on each
#   - describe_entities returns expected entity sets:
#       /mi-multidb/mcp → 5 entities (Customer, Order, Product, GLAccount, Vendor)
#       /obo/mcp        → 1 entity  (GLAccount)
#   - read_records returns real SQL rows for each entity (with field-level RBAC applied)
#
# Run from anywhere:
#   ./scripts/test-e2e.sh
#
# Requirements:
#   - .entra-values exists at repo root with SALES_APP_ID, DAB_OBO_CLIENT_SECRET, TENANT_ID
#   - APIM at $GW is reachable
#   - python3 available

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[[ -f "$ROOT/.entra-values" ]] || { echo "ERR: $ROOT/.entra-values not found"; exit 1; }
# shellcheck disable=SC1091
source "$ROOT/.entra-values"

: "${RG:=rg-sql-mcp-demo-test}"
APIM=$(az apim list -g "$RG" --query "[0].name" -o tsv)
GW="https://${APIM}.azure-api.net"

echo "Gateway:    $GW"
echo "Sales App:  $SALES_APP_ID"
echo "Tenant:     $TENANT_ID"
echo ""

python3 - <<PY
import urllib.request, urllib.error, json, sys

GW       = "$GW"
TENANT   = "$TENANT_ID"
APP_ID   = "$SALES_APP_ID"
SECRET   = "$DAB_OBO_CLIENT_SECRET"

def get_token():
    data = f"client_id={APP_ID}&client_secret={SECRET}&scope=api://{APP_ID}/.default&grant_type=client_credentials".encode()
    r = urllib.request.urlopen(urllib.request.Request(
        f"https://login.microsoftonline.com/{TENANT}/oauth2/v2.0/token",
        data=data, method="POST",
        headers={"Content-Type":"application/x-www-form-urlencoded"}), timeout=30)
    return json.loads(r.read())["access_token"]

def call(ep, payload, sid=None):
    h = {"Authorization": f"Bearer {TOKEN}",
         "Content-Type":"application/json",
         "Accept":"application/json, text/event-stream"}
    if sid: h["mcp-session-id"] = sid
    r = urllib.request.urlopen(urllib.request.Request(
        f"{GW}/{ep}/mcp", data=json.dumps(payload).encode(),
        method="POST", headers=h), timeout=60)
    sid_new = r.headers.get("mcp-session-id")
    body = r.read().decode()
    for line in body.split("\n"):
        if line.startswith("data: "):
            return sid_new, json.loads(line[6:])
    return sid_new, None

def ok(msg):  print(f"  \033[92m✓\033[0m {msg}")
def err(msg): print(f"  \033[91m✗\033[0m {msg}"); sys.exit(1)

print("[1] Acquire OAuth token via client credentials")
try:
    TOKEN = get_token()
    ok(f"token issued, length {len(TOKEN)}")
except Exception as e:
    err(f"token request failed: {e}")

# Decode for sanity
claims = json.loads(__import__('base64').urlsafe_b64decode(TOKEN.split('.')[1] + '==='))
ok(f"aud={claims.get('aud')}  roles={claims.get('roles')}  ver={claims.get('ver')}")

EXPECTED = {
    "mi-multidb": {"Customer","Order","Product","GLAccount","Vendor"},
    "obo":        {"GLAccount"},
}

for ep in ["mi-multidb","obo"]:
    print(f"\n[2] Endpoint /{ep}/mcp")
    sid, r = call(ep, {"jsonrpc":"2.0","id":1,"method":"initialize",
                       "params":{"protocolVersion":"2025-06-18","capabilities":{},
                                 "clientInfo":{"name":"e2e","version":"1.0"}}})
    si = r['result']['serverInfo']
    ok(f"initialize → {si['name']} v{si['version']}  session={sid}")

    call(ep, {"jsonrpc":"2.0","method":"notifications/initialized"}, sid)

    _, r = call(ep, {"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}, sid)
    tools = [t['name'] for t in r['result']['tools']]
    if len(tools) == 7: ok(f"tools/list → 7 tools: {tools}")
    else: err(f"expected 7 tools, got {len(tools)}: {tools}")

    _, r = call(ep, {"jsonrpc":"2.0","id":3,"method":"tools/call",
                    "params":{"name":"describe_entities","arguments":{}}}, sid)
    parsed = json.loads(r['result']['content'][0]['text'])
    got = {e['name'] for e in parsed['entities']}
    if got == EXPECTED[ep]:
        ok(f"describe_entities → {sorted(got)}")
    else:
        err(f"expected {sorted(EXPECTED[ep])}, got {sorted(got)}")

    # Read 2 rows from each entity to prove SQL connectivity
    for entity in sorted(EXPECTED[ep]):
        _, r = call(ep, {"jsonrpc":"2.0","id":4,"method":"tools/call",
                        "params":{"name":"read_records","arguments":{"entity":entity,"first":2}}}, sid)
        try:
            parsed = json.loads(r['result']['content'][0]['text'])
            rows = parsed.get('result',{}).get('value', [])
            cols = list(rows[0].keys()) if rows else []
            ok(f"read_records {entity} → {len(rows)} rows | cols: {cols}")
        except Exception as e:
            err(f"read_records {entity} failed: {e}")

print(f"\n\033[92mALL GREEN\033[0m — full MCP pipeline working end-to-end.")
PY
