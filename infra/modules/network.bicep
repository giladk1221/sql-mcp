// Network module — VNet with subnets for ACA infrastructure and APIM outbound VNet
// integration, plus the Private DNS zone for the ACA environment's internal domain.
//
// Subnet sizing rationale:
//   apim-out  /27  → minimum supported for APIM v2 outbound VNet integration
//   aca-infra /23  → required by ACA workload-profile environments (Consumption-only
//                   could fit in /27, but /23 leaves room to add Dedicated profiles
//                   later without re-laying-out the VNet)

param location string
param tags object
param vnetName string
param addressSpace string = '10.20.0.0/16'

// APIM Std v2 with VNet integration REQUIRES an NSG on its subnet, even
// though the default rules are sufficient. We attach a minimal NSG.
resource apimNsg 'Microsoft.Network/networkSecurityGroups@2024-01-01' = {
  name: '${vnetName}-apim-nsg'
  location: location
  tags: tags
  properties: {
    // Minimum recommended rules per https://aka.ms/apimvnet for Standard v2.
    securityRules: [
      {
        name: 'AllowAPIMManagement'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '3443'
          sourceAddressPrefix: 'ApiManagement'
          destinationAddressPrefix: 'VirtualNetwork'
        }
      }
      {
        name: 'AllowAzureLoadBalancer'
        properties: {
          priority: 110
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '6390'
          sourceAddressPrefix: 'AzureLoadBalancer'
          destinationAddressPrefix: 'VirtualNetwork'
        }
      }
    ]
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2024-01-01' = {
  name: vnetName
  location: location
  tags: tags
  properties: {
    addressSpace: { addressPrefixes: [ addressSpace ] }
    subnets: [
      {
        name: 'apim-out'
        properties: {
          addressPrefix: '10.20.0.0/27'
          // APIM Standard v2 outbound VNet integration requires this delegation.
          delegations: [
            {
              name: 'apim-delegation'
              properties: { serviceName: 'Microsoft.Web/serverFarms' }
            }
          ]
          serviceEndpoints: []
          networkSecurityGroup: { id: apimNsg.id }
        }
      }
      {
        name: 'aca-infra'
        properties: {
          addressPrefix: '10.20.2.0/23'
          // ACA workload-profile envs require this delegation. The /23 is mandatory
          // for workload-profile environments per Microsoft docs.
          delegations: [
            {
              name: 'aca-delegation'
              properties: { serviceName: 'Microsoft.App/environments' }
            }
          ]
        }
      }
      {
        name: 'pe-subnet'
        properties: {
          // Reserved for Private Endpoints (SQL, ACR, KV) when you add them later.
          addressPrefix: '10.20.4.0/27'
          privateEndpointNetworkPolicies: 'Disabled'
        }
      }
    ]
  }
}

output vnetId string = vnet.id
output apimSubnetId string = '${vnet.id}/subnets/apim-out'
output acaSubnetId string = '${vnet.id}/subnets/aca-infra'
output peSubnetId string = '${vnet.id}/subnets/pe-subnet'
