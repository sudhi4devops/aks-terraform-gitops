data "azurerm_client_config" "current" {}

locals {
  prefix = "${var.name}-${var.environment}"
  tags = {
    environment = var.environment
    managed_by  = "terraform"
    workload    = "aks-platform"
  }
}

resource "azurerm_resource_group" "this" {
  name     = "rg-${local.prefix}-aks"
  location = var.location
  tags     = local.tags
}

# ---------- networking ----------
resource "azurerm_virtual_network" "this" {
  name                = "vnet-${local.prefix}-aks"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  address_space       = [var.vnet_address_space]
  tags                = local.tags
}

resource "azurerm_subnet" "nodes" {
  name                 = "snet-aks-nodes"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [var.node_subnet_prefix]
}

# ---------- observability ----------
resource "azurerm_log_analytics_workspace" "this" {
  name                = "law-${local.prefix}-aks"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = local.tags
}

# ---------- container registry ----------
resource "azurerm_container_registry" "this" {
  name                          = substr(replace("acr${local.prefix}${random_string.suffix.result}", "-", ""), 0, 50)
  location                      = azurerm_resource_group.this.location
  resource_group_name           = azurerm_resource_group.this.name
  sku                           = "Standard"
  admin_enabled                 = false
  public_network_access_enabled = true
  tags                          = local.tags
}

resource "random_string" "suffix" {
  length  = 5
  upper   = false
  special = false
}

# ---------- identity ----------
resource "azurerm_user_assigned_identity" "control_plane" {
  name                = "id-${local.prefix}-aks"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

resource "azurerm_role_assignment" "aks_network" {
  scope                = azurerm_subnet.nodes.id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.control_plane.principal_id
}

# ---------- cluster ----------
resource "azurerm_kubernetes_cluster" "this" {
  name                      = "aks-${local.prefix}"
  location                  = azurerm_resource_group.this.location
  resource_group_name       = azurerm_resource_group.this.name
  dns_prefix                = local.prefix
  kubernetes_version        = var.kubernetes_version
  sku_tier                  = var.environment == "prod" ? "Standard" : "Free"
  automatic_upgrade_channel = "patch"
  node_os_upgrade_channel   = "NodeImage"
  oidc_issuer_enabled       = true
  workload_identity_enabled = true
  azure_policy_enabled      = true
  local_account_disabled    = false
  tags                      = local.tags

  default_node_pool {
    name                         = "system"
    vm_size                      = var.system_node_vm_size
    vnet_subnet_id               = azurerm_subnet.nodes.id
    auto_scaling_enabled         = true
    min_count                    = 1
    max_count                    = 3
    os_disk_type                 = var.os_disk_type
    os_disk_size_gb              = var.os_disk_type == "Ephemeral" ? 64 : 30
    only_critical_addons_enabled = var.system_only_critical_addons
    zones                        = var.zones

    upgrade_settings {
      max_surge = "33%"
    }
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.control_plane.id]
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_policy      = "cilium"
    network_data_plane  = "cilium"
    pod_cidr            = "192.168.0.0/16"
    service_cidr        = "172.16.0.0/16"
    dns_service_ip      = "172.16.0.10"
    load_balancer_sku   = "standard"
  }

  azure_active_directory_role_based_access_control {
    azure_rbac_enabled     = true
    tenant_id              = data.azurerm_client_config.current.tenant_id
    admin_group_object_ids = var.admin_group_object_ids
  }

  oms_agent {
    log_analytics_workspace_id      = azurerm_log_analytics_workspace.this.id
    msi_auth_for_monitoring_enabled = true
  }

  key_vault_secrets_provider {
    secret_rotation_enabled = true
  }

  maintenance_window_auto_upgrade {
    frequency   = "Weekly"
    interval    = 1
    duration    = 4
    day_of_week = "Friday"
    start_time  = "02:00"
    utc_offset  = "+03:00"
  }

  depends_on = [azurerm_role_assignment.aks_network]
}

resource "azurerm_kubernetes_cluster_node_pool" "workload" {
  name                  = "workload"
  kubernetes_cluster_id = azurerm_kubernetes_cluster.this.id
  vm_size               = var.user_node_vm_size
  vnet_subnet_id        = azurerm_subnet.nodes.id
  auto_scaling_enabled  = true
  min_count             = var.user_node_min
  max_count             = var.user_node_max
  zones                 = var.zones
  node_labels = {
    "workload" = "apps"
  }
  tags = local.tags

  upgrade_settings {
    max_surge = "33%"
  }
}

# Kubelet identity can pull from ACR, no image pull secrets needed
resource "azurerm_role_assignment" "acr_pull" {
  scope                            = azurerm_container_registry.this.id
  role_definition_name             = "AcrPull"
  principal_id                     = azurerm_kubernetes_cluster.this.kubelet_identity[0].object_id
  skip_service_principal_aad_check = true
}

# ---------- GitOps bootstrap ----------
resource "helm_release" "argocd" {
  name             = "argocd"
  namespace        = "argocd"
  create_namespace = true
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.argocd_chart_version
  wait             = true

  values = [yamlencode({
    configs = {
      params = { "server.insecure" = false }
    }
    server = {
      service = { type = "ClusterIP" }
    }
  })]

  depends_on = [azurerm_kubernetes_cluster_node_pool.workload]
}

resource "helm_release" "argocd_root_app" {
  name      = "root-app"
  namespace = "argocd"
  chart     = "${path.module}/charts/root-app"

  set {
    name  = "repoURL"
    value = var.gitops_repo_url
  }

  set {
    name  = "environment"
    value = coalesce(var.gitops_environment, var.environment)
  }

  depends_on = [helm_release.argocd]
}
