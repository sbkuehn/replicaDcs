#Requires -Version 7.0
#Requires -Modules Az.Accounts, Az.Resources, Az.Storage

<#
.SYNOPSIS
    Copies promote-adds.zip to a private storage container for the DSC extension to download.

.DESCRIPTION
    Creates the storage account when needed, uploads the archive, then creates a short-lived,
    read-only SAS token for that one blob. The location and token are saved as environment
    variables in the current session, where the ARM, Bicep, and Terraform deployments read them.

.EXAMPLE
    ./DSC/Publish-DscArchive.ps1 -Location eastus
#>
[CmdletBinding()]
param (
    [Parameter(Mandatory)]
    [string]$Location,

    [string]$StorageResourceGroupName = 'ARM_Deploy_Staging',

    [string]$StorageAccountName,

    [string]$StorageContainerName = 'dsc-artifacts',

    [ValidateRange(1, 168)]
    [int]$ExpiryHours = 4,

    # Rebuild the archive from promote-adds.ps1 before uploading.
    [switch]$Rebuild
)

$ErrorActionPreference = 'Stop'
$archivePath = Join-Path $PSScriptRoot 'promote-adds.zip'
$blobName = 'DSC/promote-adds.zip'

if ($Rebuild) {
    & (Join-Path $PSScriptRoot 'Build-DscArchive.ps1') -OutputPath $archivePath
}

$azContext = Get-AzContext
if (-not $azContext) {
    throw 'Not signed in to Azure. Run Connect-AzAccount first.'
}

if (-not $StorageAccountName) {
    $StorageAccountName = 'stage' + $azContext.Subscription.Id.Replace('-', '').Substring(0, 19)
}

$storageAccount = Get-AzStorageAccount | Where-Object { $_.StorageAccountName -eq $StorageAccountName }
if ($null -eq $storageAccount) {
    Write-Host "Creating storage account $StorageAccountName in $StorageResourceGroupName"
    if ($null -eq (Get-AzResourceGroup -Name $StorageResourceGroupName -ErrorAction SilentlyContinue)) {
        New-AzResourceGroup -Name $StorageResourceGroupName -Location $Location | Out-Null
    }
    $storageAccount = New-AzStorageAccount -StorageAccountName $StorageAccountName -SkuName 'Standard_LRS' `
        -Kind 'StorageV2' -ResourceGroupName $StorageResourceGroupName -Location $Location `
        -MinimumTlsVersion 'TLS1_2' -AllowBlobPublicAccess $false
}
$storageContext = $storageAccount.Context

if ($null -eq (Get-AzStorageContainer -Name $StorageContainerName -Context $storageContext -ErrorAction SilentlyContinue)) {
    New-AzStorageContainer -Name $StorageContainerName -Context $storageContext | Out-Null
}

Set-AzStorageBlobContent -File $archivePath -Blob $blobName -Container $StorageContainerName `
    -Context $storageContext -Force | Out-Null

$expiry = (Get-Date).AddHours($ExpiryHours)
$sas = '?' + (New-AzStorageBlobSASToken -Container $StorageContainerName -Blob $blobName -Permission r `
        -Protocol HttpsOnly -ExpiryTime $expiry -Context $storageContext).TrimStart('?')
$artifactsLocation = $storageContext.BlobEndPoint.TrimEnd('/') + "/$StorageContainerName/"

# ARM and Bicep read the first pair. Terraform reads the second.
$env:DSC_ARTIFACTS_LOCATION = $artifactsLocation
$env:DSC_ARTIFACTS_SAS = $sas
$env:TF_VAR_artifacts_location = $artifactsLocation
$env:TF_VAR_artifacts_sas_token = $sas

Write-Host "Staged $blobName in $StorageAccountName/$StorageContainerName."
Write-Host "The read-only SAS token expires at $expiry."
