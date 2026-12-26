#Requires -Version 7.0
#Requires -Modules Az.Accounts, Az.Resources, Az.Storage

<#
.SYNOPSIS
    Deploys the replica domain controllers to a resource group from the Bicep or ARM template.

.DESCRIPTION
    The VMs download the DSC archive from GitHub by default. Use -UploadArtifacts to rebuild
    DSC/promote-adds.zip from the local promote-adds.ps1 and stage it in a private storage
    container instead, which lets you test DSC changes before pushing them.

    For Terraform, follow Terraform/README.md.
#>
Param(
    [string] [Parameter(Mandatory=$true)] $ResourceGroupLocation,
    [string] [Parameter(Mandatory=$true)] $ResourceGroupName,
    [ValidateSet('Bicep', 'ARM')] [string] $Template = 'Bicep',
    [switch] $UploadArtifacts,
    [string] $StorageAccountName,
    [string] $StorageContainerName = 'dsc-artifacts',
    [string] $TemplateParametersFile,
    [switch] $ValidateOnly
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3

function Format-ValidationOutput {
    param ($ValidationOutput, [int] $Depth = 0)
    Set-StrictMode -Off
    return @($ValidationOutput | Where-Object { $_ -ne $null } | ForEach-Object { @('  ' * $Depth + ': ' + $_.Message) + @(Format-ValidationOutput @($_.Details) ($Depth + 1)) })
}

$OptionalParameters = @{}
$TemplateFile = Join-Path $PSScriptRoot ($Template -eq 'ARM' ? 'ARM/azuredeploy.json' : 'Bicep/azuredeploy.bicep')
if (-not $TemplateParametersFile) {
    $TemplateParametersFile = Join-Path $PSScriptRoot ($Template -eq 'ARM' ? 'ARM/azuredeploy.parameters.json' : 'Bicep/azuredeploy.bicepparam')
}
$TemplateParametersFile = (Resolve-Path $TemplateParametersFile).Path

if ($UploadArtifacts) {
    $publishParameters = @{
        Location             = $ResourceGroupLocation
        StorageContainerName = $StorageContainerName
        Rebuild              = $true
    }
    if ($StorageAccountName) {
        $publishParameters['StorageAccountName'] = $StorageAccountName
    }
    & (Join-Path $PSScriptRoot 'DSC/Publish-DscArchive.ps1') @publishParameters
}

# A .bicepparam file reads DSC_ARTIFACTS_LOCATION and DSC_ARTIFACTS_SAS by itself.
# A JSON parameters file cannot, so the values are passed as overrides.
if ($env:DSC_ARTIFACTS_LOCATION -and [System.IO.Path]::GetExtension($TemplateParametersFile) -ne '.bicepparam') {
    $OptionalParameters['_artifactsLocation'] = $env:DSC_ARTIFACTS_LOCATION
    if ($env:DSC_ARTIFACTS_SAS) {
        $OptionalParameters['_artifactsLocationSasToken'] = ConvertTo-SecureString -AsPlainText -Force $env:DSC_ARTIFACTS_SAS
    }
}
Write-Host "DSC archive: $($env:DSC_ARTIFACTS_LOCATION ? $env:DSC_ARTIFACTS_LOCATION : 'from the parameters file (GitHub by default)')"

# Create the resource group only when it doesn't already exist
if ($null -eq (Get-AzResourceGroup -Name $ResourceGroupName -Location $ResourceGroupLocation -ErrorAction SilentlyContinue)) {
    New-AzResourceGroup -Name $ResourceGroupName -Location $ResourceGroupLocation -Verbose -Force | Out-Null
}

if ($ValidateOnly) {
    $ErrorMessages = Format-ValidationOutput (Test-AzResourceGroupDeployment -ResourceGroupName $ResourceGroupName `
                                                                             -TemplateFile $TemplateFile `
                                                                             -TemplateParameterFile $TemplateParametersFile `
                                                                             @OptionalParameters)
    if ($ErrorMessages) {
        Write-Output '', 'Validation returned the following errors:', @($ErrorMessages), '', 'Template is invalid.'
    }
    else {
        Write-Output '', 'Template is valid.'
    }
}
else {
    New-AzResourceGroupDeployment -Name ((Get-ChildItem $TemplateFile).BaseName + '-' + ((Get-Date).ToUniversalTime()).ToString('MMdd-HHmm')) `
                                  -ResourceGroupName $ResourceGroupName `
                                  -TemplateFile $TemplateFile `
                                  -TemplateParameterFile $TemplateParametersFile `
                                  @OptionalParameters `
                                  -Force -Verbose `
                                  -ErrorVariable ErrorMessages
    if ($ErrorMessages) {
        Write-Output '', 'Template deployment returned the following errors:', @(@($ErrorMessages) | ForEach-Object { $_.Exception.Message.TrimEnd("`r`n") })
    }
}
