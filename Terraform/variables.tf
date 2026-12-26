variable "subscription_id" {
  description = "Subscription to deploy into."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group to create for the domain controllers."
  type        = string
  default     = "az-ad"
}

variable "location" {
  description = "Location of deployed resources. Must match the existing VNet's region."
  type        = string
  default     = "eastus"
}

# Domain controllers

variable "dc_prefix" {
  description = "Name prefix for the domain controllers, e.g. azdc produces azdc01 and azdc02."
  type        = string

  validation {
    condition     = length(var.dc_prefix) >= 1 && length(var.dc_prefix) <= 13
    error_message = "dc_prefix must be 1 to 13 characters, because Windows computer names stop at 15."
  }
}

variable "ip_addresses" {
  description = "Static private IP address for each domain controller. One is deployed per address."
  type        = list(string)

  validation {
    condition     = length(var.ip_addresses) > 0
    error_message = "Supply at least one IP address."
  }
}

variable "windows_sku" {
  description = "Windows Server image SKU (Generation 2, required for Trusted Launch)."
  type        = string
  default     = "2022-datacenter-azure-edition"

  validation {
    condition = contains([
      "2019-datacenter-gensecond",
      "2022-datacenter-g2",
      "2022-datacenter-azure-edition",
      "2025-datacenter-g2",
      "2025-datacenter-azure-edition",
    ], var.windows_sku)
    error_message = "windows_sku must be one of the supported Generation 2 SKUs."
  }
}

variable "vm_size" {
  description = "VM size. If you choose a size with a local temp disk (e.g. Ddsv5), set data_disk_number to 2."
  type        = string
  default     = "Standard_D2s_v5"
}

variable "data_disk_number" {
  description = "Windows disk number of the NTDS/SYSVOL data disk: 1 for VM sizes without a local temp disk, 2 for sizes with one."
  type        = number
  default     = 1

  validation {
    condition     = contains([1, 2], var.data_disk_number)
    error_message = "data_disk_number must be 1 or 2."
  }
}

variable "data_disk_size_gb" {
  description = "Size in GB of the NTDS/SYSVOL data disk."
  type        = number
  default     = 64
}

variable "disk_type" {
  description = "Disk SKU for the OS and data disks."
  type        = string
  default     = "Premium_LRS"

  validation {
    condition     = contains(["Premium_LRS", "StandardSSD_LRS", "Standard_LRS"], var.disk_type)
    error_message = "disk_type must be Premium_LRS, StandardSSD_LRS, or Standard_LRS."
  }
}

variable "availability_option" {
  description = "Place the domain controllers in an Availability Set or spread them across Availability Zones."
  type        = string
  default     = "AvailabilitySet"

  validation {
    condition     = contains(["AvailabilitySet", "AvailabilityZones"], var.availability_option)
    error_message = "availability_option must be AvailabilitySet or AvailabilityZones."
  }
}

variable "availability_set_name" {
  description = "Availability Set name. Defaults to <dc_prefix>-avset."
  type        = string
  default     = null
}

# Existing network

variable "existing_vnet_name" {
  description = "Existing VNet name."
  type        = string
}

variable "existing_vnet_resource_group" {
  description = "Resource group of the existing VNet."
  type        = string
}

variable "existing_subnet_name" {
  description = "Existing subnet for the domain controllers."
  type        = string
}

# Existing domain

variable "domain_name" {
  description = "FQDN of the existing domain."
  type        = string
}

variable "ad_site_name" {
  description = "AD site for the domain controllers. Leave empty to let AD choose the site from the subnet."
  type        = string
  default     = ""
}

# Credentials

variable "key_vault_name" {
  description = "Existing Key Vault that holds the credentials."
  type        = string
}

variable "key_vault_resource_group" {
  description = "Resource group of the Key Vault."
  type        = string
}

variable "secret_names" {
  description = "Names of the Key Vault secrets. Leave dsrm_password unset to reuse the domain administrator password."
  type = object({
    local_admin_username  = optional(string, "local-admin")
    local_admin_password  = optional(string, "local-admin-pw")
    domain_admin_username = optional(string, "domain-admin")
    domain_admin_password = optional(string, "domain-admin-pw")
    dsrm_password         = optional(string)
  })
  default = {}
}

# DSC archive

variable "artifacts_location" {
  description = "Base URI of the location that contains DSC/promote-adds.zip, including a trailing slash. Defaults to GitHub."
  type        = string
  default     = "https://raw.githubusercontent.com/sbkuehn/replicaDcs/master/"

  validation {
    condition     = endswith(var.artifacts_location, "/")
    error_message = "artifacts_location must end with a slash."
  }
}

variable "artifacts_sas_token" {
  description = "SAS token for artifacts_location, including the leading question mark. Only needed for a storage account."
  type        = string
  default     = ""
  sensitive   = true
}
