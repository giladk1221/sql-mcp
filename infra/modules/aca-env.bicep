// Azure Container Apps environment.
// - Demo mode (default): no VNet integration, apps can have external ingress.
// - Private mode: pass infrastructureSubnetId. Env becomes internal-only — all
//   apps in this env will get a private IP that resolves only inside the linked VNet.

param envName string
param location string
param tags object
param lawCustomerId string
@secure()
param lawSharedKey string

@description('VNet subnet ID for ACA infrastructure (delegation: Microsoft.App/environments). Empty = no VNet integration (laptop demo).')
param infrastructureSubnetId string = ''

var hasVnet = !empty(infrastructureSubnetId)

resource env 'Microsoft.App/managedEnvironments@2024-10-02-preview' = {
  name: envName
  location: location
  tags: tags
  properties: {
    appLogsConfiguration: {
      destination: 'log-analytics'
      logAnalyticsConfiguration: {
        customerId: lawCustomerId
        sharedKey: lawSharedKey
      }
    }
    zoneRedundant: false
    workloadProfiles: [
      {
        name: 'Consumption'
        workloadProfileType: 'Consumption'
      }
    ]
    // When infrastructureSubnetId is supplied, the env is wired into the VNet and
    // becomes internal-only. All ingress FQDNs resolve to a private IP from the VNet.
    vnetConfiguration: hasVnet ? {
      infrastructureSubnetId: infrastructureSubnetId
      internal: true
    } : null
  }
}

output id string = env.id
output name string = env.name
output defaultDomain string = env.properties.defaultDomain
output staticIp string = hasVnet ? env.properties.staticIp : ''
