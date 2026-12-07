# Example: give a Kubernetes service account access to Key Vault without secrets,
# using workload identity federation against the cluster's OIDC issuer.

resource "azurerm_user_assigned_identity" "orders_api" {
  name                = "id-${local.prefix}-orders-api"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

resource "azurerm_federated_identity_credential" "orders_api" {
  name                = "orders-api-sa"
  resource_group_name = azurerm_resource_group.this.name
  parent_id           = azurerm_user_assigned_identity.orders_api.id
  audience            = ["api://AzureADTokenExchange"]
  issuer              = azurerm_kubernetes_cluster.this.oidc_issuer_url
  subject             = "system:serviceaccount:orders:orders-api"
}

output "orders_api_client_id" {
  description = "Annotate the orders-api ServiceAccount with this client ID"
  value       = azurerm_user_assigned_identity.orders_api.client_id
}
