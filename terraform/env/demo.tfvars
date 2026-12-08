# Low-cost demo: fits an Azure free-trial quota of 4 vCPUs, and the workflow destroys it after the run.
environment                 = "demo"
gitops_environment          = "dev"           # sync the dev applications from k8s-argocd-gitops
system_node_vm_size         = "Standard_B2ms" # 2 vCPU / 8 GiB
user_node_vm_size           = "Standard_B2ms"
system_only_critical_addons = false # a single small node also runs the apps
user_node_min               = 0     # autoscaler adds a second node only if pods are pending
user_node_max               = 1
os_disk_type                = "Managed"
zones                       = []
vnet_address_space          = "10.40.0.0/16"
node_subnet_prefix          = "10.40.0.0/22"
