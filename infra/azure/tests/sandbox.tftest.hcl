mock_provider "azurerm" {
  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id = "00000000-0000-4000-9000-000000000001"
      object_id = "00000000-0000-4000-9000-000000000002"
    }
  }
}
variables {
  subscription_id = "00000000-0000-4000-9000-000000000003"
  name            = "payflowtest01"
  api_cidr        = "192.0.2.7/32"
}
run "isolated_sandbox" {
  command = plan
  assert {
    condition     = !azurerm_container_registry.images.admin_enabled && azurerm_kubernetes_cluster.wallet.local_account_disabled
    error_message = "Avoid static administrator credentials."
  }
  assert {
    condition     = azurerm_role_assignment.pull.role_definition_name == "AcrPull" && azurerm_kubernetes_cluster.wallet.default_node_pool[0].node_count == 1
    error_message = "Use one node with pull-only permissions."
  }
}
run "reject_open_api" {
  command = plan
  variables {
    api_cidr = "0.0.0.0/0"
  }
  expect_failures = [var.api_cidr]
}
