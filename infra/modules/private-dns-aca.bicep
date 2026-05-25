// Private DNS zone for the ACA environment's internal default-domain.
// The ACA env creates names like <app>.<staticPrefix>.<region>.azurecontainerapps.io;
// when internal=true, those names resolve to private IPs that ONLY exist for clients
// inside the linked VNet. APIM (with VNet integration into the same VNet) can then
// resolve and call the apps over the private IP.

param vnetId string
param acaEnvStaticIp string
param acaEnvDefaultDomain string
param tags object

// The zone name is the default-domain of the ACA env. The static prefix is generated
// by ACA at env-creation time; we receive it as 'acaEnvDefaultDomain'.

resource zone 'Microsoft.Network/privateDnsZones@2024-06-01' = {
  name: acaEnvDefaultDomain
  location: 'global'
  tags: tags
}

// Wildcard A record pointing every *.<env-domain> to the ACA env's static IP.
resource wildcardA 'Microsoft.Network/privateDnsZones/A@2024-06-01' = {
  parent: zone
  name: '*'
  properties: {
    ttl: 60
    aRecords: [
      { ipv4Address: acaEnvStaticIp }
    ]
  }
}

// Link the zone to the VNet so private resolution works for anything inside it.
resource link 'Microsoft.Network/privateDnsZones/virtualNetworkLinks@2024-06-01' = {
  parent: zone
  name: 'vnet-link'
  location: 'global'
  properties: {
    virtualNetwork: { id: vnetId }
    registrationEnabled: false
  }
}

output zoneId string = zone.id
output zoneName string = zone.name
