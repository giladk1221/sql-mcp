// Azure API Management — Standard v2 service + Application Insights logger.
//
// This module provisions ONLY the APIM service. The `type=mcp` APIs, backends,
// policies, OIDC providers, and well-known PRM operations are created
// post-deploy by `scripts/deploy-containers.sh`, because they use the
// 2025-09-01-preview API version which Bicep doesn't lint cleanly yet.

param name string
param location string
param tags object
param publisherEmail string
param publisherName string
param appInsightsId string
@secure()
param appInsightsInstrumentationKey string

@description('Optional VNet subnet for APIM outbound VNet integration. Empty = no VNet integration.')
param vnetSubnetResourceId string = ''

var hasVnet = !empty(vnetSubnetResourceId)

resource apim 'Microsoft.ApiManagement/service@2024-06-01-preview' = {
  name: name
  location: location
  tags: tags
  sku: { name: 'StandardV2', capacity: 1 }
  identity: { type: 'SystemAssigned' }
  properties: {
    publisherEmail: publisherEmail
    publisherName: publisherName
    virtualNetworkType: hasVnet ? 'External' : 'None'
    virtualNetworkConfiguration: hasVnet ? {
      subnetResourceId: vnetSubnetResourceId
    } : null
  }
}

resource logger 'Microsoft.ApiManagement/service/loggers@2024-06-01-preview' = {
  parent: apim
  name: 'appi'
  properties: {
    loggerType: 'applicationInsights'
    resourceId: appInsightsId
    credentials: {
      instrumentationKey: appInsightsInstrumentationKey
    }
  }
}

output gatewayUrl  string = apim.properties.gatewayUrl
output principalId string = apim.identity.principalId
output name        string = apim.name
output loggerId    string = logger.id
