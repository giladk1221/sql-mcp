#!/usr/bin/env bash
# Seeds the 4 databases on the two SQL servers and grants the UAMIs the
# correct least-privilege roles in each DB they need.
#
# Assumes:
#   - ./scripts/deploy.sh already ran (`.last-outputs.json` has sqlServerA/B)
#   - Your client IP was added to the SQL firewall during deploy (this script
#     re-adds it in case it changed)
#   - sqlcmd (go-sqlcmd or classic) is installed
#   - You are signed in via az login (sqlcmd -G uses your Entra token)
#
# Idempotent.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/.last-outputs.json"
[ -f "$OUT" ] || { echo "ERROR: Run scripts/deploy.sh first ($OUT missing)"; exit 1; }
: "${RG:?Set RG env var (e.g., export RG=rg-sqlmcp-demo)}"

SQLA=$(jq -r '.sqlServerA.value' "$OUT")
SQLB=$(jq -r '.sqlServerB.value' "$OUT")
[ -n "$SQLA" ] && [ -n "$SQLB" ] || { echo "ERROR: sqlServerA/B missing in $OUT"; exit 1; }

command -v sqlcmd >/dev/null || { echo "ERROR: install go-sqlcmd: brew install go-sqlcmd"; exit 1; }

echo "==> Adding your current IP to SQL firewall (in case it changed since deploy)"
MYIP=$(curl -fsS https://api.ipify.org)
for s in "$SQLA" "$SQLB"; do
  az sql server firewall-rule create -g "$RG" -s "$s" \
    -n "client-$(date +%s)" --start-ip-address "$MYIP" --end-ip-address "$MYIP" \
    -o none 2>/dev/null || true
done
echo "    client IP: $MYIP"

run_sql() {
  local server="$1" db="$2" file="$3"
  echo "  -> $server / $db  ←  $(basename "$file")"
  sqlcmd -S "${server}.database.windows.net" -d "$db" -G -i "$file" -b
}

echo ""
echo "==> [1/3] Create schemas"
run_sql "$SQLA" "SalesDb"  "$ROOT/sql/schema-SalesDb.sql"
run_sql "$SQLA" "OrdersDb" "$ROOT/sql/schema-OrdersDb.sql"
run_sql "$SQLB" "GLDb"     "$ROOT/sql/schema-GLDb.sql"
run_sql "$SQLB" "APDb"     "$ROOT/sql/schema-APDb.sql"

echo ""
echo "==> [2/3] Seed data"
run_sql "$SQLA" "SalesDb"  "$ROOT/sql/seed-SalesDb.sql"
run_sql "$SQLA" "OrdersDb" "$ROOT/sql/seed-OrdersDb.sql"
run_sql "$SQLB" "GLDb"     "$ROOT/sql/seed-GLDb.sql"
run_sql "$SQLB" "APDb"     "$ROOT/sql/seed-APDb.sql"

echo ""
echo "==> [3/3] Grant UAMIs in each DB they read/write"
run_sql "$SQLA" "SalesDb"  "$ROOT/sql/grant-uami-SalesDb.sql"
run_sql "$SQLA" "OrdersDb" "$ROOT/sql/grant-uami-OrdersDb.sql"
run_sql "$SQLB" "GLDb"     "$ROOT/sql/grant-uami-GLDb.sql"
run_sql "$SQLB" "APDb"     "$ROOT/sql/grant-uami-APDb.sql"

echo ""
echo "════════════════════════════════════════════════════════════════"
echo " ✓ SQL seeded — 4 databases, schemas + sample data + UAMI grants"
echo "════════════════════════════════════════════════════════════════"
echo "Next: RG=$RG ./scripts/deploy-containers.sh"
