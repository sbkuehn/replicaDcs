# Deploy with Bicep

**Author:** Shannon Eldridge-Kuehn<br>
**Updated:** December 25, 2026

| File | Purpose |
| --- | --- |
| `azuredeploy.bicep` | The source template, which also generates the ARM JSON |
| `azuredeploy.bicepparam` | Sample values with Key Vault lookups for the credentials |

## Before You Start

Finish the [prerequisites in the main README](../README.md#prerequisites) first. They cover the network connection, Key Vault secrets, plus Active Directory sites. Run every command from the root of the repo.

You also need Azure CLI 2.53 or later, or PowerShell 7 with a current version of the Az modules plus the [Bicep CLI](https://learn.microsoft.com/azure/azure-resource-manager/bicep/install).

## Fill in Your Values

Edit `Bicep/azuredeploy.bicepparam`. The three `kv` variables at the top point to your Key Vault, so you only enter those details once. Update the network, domain, IP address, and region values next. The [parameter table](../README.md#parameters) describes each one.

## Option A: Grab the DSC Script from GitHub (default)

Nothing extra to do here. Each VM downloads the DSC archive straight from this repo:

```text
https://raw.githubusercontent.com/sbkuehn/replicaDcs/master/DSC/promote-adds.zip
```

The URL is built from two parts. The artifacts location is the base address, which must end in a slash. The template adds `DSC/promote-adds.zip` to the end.

To use your own fork or branch, change the default URL for `_artifactsLocation` at the bottom of `azuredeploy.bicepparam`.

GitHub only works when the repo is public, since the DSC extension can't sign in. The domain controller subnet also needs outbound HTTPS access to `raw.githubusercontent.com`.

To look over the archive before anything runs in your environment, download a copy:

```bash
curl -LO https://raw.githubusercontent.com/sbkuehn/replicaDcs/master/DSC/promote-adds.zip
unzip -p promote-adds.zip promote-adds.ps1
```

Deploy with the Azure CLI:

```bash
az login
./deploy.sh -g az-ad -l eastus -t bicep
```

Or with PowerShell:

```powershell
Connect-AzAccount
./Deploy-AzureResourceGroup.ps1 -ResourceGroupName az-ad -ResourceGroupLocation eastus -Template Bicep
```

Prefer the native command? This one does the same thing without the script:

```bash
az group create --name az-ad --location eastus
az deployment group create \
  --resource-group az-ad \
  --template-file Bicep/azuredeploy.bicep \
  --parameters Bicep/azuredeploy.bicepparam
```

## Option B: Serve the DSC Script from a Storage Account

Pick this option when your repo is private, GitHub is blocked, or you want to test DSC changes before pushing them. A staging script in the `DSC` folder does the following:

1. Creates a storage account in the `ARM_Deploy_Staging` resource group, unless one is already there.
2. Uploads `promote-adds.zip` to a private container named `dsc-artifacts`.
3. Creates a read-only SAS token for that single file, good for 4 hours.
4. Saves the location plus the token as environment variables in your current session.

The deployment scripts handle staging for you. Add `-u` to the Azure CLI version:

```bash
./deploy.sh -g az-ad -l eastus -t bicep -u
```

Add `-UploadArtifacts` to the PowerShell version, which also rebuilds the archive from your local `promote-adds.ps1`:

```powershell
./Deploy-AzureResourceGroup.ps1 -ResourceGroupName az-ad -ResourceGroupLocation eastus -Template Bicep -UploadArtifacts
```

To run each step yourself, stage the file first. The parameters file reads `DSC_ARTIFACTS_LOCATION` along with `DSC_ARTIFACTS_SAS`, so the deployment command stays exactly the same:

```bash
eval "$(./DSC/stage-dsc.sh -l eastus)"

az deployment group create \
  --resource-group az-ad \
  --template-file Bicep/azuredeploy.bicep \
  --parameters Bicep/azuredeploy.bicepparam
```

To go back to GitHub in the same session, run `unset DSC_ARTIFACTS_LOCATION DSC_ARTIFACTS_SAS`.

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

After editing `azuredeploy.bicep`, regenerate the ARM template so the two stay in step:

```bash
az bicep build --file Bicep/azuredeploy.bicep --outfile ARM/azuredeploy.json
```
