# Deploy with the ARM Template

**Author:** Shannon Eldridge-Kuehn<br>
**Updated:** December 25, 2026

| File | Purpose |
| --- | --- |
| `azuredeploy.json` | The ARM template, compiled from [`Bicep/azuredeploy.bicep`](../Bicep/azuredeploy.bicep) |
| `azuredeploy.parameters.json` | Sample values with Key Vault references for the credentials |

## Before You Start

Finish the [prerequisites in the main README](../README.md#prerequisites) first. They cover the network connection, Key Vault secrets, plus Active Directory sites. Run every command from the root of the repo.

You also need the Azure CLI, or PowerShell 7 with the Az modules.

## Fill in Your Values

Edit `ARM/azuredeploy.parameters.json`. Replace the Key Vault resource ID in all four credential references, then update the network, domain, IP address, and region values. The [parameter table](../README.md#parameters) describes each one.

## Option A: Grab the DSC Script from GitHub (default)

Nothing extra to do here. Each VM downloads the DSC archive straight from this repo:

```text
https://raw.githubusercontent.com/sbkuehn/replicaDcs/master/DSC/promote-adds.zip
```

The URL is built from two parts. The artifacts location is the base address, which must end in a slash. The template adds `DSC/promote-adds.zip` to the end.

To use your own fork or branch, change `_artifactsLocation` in `azuredeploy.parameters.json`.

GitHub only works when the repo is public, since the DSC extension can't sign in. The domain controller subnet also needs outbound HTTPS access to `raw.githubusercontent.com`.

To look over the archive before anything runs in your environment, download a copy:

```bash
curl -LO https://raw.githubusercontent.com/sbkuehn/replicaDcs/master/DSC/promote-adds.zip
unzip -p promote-adds.zip promote-adds.ps1
```

Deploy with the Azure CLI:

```bash
az login
./deploy.sh -g az-ad -l eastus -t arm
```

Or with PowerShell:

```powershell
Connect-AzAccount
./Deploy-AzureResourceGroup.ps1 -ResourceGroupName az-ad -ResourceGroupLocation eastus -Template ARM
```

Prefer the native command? This one does the same thing without the script:

```bash
az group create --name az-ad --location eastus
az deployment group create \
  --resource-group az-ad \
  --template-file ARM/azuredeploy.json \
  --parameters @ARM/azuredeploy.parameters.json
```

You can also deploy from the portal, where you type the values into a form:

[![Deploy to Azure](https://aka.ms/deploytoazurebutton)](https://portal.azure.com/#create/Microsoft.Template/uri/https%3A%2F%2Fraw.githubusercontent.com%2Fsbkuehn%2FreplicaDcs%2Fmaster%2FARM%2Fazuredeploy.json)

## Option B: Serve the DSC Script from a Storage Account

Pick this option when your repo is private, GitHub is blocked, or you want to test DSC changes before pushing them. A staging script in the `DSC` folder does the following:

1. Creates a storage account in the `ARM_Deploy_Staging` resource group, unless one is already there.
2. Uploads `promote-adds.zip` to a private container named `dsc-artifacts`.
3. Creates a read-only SAS token for that single file, good for 4 hours.
4. Saves the location plus the token as environment variables in your current session.

The deployment scripts handle staging for you. Add `-u` to the Azure CLI version:

```bash
./deploy.sh -g az-ad -l eastus -t arm -u
```

Add `-UploadArtifacts` to the PowerShell version, which also rebuilds the archive from your local `promote-adds.ps1`:

```powershell
./Deploy-AzureResourceGroup.ps1 -ResourceGroupName az-ad -ResourceGroupLocation eastus -Template ARM -UploadArtifacts
```

To run each step yourself, stage the file first. A JSON parameters file can't read environment variables, so pass the two values as overrides:

```bash
eval "$(./DSC/stage-dsc.sh -l eastus)"

az deployment group create \
  --resource-group az-ad \
  --template-file ARM/azuredeploy.json \
  --parameters @ARM/azuredeploy.parameters.json \
  --parameters "_artifactsLocation=$DSC_ARTIFACTS_LOCATION" "_artifactsLocationSasToken=$DSC_ARTIFACTS_SAS"
```

## Preview or Validate First

| | Azure CLI | PowerShell |
| --- | --- | --- |
| Validate only | `-v` | `-ValidateOnly` |
| Preview changes | `-w` | Not included in the script |

## Check the Results

Once the deployment finishes, sign in to one of the new domain controllers to confirm replication is healthy:

```powershell
Get-ADDomainController -Filter * | Select-Object Name, Site, IPv4Address, IsGlobalCatalog
repadmin /replsummary
dcdiag /q
```

If promotion fails, start with the extension logs on the VM in `C:\WindowsAzure\Logs\Plugins\Microsoft.Powershell.DSC`. My [troubleshooting post](https://skuehn.io/repldc6) walks through the process.

## How to Run All Three

ARM, Bicep, and Terraform build the same domain controllers, so pick one per environment. Every command below runs from the root of the repo.

| Tool | Guide | DSC script from GitHub | DSC script from a storage account |
| --- | --- | --- | --- |
| ARM template | [ARM](../ARM/README.md) | `./deploy.sh -g az-ad -l eastus -t arm` | `./deploy.sh -g az-ad -l eastus -t arm -u` |
| Bicep | [Bicep](../Bicep/README.md) | `./deploy.sh -g az-ad -l eastus -t bicep` | `./deploy.sh -g az-ad -l eastus -t bicep -u` |
| Terraform | [Terraform](../Terraform/README.md) | `terraform -chdir=Terraform apply` | `eval "$(./DSC/stage-dsc.sh -l eastus)"`, then `terraform -chdir=Terraform apply` |

Terraform needs `terraform -chdir=Terraform init` before the first run.

## Making Changes

Edit the Bicep file rather than this JSON, then compile a fresh copy:

```bash
az bicep build --file Bicep/azuredeploy.bicep --outfile ARM/azuredeploy.json
```
