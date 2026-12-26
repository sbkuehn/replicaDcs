# Replica Domain Controllers - Quickstart

**Author:** Shannon Eldridge-Kuehn<br>
**Updated:** December 25, 2026

Extend an existing on-premises Active Directory domain into Azure with replica domain controllers. Pick the tool you like best. All three build the same environment.

| Tool | Folder | Start here |
| --- | --- | --- |
| ARM template | [`ARM`](ARM) | [ARM guide](ARM/README.md) |
| Bicep | [`Bicep`](Bicep) | [Bicep guide](Bicep/README.md) |
| Terraform | [`Terraform`](Terraform) | [Terraform guide](Terraform/README.md) |

## Architecture

```mermaid
%%{init: {"theme": "base", "themeVariables": {"fontSize": "18px"}, "flowchart": {"nodeSpacing": 48, "rankSpacing": 64}}}%%
flowchart TB
  subgraph Deploy[Deployment tools: pick one]
    direction LR
    ArmTool[ARM template] ~~~ BicepTool[Bicep] ~~~ TfTool[Terraform]
  end

  ARM[Azure Resource Manager]
  KeyVault[Key Vault<br/>Local admin, domain admin, DSRM]
  Deploy --> ARM
  Deploy -->|Read credentials| KeyVault

  subgraph Source[DSC archive: pick one source]
    direction LR
    GitHub[Option A: GitHub<br/>Public raw URL, default] ~~~ Storage[Option B: Storage account<br/>Private container with SAS token]
  end

  subgraph Azure[Azure]
    direction TB
    VNet[Existing VNet and subnet<br/>Custom DNS points to on-premises DCs]
    subgraph Target[Deployment resource group]
      direction TB
      NICs[Static-IP NICs<br/>one per supplied IP]
      VMs[Generation 2 Trusted Launch VMs<br/>Availability Set or Zones<br/>Dedicated AD data disk]
      DSC[DSC extension per VM]
      ReplicaDCs[Replica domain controllers<br/>AD DS, DNS, Global Catalog]
      NICs --> VMs --> DSC --> ReplicaDCs
    end
  end

  ARM -->|Deploy| NICs
  VNet --> NICs
  DSC -->|Download promote-adds.zip| Source

  subgraph OnPrem[On-premises environment]
    AD[Existing AD DS forest<br/>DNS and AD Sites]
  end
  VNet <-->|Site-to-site VPN or ExpressRoute| AD
  ReplicaDCs <-->|AD replication| AD
```

## Background
Most enterprises choose to extend their Active Directory Domain Services (ADDS) environment into Azure as part of their digital transformation. Many applications and server environments still rely upon legacy authentication methods like Kerberos for access. Rather than build out replica domain controllers in Azure manually, this repo automates both the build and configuration process to help speed up the process.

## What Gets Deployed
- One domain controller VM per address in `ipAddresses`, each with a static private IP on an existing subnet. Add more addresses to deploy more domain controllers.
- Generation 2 Windows Server images (2019, 2022 or 2025) with Trusted Launch (Secure Boot and vTPM) enabled.
- A separate managed data disk (host caching set to None) mounted as `F:` for the NTDS database, logs and SYSVOL.
- Either an Availability Set or Availability Zones, chosen with `availabilityOption`.
- The PowerShell DSC extension, which joins each VM to the domain and promotes it to a replica domain controller (DNS and Global Catalog included) using [ActiveDirectoryDsc](https://github.com/dsccommunity/ActiveDirectoryDsc), [ComputerManagementDsc](https://github.com/dsccommunity/ComputerManagementDsc) and [StorageDsc](https://github.com/dsccommunity/StorageDsc).

## Prerequisites
1. Connect the existing Azure VNet to the on-premises network through a [site-to-site VPN](https://github.com/Azure/azure-quickstart-templates/tree/master/quickstarts/microsoft.network/site-to-site-vpn-create) or ExpressRoute with private peering. Configure the VNet's [custom DNS servers](https://learn.microsoft.com/azure/virtual-network/manage-virtual-network?WT.mc_id=ept-0000-shkuehn#change-dns-servers) to use on-premises domain controllers so the VMs can locate the domain during domain join and promotion. This template references an existing VNet and subnet; it does not create the hybrid connection or configure VNet DNS.
2. Create a [Key Vault](https://learn.microsoft.com/azure/key-vault/quick-create-portal?WT.mc_id=ept-0000-shkuehn) in the subscription and enable **Azure Resource Manager for template deployment**. ARM and Bicep need that setting. Terraform needs the **Key Vault Secrets User** role instead. Step 2 below adds the secrets.
3. Before deploying, configure [Active Directory Sites and Services](https://learn.microsoft.com/windows-server/remote/remote-access/ras/multisite/configure/step-2-configure-the-multisite-infrastructure?WT.mc_id=ept-0000-shkuehn) in the on-premises forest. AD sites group well-connected subnets so domain controllers can replicate efficiently and clients can locate an appropriate domain controller. Ensure the Azure subnet is associated with the intended AD site; if `adSiteName` is empty, AD selects a site based on the subnet.
4. Give the domain controller subnet an outbound path. The DSC extension downloads its archive over HTTPS from GitHub or your storage account. Private subnets have no default outbound access, so use a [NAT gateway](https://learn.microsoft.com/azure/nat-gateway/nat-overview), firewall, or other explicit method.

## Full Deployment, Start to Finish

Here is the whole run in order, no matter which tool you choose:

```mermaid
sequenceDiagram
  autonumber
  actor You
  participant KV as Key Vault
  participant SA as Storage account
  participant Tool as ARM, Bicep, or Terraform
  participant VM as New Azure VMs
  participant GH as GitHub
  participant AD as On-premises AD

  You->>KV: Add the credentials
  opt Option B only
    You->>SA: Stage promote-adds.zip
    SA-->>You: Location and SAS token
  end
  You->>Tool: Start the deployment
  Tool->>KV: Read the credentials
  Tool->>VM: Create NICs, VMs, data disks
  Tool->>VM: Install the DSC extension
  alt Option A: GitHub
    VM->>GH: Download promote-adds.zip
  else Option B: Storage account
    VM->>SA: Download promote-adds.zip
  end
  VM->>VM: Format F:, install AD DS
  VM->>AD: Join the domain, then reboot
  VM->>AD: Promote to replica domain controller
  AD-->>VM: Replicate the directory
  You->>VM: Check replication health
  Note over You,VM: Add the new domain controller IPs to VNet DNS
```

### 1. Clone the repo

```bash
git clone https://github.com/sbkuehn/replicaDcs.git
cd replicaDcs
```

### 2. Add the credentials to Key Vault

The sample files in all three folders look for these secret names:

| Secret | Value |
| --- | --- |
| `local-admin` | Local administrator username for the VMs |
| `local-admin-pw` | Local administrator password |
| `domain-admin` | Domain administrator username, without the domain name |
| `domain-admin-pw` | Domain administrator password |
| `dsrm-pw` | Optional, but recommended: a separate DSRM password |

This PowerShell snippet prompts for each value, which keeps passwords out of your command history:

```powershell
$vault = '<key-vault-name>'
'local-admin', 'local-admin-pw', 'domain-admin', 'domain-admin-pw' | ForEach-Object {
    Set-AzKeyVaultSecret -VaultName $vault -Name $_ -SecretValue (Read-Host $_ -AsSecureString) | Out-Null
}
```

### 3. Choose where the VMs get the DSC script

| | Option A: GitHub | Option B: Storage account |
| --- | --- | --- |
| Best for | Labs or public forks | Private repos, locked-down networks, testing DSC changes |
| Setup | None | One staging script |
| Access | Public URL | Read-only SAS token, 4 hours by default |
| VMs need to reach | `raw.githubusercontent.com` | `<account>.blob.core.windows.net` |

Anyone who can view the VM extension settings in Azure can see the SAS token. The token is limited to reading that one file, then expires.

### 4. Fill in your values, then deploy

| Tool | Edit | DSC script from GitHub | DSC script from a storage account |
| --- | --- | --- | --- |
| ARM | `ARM/azuredeploy.parameters.json` | `./deploy.sh -g az-ad -l eastus -t arm` | Add `-u` |
| Bicep | `Bicep/azuredeploy.bicepparam` | `./deploy.sh -g az-ad -l eastus -t bicep` | Add `-u` |
| Terraform | `Terraform/terraform.tfvars` | `terraform -chdir=Terraform init`, then `terraform -chdir=Terraform apply` | Run `eval "$(./DSC/stage-dsc.sh -l eastus)"` first |

PowerShell works too. `Deploy-AzureResourceGroup.ps1` takes `-Template ARM` or `-Template Bicep`, with `-UploadArtifacts` for the storage account option. Each folder's README has the full walkthrough. Allow at least 30 minutes for promotion to finish.

### 5. Check replication

On one of the new domain controllers, run:

```powershell
repadmin /replsummary
dcdiag /q
```

### 6. Update VNet DNS

Add the new domain controller IPs to the VNet's custom DNS servers. Azure workloads can then resolve names locally, even when the on-premises connection drops. Restart or renew DHCP on existing VMs to pick up the change.

## Parameters
| ARM and Bicep | Terraform | Required | Description |
| --- | --- | --- | --- |
| `dcPrefix` | `dc_prefix` | Yes | Name prefix for the domain controllers (e.g. `azdc` produces `azdc01`, `azdc02`). |
| `domainToJoin` | `domain_name` | Yes | FQDN of the existing domain. |
| `domainAdminUsername` / `domainAdminPassword` | `secret_names` | Yes | Account used to join the domain and promote the domain controllers. |
| `safeModeAdminPassword` | `secret_names.dsrm_password` | No | DSRM password. Defaults to the domain administrator password when left empty, but a separate password is recommended. |
| `locAdminUserName` / `locAdminPswrd` | `secret_names` | Yes | Local administrator for the VMs. |
| `ipAddresses` | `ip_addresses` | Yes | Static private IPs, one per domain controller. |
| `existingVnetName` / `existingVnetResourceGroup` / `existingSubnetName` | `existing_vnet_name` / `existing_vnet_resource_group` / `existing_subnet_name` | Yes | The existing network the domain controllers are placed in. |
| `adSiteName` | `ad_site_name` | No | AD site for the domain controllers. When empty, AD chooses the site from the subnet. |
| `winOSVer` | `windows_sku` | No | Windows Server image SKU. Defaults to `2022-datacenter-azure-edition`. |
| `vmSize` | `vm_size` | No | Defaults to `Standard_D2s_v5`. |
| `dataDiskNumber` | `data_disk_number` | No | Windows disk number of the data disk: `1` for VM sizes without a local temp disk (default), `2` for sizes with one (e.g. `Standard_D2ds_v5`, `Standard_DS2_v2`). Getting this wrong can place NTDS on the temp disk, which is wiped when the VM is deallocated. |
| `dataDiskSizeGB` | `data_disk_size_gb` | No | Defaults to 64. |
| `storAcctType` | `disk_type` | No | Disk SKU. Defaults to `Premium_LRS`. |
| `availabilityOption` | `availability_option` | No | `AvailabilitySet` (default) or `AvailabilityZones`. |
| `availSetName` | `availability_set_name` | No | Availability Set name. Defaults to `<dcPrefix>-avset`. |
| `location` | `location` | No | ARM and Bicep default to the resource group location. Terraform defaults to `eastus`. |
| `_artifactsLocation` / `_artifactsLocationSasToken` | `artifacts_location` / `artifacts_sas_token` | No | Base URI (with trailing slash) of the location containing `DSC/promote-adds.zip`, plus an optional SAS token. Defaults to this repo on GitHub. |

Terraform also takes `subscription_id`, `resource_group_name`, `key_vault_name`, plus `key_vault_resource_group`.

## Repo Layout

```text
ARM/          ARM template, parameters, guide
Bicep/        Bicep source, parameters, guide
Terraform/    Terraform configuration, sample values, guide
DSC/          DSC configuration, packaged archive, build script, staging scripts
deploy.sh                        Azure CLI deployment for ARM or Bicep
Deploy-AzureResourceGroup.ps1    PowerShell deployment for ARM or Bicep
```

## Making Changes
- `Bicep/azuredeploy.bicep` is the source for the ARM template. After editing the file, regenerate the JSON with `az bicep build --file Bicep/azuredeploy.bicep --outfile ARM/azuredeploy.json`. Make the matching change in `Terraform/main.tf`.
- The DSC extension does not download modules, so `DSC/promote-adds.zip` must contain the configuration script and every module it imports. After editing `DSC/promote-adds.ps1` or changing module versions, run `DSC/Build-DscArchive.ps1` and commit the rebuilt zip.
- Microsoft [retires the DSC extension on March 31, 2028](https://learn.microsoft.com/azure/virtual-machines/extensions/dsc-windows). Promotion only runs once, so domain controllers built before then keep working. New deployments after that date will need another approach.

## Blog Posts - IT Ops Talk (Microsoft Tech Community)
1) https://skuehn.io/repldc1 - Introduction to Building a Replica Domain Controller ARM Template
2) https://skuehn.io/repldc2 - Pre-Requisites to Building a Replica Domain Controller ARM Template
3) https://skuehn.io/repldc3 - Design Considerations of Building a Replica Domain Controller ARM Template
4) https://skuehn.io/repldc4 - Digging into the Replica Domain Controller ARM Template Code
5) https://skuehn.io/repldc5 - Desired State Configuration Extension and the Replica Domain Controller ARM Template
6) https://skuehn.io/repldc6 - Desired State Configuration code: How to troubleshoot the extension

## Additional Considerations for Load Balancing - Do I? Or don't I?
Domain controllers do not need to be load balanced. Active Directory already has load balancing techniques built-in. Windows clients know how to locate redundant domain controllers in each site and how to use another domain controller if the first is unavailable. There is no need to perform additional load balancing as long as you have redundant domain controllers. Think of an Active Directory Site as a "load balancer," because clients in that site will randomly pick one of the domain controllers in the same site. If all the domain controllers in a site fail or if the site has no domain controllers, then clients will pick another site (either next-closest site or at random). Whether you use an Availability Set or Availability Zones, load balancing is not required.

## Benefits
1) Provides access to the same identity information that is available on-premises.
2) Companies can authenticate a user, service, and/or computer accounts on-premises and in Azure.
3) Companies do not need to manage a separate AD forest, as the domain in Azure can belong to the on-premises forest.
4) Companies can apply group policy defined by on-premises Group Policy Objects to the domain in Azure.

## Possible Challenges
1) Companies must deploy and manage their own AD DS servers and domain in the cloud.
2) There may be some synchronization latency between the domain servers in the cloud and the servers running on-premises.
