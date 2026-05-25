// Key Vault (RBAC mode). Secrets are added by deploy scripts post-create.
param name string
param location string
param tags object
param tenantId string

resource kv 'Microsoft.KeyVault/vaults@2024-04-01-preview' = {
  name: name
  location: location
  tags: tags
  properties: {
    tenantId: tenantId
    sku: { family: 'A', name: 'standard' }
    enableRbacAuthorization: true
    enableSoftDelete: true
    softDeleteRetentionInDays: 7
    publicNetworkAccess: 'Enabled' // demo simplification; tighten for prod
  }
}

output name string = kv.name
output id string = kv.id
