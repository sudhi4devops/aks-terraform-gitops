output "cluster_name" {
  description = "AKS cluster name"
  value       = azurerm_kubernetes_cluster.this.name
}

output "resource_group_name" {
  description = "Resource group holding the cluster"
  value       = azurerm_resource_group.this.name
}

output "acr_login_server" {
  description = "Container registry login server"
  value       = azurerm_container_registry.this.login_server
}

output "oidc_issuer_url" {
  description = "OIDC issuer used for workload identity federation"
  value       = azurerm_kubernetes_cluster.this.oidc_issuer_url
}

output "get_credentials" {
  description = "Command to fetch kubeconfig"
  value       = "az aks get-credentials -g ${azurerm_resource_group.this.name} -n ${azurerm_kubernetes_cluster.this.name}"
}
