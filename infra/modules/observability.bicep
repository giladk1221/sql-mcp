// Log Analytics + Application Insights
param lawName string
param appiName string
param location string
param tags object

resource law 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: lawName
  location: location
  tags: tags
  properties: {
    sku: { name: 'PerGB2018' }
    retentionInDays: 30
  }
}

resource appi 'Microsoft.Insights/components@2020-02-02' = {
  name: appiName
  location: location
  tags: tags
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: law.id
    IngestionMode: 'LogAnalytics'
  }
}

output lawId string = law.id
output lawCustomerId string = law.properties.customerId
output lawSharedKey string = law.listKeys().primarySharedKey
output appiId string = appi.id
output appiInstrumentationKey string = appi.properties.InstrumentationKey
output appiConnectionString string = appi.properties.ConnectionString
