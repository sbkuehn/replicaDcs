using './azuredeploy.bicep'

// Key Vault that holds the credentials. The vault must allow Azure Resource Manager
// template deployment, because the secrets are resolved at deployment time.
var kvSubscriptionId = '00000000-0000-0000-0000-000000000000'
var kvResourceGroup = '<key-vault-resource-group>'
var kvName = '<key-vault-name>'

// Domain controllers
param dcPrefix = 'azdc'
param ipAddresses = [
  '10.1.1.29'
  '10.1.1.30'
]
param winOSVer = '2022-datacenter-azure-edition'
param storAcctType = 'Premium_LRS'
param availabilityOption = 'AvailabilitySet'
param availSetName = 'az-ad-avail-set'
param location = 'eastus'

// Existing network
param existingVnetName = 'az-hub-vnet'
param existingVnetResourceGroup = 'az-hub'
param existingSubnetName = 'az-hub-sub1'

// Existing domain
param domainToJoin = 'contoso.com'
param adSiteName = ''

// Credentials
param locAdminUserName = az.getSecret(kvSubscriptionId, kvResourceGroup, kvName, 'local-admin')
param locAdminPswrd = az.getSecret(kvSubscriptionId, kvResourceGroup, kvName, 'local-admin-pw')
param domainAdminUsername = az.getSecret(kvSubscriptionId, kvResourceGroup, kvName, 'domain-admin')
param domainAdminPassword = az.getSecret(kvSubscriptionId, kvResourceGroup, kvName, 'domain-admin-pw')

// Recommended: store a separate DSRM password, then uncomment the next line.
// param safeModeAdminPassword = az.getSecret(kvSubscriptionId, kvResourceGroup, kvName, 'dsrm-pw')

// DSC archive. GitHub is the default. The staging scripts in the DSC folder set these two
// environment variables when you want the VMs to download from a storage account instead.
param _artifactsLocation = readEnvironmentVariable('DSC_ARTIFACTS_LOCATION', 'https://raw.githubusercontent.com/sbkuehn/replicaDcs/master/')
param _artifactsLocationSasToken = readEnvironmentVariable('DSC_ARTIFACTS_SAS', '')
