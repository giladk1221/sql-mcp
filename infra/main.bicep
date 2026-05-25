// SQL MCP Server — Laptop-Friendly Demo
// Main Bicep orchestrator.
//
// Demo simplifications (vs. production hardening):
//   - No VNet / Private Endpoints / Private DNS — everything is public-with-firewall.
//   - SQL: public endpoint, firewall = "Allow Azure services" + operator IP.
//   - ACA: external ingress (laptop can reach DAB directly for testing).
//   - APIM: Standard v2 public gateway, no VNet integration.
//   - No Redis: DAB's built-in L1 cache is sufficient for the demo.
//
// Production hardening is documented in docs/HARDENING.md.

targetScope = 'resourceGroup'

@description('Short prefix used for all resource names (3-8 lowercase chars).')
param prefix string = 'sqlmcp'

@description('Deployment location.')
param location string = resourceGroup().location

@description('Tenant ID for Entra auth on DAB.')
param tenantId string = subscription().tenantId

@description('SQL admin Entra group display name (used as administratorLogin).')
param sqlAdminLogin string

@description('Object ID of the Entra group that will be SQL admin.')
param sqlAdminObjectId string

@description('Operator public IPv4 (your laptop) — added to SQL firewalls.')
param clientIp string

@description('Azure SQL SKU.')
param sqlSku string = 'S0'

@description('ACR base name (will be suffixed with uniqueString).')
param acrName string = ''

@description('Tags applied to every resource.')
param tags object = {
  environment: 'demo'
  workload: 'sql-mcp'
  owner: 'field-team'
}

@description('Enable private networking (VNet + internal ACA ingress + APIM VNet integration). Default false = laptop-friendly demo. Set true for production hardening.')
param enablePrivateNetworking bool = false

// -------- naming --------
var uniq = uniqueString(resourceGroup().id)
var names = {
  law:         '${prefix}-law-${uniq}'
  appi:        '${prefix}-appi-${uniq}'
  kv:          '${prefix}kv${take(uniq,8)}'
  uamiSales:   '${prefix}-uami-sales'
  uamiFinance: '${prefix}-uami-finance'
  sqlA:        '${prefix}-sqla-${take(uniq,6)}'
  sqlB:        '${prefix}-sqlb-${take(uniq,6)}'
  acaEnv:      '${prefix}-aca-env'
  apim:        '${prefix}-apim-${take(uniq,6)}'
  vnet:        '${prefix}-vnet'
  acr:         empty(acrName) ? '${prefix}acr${take(uniq,8)}' : acrName
}

// -------- modules --------
module obs 'modules/observability.bicep' = {
  name: 'observability'
  params: {
    lawName: names.law
    appiName: names.appi
    location: location
    tags: tags
  }
}

module kv 'modules/keyvault.bicep' = {
  name: 'keyvault'
  params: {
    name: names.kv
    location: location
    tags: tags
    tenantId: tenantId
  }
}

module identity 'modules/identity.bicep' = {
  name: 'identity'
  params: {
    uamiSalesName:   names.uamiSales
    uamiFinanceName: names.uamiFinance
    location: location
    tags: tags
    keyVaultName: kv.outputs.name
  }
}

module sqlA 'modules/sql.bicep' = {
  name: 'sqlA'
  params: {
    serverName: names.sqlA
    location: location
    tags: tags
    administratorLogin: sqlAdminLogin
    adminObjectId: sqlAdminObjectId
    tenantId: tenantId
    clientIp: clientIp
    databases: [
      { name: 'SalesDb', sku: sqlSku }
      { name: 'OrdersDb', sku: sqlSku }
    ]
  }
}

module sqlB 'modules/sql.bicep' = {
  name: 'sqlB'
  params: {
    serverName: names.sqlB
    location: location
    tags: tags
    administratorLogin: sqlAdminLogin
    adminObjectId: sqlAdminObjectId
    tenantId: tenantId
    clientIp: clientIp
    databases: [
      { name: 'GLDb', sku: sqlSku }
      { name: 'APDb', sku: sqlSku }
    ]
  }
}

module acaEnv 'modules/aca-env.bicep' = {
  name: 'aca-env'
  params: {
    envName: names.acaEnv
    location: location
    tags: tags
    lawCustomerId: obs.outputs.lawCustomerId
    lawSharedKey: obs.outputs.lawSharedKey
    infrastructureSubnetId: enablePrivateNetworking ? network!.outputs.acaSubnetId : ''
  }
}

module network 'modules/network.bicep' = if (enablePrivateNetworking) {
  name: 'network'
  params: {
    location: location
    tags: tags
    vnetName: names.vnet
  }
}

module privateDns 'modules/private-dns-aca.bicep' = if (enablePrivateNetworking) {
  name: 'private-dns-aca'
  params: {
    vnetId: network!.outputs.vnetId
    acaEnvStaticIp: acaEnv.outputs.staticIp
    acaEnvDefaultDomain: acaEnv.outputs.defaultDomain
    tags: tags
  }
}

// -------- ACR (no admin user, AcrPull granted to both UAMIs) --------
module acr 'modules/acr.bicep' = {
  name: 'acr'
  params: {
    name: names.acr
    location: location
    tags: tags
    acrPullPrincipalIds: [
      identity.outputs.uamiSalesPrincipalId
      identity.outputs.uamiFinancePrincipalId
    ]
  }
}

// NOTE: Containers are deployed in a SECOND step via scripts/deploy-containers.sh
// because their images must exist in ACR first. main.bicep stops at the
// infrastructure layer (ACR, SQL, ACA env, APIM, KV, AppI, identity, network).
//
// The companion script:
//   1. Builds the 2 images (sql-mcp-multi + sql-mcp-obo) via `az acr build`
//   2. Creates 2 container apps via `az containerapp create` with external: true
//      (= "Limited to VNet" when env is internal)
//   3. Stores the OBO client secret in Key Vault and references it from the
//      OBO container's env vars.

module apim 'modules/apim.bicep' = {
  name: 'apim'
  params: {
    name: names.apim
    location: location
    tags: tags
    publisherEmail: 'demo@contoso.com'
    publisherName: 'SQL MCP Demo'
    appInsightsId: obs.outputs.appiId
    appInsightsInstrumentationKey: obs.outputs.appiInstrumentationKey
    vnetSubnetResourceId: enablePrivateNetworking ? network!.outputs.apimSubnetId : ''
  }
}

// -------- outputs --------
output apimGatewayUrl   string = apim.outputs.gatewayUrl
output apimName         string = apim.outputs.name
output acaEnvId         string = acaEnv.outputs.id
output acaEnvName       string = acaEnv.outputs.name
output acaEnvDomain     string = acaEnv.outputs.defaultDomain
output acrName          string = acr.outputs.name
output acrLoginServer   string = acr.outputs.loginServer
output sqlServerA       string = sqlA.outputs.serverName
output sqlServerB       string = sqlB.outputs.serverName
output uamiSalesId      string = identity.outputs.uamiSalesId
output uamiSalesClientId string = identity.outputs.uamiSalesClientId
output uamiFinanceId    string = identity.outputs.uamiFinanceId
output uamiFinanceClientId string = identity.outputs.uamiFinanceClientId
output keyVaultName     string = kv.outputs.name
output appInsightsId    string = obs.outputs.appiId
output appInsightsConnectionString string = obs.outputs.appiConnectionString
