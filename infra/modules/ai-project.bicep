@description('Name of the AI Foundry project')
param name string

@description('Location for the resource')
param location string

@description('Tags for the resource')
param tags object = {}

@description('Name of the parent AI Services account')
param aiServicesName string

resource aiServices 'Microsoft.CognitiveServices/accounts@2024-10-01' existing = {
  name: aiServicesName
}

resource project 'Microsoft.CognitiveServices/accounts/projects@2025-04-01-preview' = {
  parent: aiServices
  name: name
  location: location
  tags: tags
  identity: {
    type: 'SystemAssigned'
  }
  properties: {}
}

output name string = project.name
output id string = project.id
output principalId string = project.identity.principalId
output projectEndpoint string = 'https://${aiServicesName}.services.ai.azure.com/api/projects/${project.name}'
