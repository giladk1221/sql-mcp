// Two User-Assigned Managed Identities (Sales, Finance) + KV Secrets User RBAC.
param uamiSalesName string
param uamiFinanceName string
param location string
param tags object
param keyVaultName string

resource uamiSales 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: uamiSalesName
  location: location
  tags: tags
}

resource uamiFinance 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: uamiFinanceName
  location: location
  tags: tags
}

// Reference existing KV created in another module
resource kv 'Microsoft.KeyVault/vaults@2024-04-01-preview' existing = {
  name: keyVaultName
}

// Grant Key Vault Secrets User to each UAMI (so DAB can read secrets via @env)
var kvSecretsUserRole = '4633458b-17de-408a-b874-0445c86b69e6'

resource roleSales 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: kv
  name: guid(kv.id, uamiSales.id, kvSecretsUserRole)
  properties: {
    principalId: uamiSales.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', kvSecretsUserRole)
  }
}

resource roleFinance 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: kv
  name: guid(kv.id, uamiFinance.id, kvSecretsUserRole)
  properties: {
    principalId: uamiFinance.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', kvSecretsUserRole)
  }
}

output uamiSalesId string = uamiSales.id
output uamiSalesPrincipalId string = uamiSales.properties.principalId
output uamiSalesClientId string = uamiSales.properties.clientId

output uamiFinanceId string = uamiFinance.id
output uamiFinancePrincipalId string = uamiFinance.properties.principalId
output uamiFinanceClientId string = uamiFinance.properties.clientId
