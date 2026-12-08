variable "name" {
  description = "Cluster/platform name used as a prefix"
  type        = string
  default     = "platform"
}

variable "environment" {
  description = "Environment name"
  type        = string
  default     = "dev"
}

variable "location" {
  description = "Azure region"
  type        = string
  default     = "qatarcentral"
}

variable "kubernetes_version" {
  description = "AKS Kubernetes version"
  type        = string
  default     = "1.30"
}

variable "vnet_address_space" {
  description = "Address space for the AKS VNet"
  type        = string
  default     = "10.20.0.0/16"
}

variable "node_subnet_prefix" {
  description = "Subnet for AKS nodes"
  type        = string
  default     = "10.20.0.0/22"
}

variable "system_node_vm_size" {
  description = "VM size for the system node pool"
  type        = string
  default     = "Standard_D2s_v5"
}

variable "user_node_vm_size" {
  description = "VM size for the workload node pool"
  type        = string
  default     = "Standard_D4s_v5"
}

variable "user_node_min" {
  description = "Minimum nodes in the workload pool (autoscaler)"
  type        = number
  default     = 1
}

variable "user_node_max" {
  description = "Maximum nodes in the workload pool (autoscaler)"
  type        = number
  default     = 5
}

variable "admin_group_object_ids" {
  description = "Entra ID groups granted cluster-admin through Azure RBAC"
  type        = list(string)
  default     = []
}

variable "gitops_repo_url" {
  description = "Git repository Argo CD syncs application manifests from"
  type        = string
  default     = "https://github.com/sudhi4devops/k8s-argocd-gitops.git"
}

variable "argocd_chart_version" {
  description = "Argo CD Helm chart version"
  type        = string
  default     = "7.7.5"
}

variable "os_disk_type" {
  description = "Ephemeral (prod: faster, needs a VM size with a large enough cache) or Managed (small/cheap VM sizes)"
  type        = string
  default     = "Ephemeral"
}

variable "zones" {
  description = "Availability zones for node pools (empty list for regions/VM sizes without zone support)"
  type        = list(string)
  default     = ["1", "2", "3"]
}

variable "system_only_critical_addons" {
  description = "Reserve the system pool for critical add-ons only (true in prod; false lets a small demo run apps there)"
  type        = bool
  default     = true
}

variable "gitops_environment" {
  description = "Folder under argocd/apps/ that Argo CD syncs (defaults to the environment name)"
  type        = string
  default     = ""
}
