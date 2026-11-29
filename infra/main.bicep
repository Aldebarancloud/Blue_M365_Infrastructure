targetScope = 'resourceGroup'

@description('Azure region for the lab; supplied by the deployment script.')
param location string = resourceGroup().location
@minLength(2)
@maxLength(12)
param prefix string
param adminUsername string
@secure()
param dcAdminPassword string
@secure()
param syncAdminPassword string
@secure()
param exchangeAdminPassword string
param dcIp string = '10.42.0.10'
@description('Keep false during initial VM bootstrap; switch to true after AD DS promotion.')
param domainDnsReady bool = false
@description('Publish SMTP/HTTPS only after Exchange is patched and has a public CA certificate.')
param exchangeIngressEnabled bool = false
param connectIp string = '10.42.0.20'
param exchangeIp string = '10.42.0.30'
@description('Exchange Mailbox size: 128 GiB RAM recommended by Microsoft.')
param exchangeVmSize string = 'Standard_E16ds_v5'

var servers = [
  { name: 'DC01', ip: dcIp, size: 'Standard_D2s_v5', osGiB: 128, password: dcAdminPassword }
  { name: 'SYNC01', ip: connectIp, size: 'Standard_D2s_v5', osGiB: 128, password: syncAdminPassword }
  { name: 'EXCH01', ip: exchangeIp, size: exchangeVmSize, osGiB: 256, password: exchangeAdminPassword }
]

resource nsg 'Microsoft.Network/networkSecurityGroups@2023-11-01' = {
  name: '${prefix}-private-nsg'
  location: location
  properties: {
    securityRules: concat([
      {
        name: 'Allow-Bastion-RDP'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '3389'
          sourceAddressPrefix: '10.42.255.0/26'
          destinationAddressPrefix: '*'
        }
      }
    ], exchangeIngressEnabled ? [
      {
        name: 'Allow-Internet-SMTP'
        properties: {
          priority: 110
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '25'
          sourceAddressPrefix: 'Internet'
          destinationAddressPrefix: '*'
        }
      }
      {
        name: 'Allow-Internet-HTTPS'
        properties: {
          priority: 120
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '443'
          sourceAddressPrefix: 'Internet'
          destinationAddressPrefix: '*'
        }
      }
    ] : [], [
      {
        name: 'Deny-Internet-Inbound'
        properties: {
          priority: 200
          direction: 'Inbound'
          access: 'Deny'
          protocol: '*'
          sourcePortRange: '*'
          destinationPortRange: '*'
          sourceAddressPrefix: 'Internet'
          destinationAddressPrefix: '*'
        }
      }
    ])
  }
}

resource natPip 'Microsoft.Network/publicIPAddresses@2023-11-01' = {
  name: '${prefix}-nat-pip'
  location: location
  sku: { name: 'Standard' }
  properties: { publicIPAllocationMethod: 'Static' }
}

resource nat 'Microsoft.Network/natGateways@2023-11-01' = {
  name: '${prefix}-nat'
  location: location
  sku: { name: 'Standard' }
  properties: {
    idleTimeoutInMinutes: 10
    publicIpAddresses: [{ id: natPip.id }]
  }
}

resource vnet 'Microsoft.Network/virtualNetworks@2023-11-01' = {
  name: '${prefix}-vnet'
  location: location
  properties: {
    addressSpace: { addressPrefixes: ['10.42.0.0/16'] }
    dhcpOptions: { dnsServers: domainDnsReady ? [dcIp] : [] }
    subnets: [
      {
        name: 'servers'
        properties: {
          addressPrefix: '10.42.0.0/24'
          networkSecurityGroup: { id: nsg.id }
          natGateway: { id: nat.id }
        }
      }
      {
        name: 'AzureBastionSubnet'
        properties: { addressPrefix: '10.42.255.0/26' }
      }
    ]
  }
}

resource bastionPip 'Microsoft.Network/publicIPAddresses@2023-11-01' = {
  name: '${prefix}-bastion-pip'
  location: location
  sku: { name: 'Standard' }
  properties: { publicIPAllocationMethod: 'Static' }
}

resource exchangePip 'Microsoft.Network/publicIPAddresses@2023-11-01' = if (exchangeIngressEnabled) {
  name: '${prefix}-exchange-pip'
  location: location
  sku: { name: 'Standard' }
  properties: { publicIPAllocationMethod: 'Static' }
}

resource bastion 'Microsoft.Network/bastionHosts@2023-11-01' = {
  name: '${prefix}-bastion'
  location: location
  sku: { name: 'Basic' }
  properties: {
    ipConfigurations: [{
      name: 'bastion-ipconfig'
      properties: {
        subnet: { id: resourceId('Microsoft.Network/virtualNetworks/subnets', vnet.name, 'AzureBastionSubnet') }
        publicIPAddress: { id: bastionPip.id }
      }
    }]
  }
}

resource nics 'Microsoft.Network/networkInterfaces@2023-11-01' = [for server in servers: {
  name: '${prefix}-${server.name}-nic'
  location: location
  properties: {
    ipConfigurations: [{
      name: 'internal'
      properties: {
        privateIPAllocationMethod: 'Static'
        privateIPAddress: server.ip
        subnet: { id: resourceId('Microsoft.Network/virtualNetworks/subnets', vnet.name, 'servers') }
        publicIPAddress: i == 2 && exchangeIngressEnabled ? { id: exchangePip!.id } : null
      }
    }]
  }
  dependsOn: [vnet]
}]

resource vms 'Microsoft.Compute/virtualMachines@2023-09-01' = [for (server, i) in servers: {
  name: '${prefix}-${server.name}'
  location: location
  properties: {
    hardwareProfile: { vmSize: server.size }
    osProfile: {
      computerName: server.name
      adminUsername: adminUsername
      adminPassword: server.password
      windowsConfiguration: {
        provisionVMAgent: true
        enableAutomaticUpdates: true
      }
    }
    storageProfile: {
      imageReference: {
        publisher: 'MicrosoftWindowsServer'
        offer: 'WindowsServer'
        sku: '2022-datacenter-g2'
        version: 'latest'
      }
      osDisk: {
        createOption: 'FromImage'
        diskSizeGB: server.osGiB
        managedDisk: { storageAccountType: 'Premium_LRS' }
      }
      dataDisks: i == 2 ? [{
        lun: 0
        name: '${prefix}-exchange-data'
        createOption: 'Empty'
        diskSizeGB: 256
        managedDisk: { storageAccountType: 'Premium_LRS' }
        caching: 'None'
      }] : []
    }
    networkProfile: {
      networkInterfaces: [{ id: nics[i].id }]
    }
    diagnosticsProfile: { bootDiagnostics: { enabled: true } }
  }
}]

output vmNames array = [for server in servers: '${prefix}-${server.name}']
output privateIPs object = { dc: dcIp, connect: connectIp, exchange: exchangeIp }
output bastionName string = bastion.name
output natPublicIp string = natPip.properties.ipAddress
