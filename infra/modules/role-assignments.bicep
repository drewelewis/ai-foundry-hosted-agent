@description('Name of the AI Services account')
param aiServicesName string

@description('Name of the AI Foundry project')
param aiProjectName string

@description('Principal ID of the AI Foundry project managed identity')
param projectPrincipalId string

@description('Name of the Azure Container Registry')
param acrName string

resource aiServices 'Microsoft.CognitiveServices/accounts@2024-10-01' existing = {
  name: aiServicesName
}

resource project 'Microsoft.CognitiveServices/accounts/projects@2025-04-01-preview' existing = {
  parent: aiServices
  name: aiProjectName
}

resource acr 'Microsoft.ContainerRegistry/registries@2023-07-01' existing = {
  name: acrName
}

// Azure AI Developer role on AI Services for the current deploying user
// This is needed so the postprovision hook can create/invoke the hosted agent
resource currentUserAiDeveloper 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(aiServices.id, 'current-user', '64702f94-c441-49e6-a78b-ef80e0188fee')
  scope: aiServices
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '64702f94-c441-49e6-a78b-ef80e0188fee') // Azure AI Developer
    principalId: deployer().objectId
    principalType: 'User'
  }
}

// AcrPush role so the postprovision hook can build/push images
resource currentUserAcrPush 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(acr.id, 'current-user', '8311e382-0749-4cb8-b61a-304f252e45ec')
  scope: acr
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '8311e382-0749-4cb8-b61a-304f252e45ec') // AcrPush
    principalId: deployer().objectId
    principalType: 'User'
  }
}

// Azure AI User role on the Foundry Project for the project's own managed identity
// Required so the hosted agent can call models and use agents/write via the project MSI
resource projectMsiAiUser 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(project.id, projectPrincipalId, '53ca6127-db72-4b80-b1b0-d745d6d5456d')
  scope: project
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '53ca6127-db72-4b80-b1b0-d745d6d5456d') // Azure AI User
    principalId: projectPrincipalId
    principalType: 'ServicePrincipal'
  }
}

// ACR pull roles for the project's managed identity so hosted agent containers can pull images
resource projectMsiAcrPull 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(acr.id, projectPrincipalId, '7f951dda-4ed3-4680-a7ca-43fe172d538d')
  scope: acr
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '7f951dda-4ed3-4680-a7ca-43fe172d538d') // AcrPull
    principalId: projectPrincipalId
    principalType: 'ServicePrincipal'
  }
}
