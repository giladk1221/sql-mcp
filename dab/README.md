# DAB container sources

Two DAB images, each with a distinct auth pattern. Both ship as separate folders so the runtime config and Dockerfile stay together.

## Pattern 1 — `multi-test/` → image `sql-mcp-multi`

**Purpose:** demonstrates one DAB instance reading from **two SQL servers, four databases** using two Managed Identities.

### Files
| File | Loaded by | Database | Server |
|---|---|---|---|
| `dab-config.json` | DAB at boot (root) | `SalesDb` | A — `sqlmcp-sqla-*` |
| `dab-config.orders.json` | `data-source-files` | `OrdersDb` | A |
| `dab-config.gl.json` | `data-source-files` | `GLDb` | B — `sqlmcp-sqlb-*` |
| `dab-config.ap.json` | `data-source-files` | `APDb` | B |

### Required env vars on the container

| Env var | Format | Example | Consumed by |
|---|---|---|---|
| `SQL_CONN_SALES` | base connection string for Server A (no `Database=`) | `Server=tcp:sqlmcp-sqla-XXX.database.windows.net,1433;Authentication=Active Directory Managed Identity;User Id=<UAMI-sales-clientId>;Encrypt=True` | `dab-config.json`, `dab-config.orders.json` |
| `SQL_CONN_FINANCE` | base connection string for Server B (no `Database=`) | `Server=tcp:sqlmcp-sqlb-XXX.database.windows.net,1433;Authentication=Active Directory Managed Identity;User Id=<UAMI-finance-clientId>;Encrypt=True` | `dab-config.gl.json`, `dab-config.ap.json` |
| `DAB_AUDIENCE` | bare app id (v2 token) | `ba75988c-…` | JWT validation |
| `DAB_TENANT_ID` | Entra tenant id | `f6bf2550-…` | JWT issuer |

The config files append `;Database=<dbname>` after the env var content, so each connection pool ends up targeting one specific DB.

### Why two UAMIs?

`User Id=<clientId>` in each connection string tells DAB *which* attached UAMI to use for that pool:
- `sqlmcp-uami-sales.clientId` → has SQL access (`db_datareader`/`db_datawriter`) on **SalesDb + OrdersDb**
- `sqlmcp-uami-finance.clientId` → has SQL access on **GLDb + APDb**

Both UAMIs are assigned to the container via `--user-assigned` in the deploy script. Without this split, one identity would need permissions across both servers — which is bad scoping.

## Pattern 2 — `finance-obo/` → image `sql-mcp-obo`

**Purpose:** demonstrates **On-Behalf-Of (OBO) token swap** — DAB exchanges the caller's user token for a SQL token that *also represents the user*, so SQL queries execute as the actual user (audit logs show `upn`, RBAC enforced at SQL level).

### Required env vars

| Env var | Format | Notes |
|---|---|---|
| `SQL_CONN` | bare connection string (no `Authentication=` clause) | DAB swaps the token; no MI needed |
| `DAB_AUDIENCE` | bare app id | JWT validation |
| `DAB_TENANT_ID` | tenant id | JWT issuer |
| `DAB_OBO_CLIENT_ID` | client id of the app that does the OBO swap | usually same as `DAB_AUDIENCE` |
| `DAB_OBO_TENANT_ID` | tenant id | |
| `DAB_OBO_CLIENT_SECRET` | secret of the OBO app | required for confidential-client OBO flow |

## Common gotchas

1. **Env var name typos** — DAB silently ignores unresolvable `@env('FOO')` references and the entity just doesn't load. If `describe_entities` returns fewer entities than configured, check the env var names match.
2. **Duplicate `Database=` clauses** — SQL Server uses the LAST one, so a base env var with `Database=X` plus a config that appends `;Database=Y` will connect to Y. It works but is confusing. Keep env vars BASE (no `Database=`).
3. **OBO container without secret** — DAB will start but every tool call returns 500. Set `DAB_OBO_CLIENT_SECRET` from Key Vault if possible.
4. **Cross-UAMI tokens** — managed identity tokens are scoped per UAMI; DAB picks via `User Id=<clientId>`. If you forget `User Id=`, DAB uses the first attached UAMI or `AZURE_CLIENT_ID`, which may not have the right SQL permissions.
