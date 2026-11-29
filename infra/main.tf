terraform {
  required_version = ">= 1.7.0"
  backend "local" {}
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }
}

provider "azurerm" {
  features {}
  subscription_id = var.subscription_id
}

variable "subscription_id" { type = string }
variable "resource_group" { type = string }
variable "location" { type = string }
variable "prefix" { type = string }
variable "admin_username" { type = string }
variable "dc_admin_password" {
  type      = string
  sensitive = true
}
variable "sync_admin_password" {
  type      = string
  sensitive = true
}
variable "exchange_admin_password" {
  type      = string
  sensitive = true
}
variable "dc_ip" { type = string }
variable "connect_ip" { type = string }
variable "exchange_ip" { type = string }
variable "exchange_vm_size" { type = string }
variable "domain_dns_ready" { type = bool }
variable "exchange_ingress_enabled" { type = bool }

locals {
  servers = {
    DC01 = { ip = var.dc_ip, size = "Standard_D2s_v5", os_gb = 128 }
    SYNC01 = { ip = var.connect_ip, size = "Standard_D2s_v5", os_gb = 128 }
    EXCH01 = { ip = var.exchange_ip, size = var.exchange_vm_size, os_gb = 256 }
  }
  passwords = {
    DC01 = var.dc_admin_password
    SYNC01 = var.sync_admin_password
    EXCH01 = var.exchange_admin_password
  }
}

resource "azurerm_resource_group" "lab" {
  name     = var.resource_group
  location = var.location
}

resource "azurerm_virtual_network" "lab" {
  name                = "${var.prefix}-vnet"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  address_space       = ["10.42.0.0/16"]
  dns_servers         = var.domain_dns_ready ? [var.dc_ip] : []
}

resource "azurerm_subnet" "servers" {
  name                 = "servers"
  resource_group_name  = azurerm_resource_group.lab.name
  virtual_network_name = azurerm_virtual_network.lab.name
  address_prefixes     = ["10.42.0.0/24"]
}

resource "azurerm_subnet" "bastion" {
  name                 = "AzureBastionSubnet"
  resource_group_name  = azurerm_resource_group.lab.name
  virtual_network_name = azurerm_virtual_network.lab.name
  address_prefixes     = ["10.42.255.0/26"]
}

resource "azurerm_network_security_group" "private" {
  name                = "${var.prefix}-private-nsg"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
}

resource "azurerm_network_security_rule" "bastion_rdp" {
  name                        = "Allow-Bastion-RDP"
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "3389"
  source_address_prefix       = "10.42.255.0/26"
  destination_address_prefix  = "*"
  resource_group_name         = azurerm_resource_group.lab.name
  network_security_group_name = azurerm_network_security_group.private.name
}

resource "azurerm_network_security_rule" "exchange_ingress" {
  for_each                    = var.exchange_ingress_enabled ? { smtp = { port = "25", priority = 110 }, https = { port = "443", priority = 120 } } : {}
  name                        = each.key == "smtp" ? "Allow-Internet-SMTP" : "Allow-Internet-HTTPS"
  priority                    = each.value.priority
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = each.value.port
  source_address_prefix       = "Internet"
  destination_address_prefix  = "*"
  resource_group_name         = azurerm_resource_group.lab.name
  network_security_group_name = azurerm_network_security_group.private.name
}

resource "azurerm_network_security_rule" "deny_internet" {
  name                        = "Deny-Internet-Inbound"
  priority                    = 200
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "*"
  source_port_range           = "*"
  destination_port_range      = "*"
  source_address_prefix       = "Internet"
  destination_address_prefix  = "*"
  resource_group_name         = azurerm_resource_group.lab.name
  network_security_group_name = azurerm_network_security_group.private.name
}

resource "azurerm_subnet_network_security_group_association" "servers" {
  subnet_id                 = azurerm_subnet.servers.id
  network_security_group_id = azurerm_network_security_group.private.id
}

resource "azurerm_public_ip" "nat" {
  name                = "${var.prefix}-nat-pip"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  allocation_method   = "Static"
  sku                 = "Standard"
}

resource "azurerm_nat_gateway" "lab" {
  name                = "${var.prefix}-nat"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  sku_name            = "Standard"
  idle_timeout_in_minutes = 10
}

resource "azurerm_nat_gateway_public_ip_association" "lab" {
  nat_gateway_id       = azurerm_nat_gateway.lab.id
  public_ip_address_id = azurerm_public_ip.nat.id
}

resource "azurerm_subnet_nat_gateway_association" "servers" {
  subnet_id      = azurerm_subnet.servers.id
  nat_gateway_id = azurerm_nat_gateway.lab.id
}

resource "azurerm_public_ip" "bastion" {
  name                = "${var.prefix}-bastion-pip"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  allocation_method   = "Static"
  sku                 = "Standard"
}

resource "azurerm_bastion_host" "lab" {
  name                = "${var.prefix}-bastion"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  sku                 = "Basic"
  ip_configuration {
    name                 = "bastion-ipconfig"
    subnet_id            = azurerm_subnet.bastion.id
    public_ip_address_id = azurerm_public_ip.bastion.id
  }
}

resource "azurerm_public_ip" "exchange" {
  count               = var.exchange_ingress_enabled ? 1 : 0
  name                = "${var.prefix}-exchange-pip"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  allocation_method   = "Static"
  sku                 = "Standard"
}

resource "azurerm_network_interface" "servers" {
  for_each            = local.servers
  name                = "${var.prefix}-${each.key}-nic"
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  ip_configuration {
    name                          = "internal"
    subnet_id                     = azurerm_subnet.servers.id
    private_ip_address_allocation = "Static"
    private_ip_address            = each.value.ip
    public_ip_address_id          = each.key == "EXCH01" && var.exchange_ingress_enabled ? azurerm_public_ip.exchange[0].id : null
  }
  depends_on = [azurerm_subnet_network_security_group_association.servers, azurerm_subnet_nat_gateway_association.servers, azurerm_nat_gateway_public_ip_association.lab]
}

resource "azurerm_windows_virtual_machine" "servers" {
  for_each            = local.servers
  name                = "${var.prefix}-${each.key}"
  computer_name       = each.key
  location            = azurerm_resource_group.lab.location
  resource_group_name = azurerm_resource_group.lab.name
  size                = each.value.size
  admin_username      = var.admin_username
  admin_password      = local.passwords[each.key]
  network_interface_ids = [azurerm_network_interface.servers[each.key].id]
  provision_vm_agent  = true
  automatic_updates_enabled = true
  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Premium_LRS"
    disk_size_gb          = each.value.os_gb
  }
  source_image_reference {
    publisher = "MicrosoftWindowsServer"
    offer     = "WindowsServer"
    sku       = "2022-datacenter-g2"
    version   = "latest"
  }
  boot_diagnostics {}
}

resource "azurerm_managed_disk" "exchange_data" {
  name                 = "${var.prefix}-exchange-data"
  location             = azurerm_resource_group.lab.location
  resource_group_name  = azurerm_resource_group.lab.name
  storage_account_type = "Premium_LRS"
  create_option        = "Empty"
  disk_size_gb         = 256
}

resource "azurerm_virtual_machine_data_disk_attachment" "exchange_data" {
  managed_disk_id    = azurerm_managed_disk.exchange_data.id
  virtual_machine_id = azurerm_windows_virtual_machine.servers["EXCH01"].id
  lun                = 0
  caching            = "None"
}

output "vm_names" { value = [for name in ["DC01", "SYNC01", "EXCH01"] : "${var.prefix}-${name}"] }
output "private_ips" { value = { dc = var.dc_ip, connect = var.connect_ip, exchange = var.exchange_ip } }
output "bastion_name" { value = azurerm_bastion_host.lab.name }
output "nat_public_ip" { value = azurerm_public_ip.nat.ip_address }
output "exchange_public_ip" { value = var.exchange_ingress_enabled ? azurerm_public_ip.exchange[0].ip_address : null }
