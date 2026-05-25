// SQL — Demo mode: PUBLIC endpoint with firewall.
// Allows: Azure services (so ACA + APIM can reach) and one client IP for sqlcmd.
// Entra-only auth still enforced.
//
// For prod hardening, see docs/HARDENING.md (PE + publicNetworkAccess=Disabled).

param serverName string
param location string
param tags object
param administratorLogin string
param adminObjectId string
param tenantId string
param databases array
@description('Public IPv4 of the operator running seed scripts.')
param clientIp string

resource server 'Microsoft.Sql/servers@2023-08-01-preview' = {
  name: serverName
  location: location
  tags: tags
  properties: {
    version: '12.0'
    publicNetworkAccess: 'Enabled'
    minimalTlsVersion: '1.2'
    administrators: {
      administratorType: 'ActiveDirectory'
      principalType: 'Group'
      login: administratorLogin
      sid: adminObjectId
      tenantId: tenantId
      azureADOnlyAuthentication: true
    }
  }
}

resource dbs 'Microsoft.Sql/servers/databases@2023-08-01-preview' = [for db in databases: {
  parent: server
  name: db.name
  location: location
  tags: tags
  sku: { name: db.sku, tier: 'Standard' }
  properties: {
    collation: 'SQL_Latin1_General_CP1_CI_AS'
    zoneRedundant: false
  }
}]

// Allow Azure services (covers ACA outbound + APIM outbound)
resource allowAzure 'Microsoft.Sql/servers/firewallRules@2023-08-01-preview' = {
  parent: server
  name: 'AllowAllAzureIps'
  properties: {
    startIpAddress: '0.0.0.0'
    endIpAddress: '0.0.0.0'
  }
}

// Operator IP (for sqlcmd from laptop)
resource allowClient 'Microsoft.Sql/servers/firewallRules@2023-08-01-preview' = if (!empty(clientIp)) {
  parent: server
  name: 'AllowOperator'
  properties: {
    startIpAddress: clientIp
    endIpAddress: clientIp
  }
}

output serverName string = server.name
output serverId string = server.id
