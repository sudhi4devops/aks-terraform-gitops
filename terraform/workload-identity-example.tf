# Example: give a Kubernetes service account access to Key Vault without secrets,
# using workload identity federation against the cluster's OIDC issuer.
#
# Flow: the orders-api pod runs as ServiceAccount orders-api (annotated with the identity's client ID).
# The AKS workload identity webhook projects a signed service account token into the pod; the Key Vault
# CSI driver exchanges that token with Entra ID for an access token of the user-assigned identity below
# (trusted through the federated credential) and mounts the secrets listed in the SecretProviderClass.
# Nothing in the cluster or in Git stores a credential.

locals {
  # k8s-argocd-gitops deploys orders-api into orders-<env> (overlay namespace)
  orders_namespace = "orders-${coalesce(var.gitops_environment, var.environment)}"
}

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
  subject             = "system:serviceaccount:${local.orders_namespace}:orders-api"
}

# ---------- Key Vault for application secrets ----------
resource "azurerm_key_vault" "apps" {
  name                       = "kv-${substr(local.prefix, 0, 15)}-${random_string.suffix.result}"
  location                   = azurerm_resource_group.this.location
  resource_group_name        = azurerm_resource_group.this.name
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true # access through Azure RBAC roles, no access policies
  soft_delete_retention_days = 7
  purge_protection_enabled   = var.environment == "prod"
  tags                       = local.tags
}

# Read-only data-plane access to secrets, scoped to this vault only
resource "azurerm_role_assignment" "orders_api_kv_secrets_user" {
  scope                            = azurerm_key_vault.apps.id
  role_definition_name             = "Key Vault Secrets User"
  principal_id                     = azurerm_user_assigned_identity.orders_api.principal_id
  skip_service_principal_aad_check = true
}

# Lets whoever runs Terraform (a person or the CI identity) add and rotate secrets in the vault
resource "azurerm_role_assignment" "deployer_kv_secrets_officer" {
  scope                = azurerm_key_vault.apps.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = data.azurerm_client_config.current.object_id
}

output "orders_api_client_id" {
  description = "Annotate the orders-api ServiceAccount with this client ID"
  value       = azurerm_user_assigned_identity.orders_api.client_id
}

output "orders_api_namespace" {
  description = "Namespace the federated credential trusts for the orders-api ServiceAccount"
  value       = local.orders_namespace
}

output "key_vault_name" {
  description = "Key Vault holding application secrets (keyvaultName in the SecretProviderClass)"
  value       = azurerm_key_vault.apps.name
}

output "key_vault_uri" {
  description = "Key Vault URI"
  value       = azurerm_key_vault.apps.vault_uri
}

output "tenant_id" {
  description = "Entra ID tenant (tenantId in the SecretProviderClass)"
  value       = data.azurerm_client_config.current.tenant_id
}
