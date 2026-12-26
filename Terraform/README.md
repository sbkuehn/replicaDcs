# Deploy with Terraform

**Author:** Shannon Eldridge-Kuehn<br>
**Updated:** December 25, 2026

| File | Purpose |
| --- | --- |
| `main.tf` | Network lookups, VMs, disks, plus the DSC extension |
| `variables.tf` | Every input with its default |
| `outputs.tf` | Name and IP address of each domain controller |
| `versions.tf` | Terraform and `azurerm` provider versions |
| `terraform.tfvars.example` | Sample values to copy |

## Before You Start

Finish the [prerequisites in the main README](../README.md#prerequisites) first. They cover the network connection, Key Vault secrets, plus Active Directory sites. Run every command from the root of the repo.

You also need:

- Terraform 1.5 or later, plus the Azure CLI for sign-in.
- The **Key Vault Secrets User** role on the vault. Terraform reads the secrets as you, so the vault's template deployment setting doesn't apply here.
- A resource group name that isn't in use yet, because Terraform creates the group.

> [!IMPORTANT]
> Terraform state stores the credentials in plain text. Use a [remote backend](https://developer.hashicorp.com/terraform/language/backend/azurerm) with restricted access for anything beyond a lab. The repo's `.gitignore` keeps local state files, along with `terraform.tfvars`, out of Git.

## Fill in Your Values

```bash
cp Terraform/terraform.tfvars.example Terraform/terraform.tfvars
```

Edit `terraform.tfvars` with your subscription, network, domain, IP address, and Key Vault values. The [parameter table](../README.md#parameters) maps each Terraform variable to its ARM or Bicep name.

## Option A: Grab the DSC Script from GitHub (default)

Nothing extra to do here. Each VM downloads the DSC archive straight from this repo:

```text
https://raw.githubusercontent.com/sbkuehn/replicaDcs/master/DSC/promote-adds.zip
```

The URL is built from two parts. The artifacts location is the base address, which must end in a slash. The template adds `DSC/promote-adds.zip` to the end.

To use your own fork or branch, set `artifacts_location` in `terraform.tfvars`.

GitHub only works when the repo is public, since the DSC extension can't sign in. The domain controller subnet also needs outbound HTTPS access to `raw.githubusercontent.com`.

To look over the archive before anything runs in your environment, download a copy:

```bash
curl -LO https://raw.githubusercontent.com/sbkuehn/replicaDcs/master/DSC/promote-adds.zip
unzip -p promote-adds.zip promote-adds.ps1
```

Deploy:

```bash
az login
terraform -chdir=Terraform init
terraform -chdir=Terraform plan -out tfplan
terraform -chdir=Terraform apply tfplan
```

## Option B: Serve the DSC Script from a Storage Account

Pick this option when your repo is private, GitHub is blocked, or you want to test DSC changes before pushing them. A staging script in the `DSC` folder does the following:

1. Creates a storage account in the `ARM_Deploy_Staging` resource group, unless one is already there.
2. Uploads `promote-adds.zip` to a private container named `dsc-artifacts`.
3. Creates a read-only SAS token for that single file, good for 4 hours.
4. Saves the location plus the token as environment variables in your current session.

Stage the file, then deploy from the same session. Terraform picks up the values through `TF_VAR_artifacts_location` along with `TF_VAR_artifacts_sas_token`.

In Bash:

```bash
eval "$(./DSC/stage-dsc.sh -l eastus)"
terraform -chdir=Terraform init
terraform -chdir=Terraform apply
```

In PowerShell:

```powershell
Connect-AzAccount
./DSC/Publish-DscArchive.ps1 -Location eastus
terraform -chdir=Terraform init
terraform -chdir=Terraform apply
```

Add `-b` in Bash or `-Rebuild` in PowerShell to rebuild the archive from your local `promote-adds.ps1` first.

Leave `artifacts_location` out of `terraform.tfvars` for this option, because values in that file win over environment variables. To go back to GitHub in the same session, run `unset TF_VAR_artifacts_location TF_VAR_artifacts_sas_token`.

## Preview or Validate First

| Goal | Command |
| --- | --- |
| Check the syntax | `terraform -chdir=Terraform validate` |
| Preview changes | `terraform -chdir=Terraform plan` |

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

## Good to Know

- **Promotion runs once.** Terraform ignores later changes to the DSC settings, so a new SAS token or rotated password won't touch a running domain controller. To run the extension again on purpose, use `terraform -chdir=Terraform apply -replace='azurerm_virtual_machine_extension.promote_adds["azdc01"]'`.
- **Demote before you destroy.** `terraform destroy` deletes the VMs without telling Active Directory, which leaves stale domain controller records behind. Demote each server with `Uninstall-ADDSDomainController` first. The same goes for removing an address from `ip_addresses`.
- **Order matters in `ip_addresses`.** VM names follow the position in the list, so add new addresses to the end.
