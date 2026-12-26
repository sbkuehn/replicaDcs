locals {
  use_zones = var.availability_option == "AvailabilityZones"

  # One entry per IP address, keyed by VM name.
  domain_controllers = {
    for i, ip in var.ip_addresses : format("%s%02d", var.dc_prefix, i + 1) => {
      ip_address     = ip
      nic_name       = format("%s-nic%02d", var.dc_prefix, i + 1)
      extension_name = format("promote-adds%02d", i + 1)
      zone           = local.use_zones ? tostring((i % 3) + 1) : null
    }
  }

  secrets = { for key, name in var.secret_names : key => name if name != null }

  domain_admin = {
    UserName = data.azurerm_key_vault_secret.credentials["domain_admin_username"].value
    Password = data.azurerm_key_vault_secret.credentials["domain_admin_password"].value
  }

  dsrm_secret_key = var.secret_names.dsrm_password == null ? "domain_admin_password" : "dsrm_password"
}

# Existing network and credentials

data "azurerm_subnet" "dc" {
  name                 = var.existing_subnet_name
  virtual_network_name = var.existing_vnet_name
  resource_group_name  = var.existing_vnet_resource_group
}

data "azurerm_key_vault" "credentials" {
  name                = var.key_vault_name
  resource_group_name = var.key_vault_resource_group
}

data "azurerm_key_vault_secret" "credentials" {
  for_each = local.secrets

  name         = each.value
  key_vault_id = data.azurerm_key_vault.credentials.id
}

# Domain controllers

resource "azurerm_resource_group" "dc" {
  name     = var.resource_group_name
  location = var.location
}

resource "azurerm_availability_set" "dc" {
  count = local.use_zones ? 0 : 1

  name                         = coalesce(var.availability_set_name, "${var.dc_prefix}-avset")
  location                     = azurerm_resource_group.dc.location
  resource_group_name          = azurerm_resource_group.dc.name
  platform_update_domain_count = 5
  platform_fault_domain_count  = 2
}

resource "azurerm_network_interface" "dc" {
  for_each = local.domain_controllers

  name                           = each.value.nic_name
  location                       = azurerm_resource_group.dc.location
  resource_group_name            = azurerm_resource_group.dc.name
  accelerated_networking_enabled = true

  ip_configuration {
    name                          = "ipconfig1"
    subnet_id                     = data.azurerm_subnet.dc.id
    private_ip_address_allocation = "Static"
    private_ip_address            = each.value.ip_address
  }
}

resource "azurerm_windows_virtual_machine" "dc" {
  for_each = local.domain_controllers

  name                  = each.key
  computer_name         = each.key
  location              = azurerm_resource_group.dc.location
  resource_group_name   = azurerm_resource_group.dc.name
  size                  = var.vm_size
  admin_username        = data.azurerm_key_vault_secret.credentials["local_admin_username"].value
  admin_password        = data.azurerm_key_vault_secret.credentials["local_admin_password"].value
  network_interface_ids = [azurerm_network_interface.dc[each.key].id]
  availability_set_id   = local.use_zones ? null : azurerm_availability_set.dc[0].id
  zone                  = each.value.zone
  secure_boot_enabled   = true
  vtpm_enabled          = true

  source_image_reference {
    publisher = "MicrosoftWindowsServer"
    offer     = "WindowsServer"
    sku       = var.windows_sku
    version   = "latest"
  }

  os_disk {
    name                 = "${each.key}-osDisk"
    caching              = "ReadWrite"
    storage_account_type = var.disk_type
  }

  # An empty block uses a Microsoft-managed storage account.
  boot_diagnostics {}
}

resource "azurerm_managed_disk" "ad_data" {
  for_each = local.domain_controllers

  name                 = "${each.key}-dataDisk"
  location             = azurerm_resource_group.dc.location
  resource_group_name  = azurerm_resource_group.dc.name
  storage_account_type = var.disk_type
  create_option        = "Empty"
  disk_size_gb         = var.data_disk_size_gb
  zone                 = each.value.zone
}

resource "azurerm_virtual_machine_data_disk_attachment" "ad_data" {
  for_each = local.domain_controllers

  managed_disk_id    = azurerm_managed_disk.ad_data[each.key].id
  virtual_machine_id = azurerm_windows_virtual_machine.dc[each.key].id
  lun                = 0

  # Host caching must be None for the disk holding NTDS/SYSVOL.
  caching = "None"
}

# Joins the domain, then promotes the VM to a replica domain controller.
resource "azurerm_virtual_machine_extension" "promote_adds" {
  for_each = local.domain_controllers

  name                       = each.value.extension_name
  virtual_machine_id         = azurerm_windows_virtual_machine.dc[each.key].id
  publisher                  = "Microsoft.Powershell"
  type                       = "DSC"
  type_handler_version       = "2.83"
  auto_upgrade_minor_version = true

  settings = jsonencode({
    wmfVersion = "latest"
    configuration = {
      url      = "${var.artifacts_location}DSC/promote-adds.zip${var.artifacts_sas_token}"
      script   = "promote-adds.ps1"
      function = "CreateADReplicaDC"
    }
    configurationArguments = {
      DomainName     = var.domain_name
      SiteName       = var.ad_site_name
      DataDiskNumber = tostring(var.data_disk_number)
    }
  })

  protected_settings = jsonencode({
    configurationArguments = {
      SafemodeAdminCreds = {
        UserName = local.domain_admin.UserName
        Password = data.azurerm_key_vault_secret.credentials[local.dsrm_secret_key].value
      }
      AdminCreds = local.domain_admin
    }
  })

  # The DSC configuration looks for the data disk first.
  depends_on = [azurerm_virtual_machine_data_disk_attachment.ad_data]

  # Promotion can outlast the provider's 30 minute default.
  timeouts {
    create = "90m"
  }

  # Promotion happens once. Without this, a new SAS token or a rotated password
  # would push the configuration to a running domain controller again.
  lifecycle {
    ignore_changes = [settings, protected_settings]
  }
}
