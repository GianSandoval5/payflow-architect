variable "subscription_id" {
  type        = string
  description = "Azure subscription for this sandbox."
  validation {
    condition     = can(regex("^[0-9a-fA-F-]{36}$", var.subscription_id))
    error_message = "Set an Azure subscription UUID."
  }
}
variable "name" {
  type        = string
  description = "Globally unique prefix for your registry."
  validation {
    condition     = can(regex("^[a-z][a-z0-9]{5,18}$", var.name))
    error_message = "Use 6–19 lowercase letters or digits starting with a letter."
  }
}
variable "location" {
  type    = string
  default = "eastus2"
}
variable "vm_size" {
  type    = string
  default = "Standard_D4s_v5"
}
variable "api_cidr" {
  type        = string
  description = "Public IPv4 network allowed to access the AKS API."
  validation {
    condition     = can(cidrnetmask(var.api_cidr)) && try(tonumber(split("/", var.api_cidr)[1]) >= 24, false)
    error_message = "Use a restricted IPv4 range from /24 to /32."
  }
}

data "azurerm_client_config" "current" {}
resource "azurerm_resource_group" "demo" {
  name     = "rg-${var.name}"
  location = var.location
  tags     = { project = "payflow", environment = "sandbox" }
}

resource "azurerm_container_registry" "images" {
  name                = "${var.name}images"
  location            = azurerm_resource_group.demo.location
  resource_group_name = azurerm_resource_group.demo.name
  sku                 = "Basic"
  admin_enabled       = false
}

resource "azurerm_kubernetes_cluster" "wallet" {
  name                              = "aks-${var.name}"
  location                          = azurerm_resource_group.demo.location
  resource_group_name               = azurerm_resource_group.demo.name
  dns_prefix                        = var.name
  sku_tier                          = "Free"
  local_account_disabled            = true
  role_based_access_control_enabled = true
  oidc_issuer_enabled               = true
  workload_identity_enabled         = true
  azure_active_directory_role_based_access_control {
    tenant_id          = data.azurerm_client_config.current.tenant_id
    azure_rbac_enabled = true
  }
  api_server_access_profile {
    authorized_ip_ranges = [var.api_cidr]
  }
  default_node_pool {
    name       = "system"
    vm_size    = var.vm_size
    node_count = 1
    os_sku     = "Ubuntu"
    upgrade_settings {
      max_surge = "1"
    }
  }
  identity {
    type = "SystemAssigned"
  }
  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_policy      = "azure"
    load_balancer_sku   = "standard"
  }
}
resource "azurerm_role_assignment" "pull" {
  scope                            = azurerm_container_registry.images.id
  role_definition_name             = "AcrPull"
  principal_id                     = azurerm_kubernetes_cluster.wallet.kubelet_identity[0].object_id
  skip_service_principal_aad_check = true
}
resource "azurerm_role_assignment" "push" {
  scope                = azurerm_container_registry.images.id
  role_definition_name = "AcrPush"
  principal_id         = data.azurerm_client_config.current.object_id
}
resource "azurerm_role_assignment" "deploy" {
  scope                = azurerm_kubernetes_cluster.wallet.id
  role_definition_name = "Azure Kubernetes Service RBAC Cluster Admin"
  principal_id         = data.azurerm_client_config.current.object_id
}
output "registry" {
  value = azurerm_container_registry.images.login_server
}
output "registry_name" {
  value = azurerm_container_registry.images.name
}
output "resource_group" {
  value = azurerm_resource_group.demo.name
}
output "cluster" {
  value = azurerm_kubernetes_cluster.wallet.name
}
