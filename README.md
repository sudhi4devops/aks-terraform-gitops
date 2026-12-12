# Production-Ready AKS with Terraform + GitOps Bootstrap

![terraform](https://github.com/sudhi4devops/aks-terraform-gitops/actions/workflows/terraform.yml/badge.svg)
![AKS](https://img.shields.io/badge/AKS-1.30-326CE5?logo=kubernetes)
![Argo CD](https://img.shields.io/badge/GitOps-Argo%20CD-EF7B4D?logo=argo)

Terraform that stands up an **Azure Kubernetes Service** platform the way it is run in production, then
**bootstraps Argo CD** so everything running on the cluster is managed from Git
([k8s-argocd-gitops](https://github.com/sudhi4devops/k8s-argocd-gitops)).

## Architecture

```mermaid
flowchart TB
  subgraph Azure["Resource group rg-platform-<env>-aks"]
    subgraph VNET["VNet 10.20.0.0/16"]
      subgraph AKS["AKS (Azure CNI Overlay + Cilium)"]
        SYS[system pool<br/>critical addons only · 3 zones]
        WRK[workload pool<br/>autoscale 1–5 · 3 zones]
        ARGO[Argo CD] --> ROOT[root app-of-apps]
      end
    end
    ACR[(Azure Container Registry)]
    LAW[(Log Analytics<br/>Container Insights)]
    MI[User-assigned identity]
  end
  GIT[(GitHub: k8s-argocd-gitops)] -->|pull & sync| ROOT
  AKS -->|AcrPull via kubelet identity| ACR
  AKS --> LAW
  POD[orders-api pod] -->|Workload Identity<br/>OIDC federation| KV[Key Vault]
```

## Platform features

| Area | Choice | Why |
|---|---|---|
| Networking | Azure CNI **Overlay** + **Cilium** data plane & network policy | Pod IPs don't consume VNet space; eBPF performance; NetworkPolicy enforcement |
| Node pools | Dedicated **system** pool (critical addons only) + autoscaling **workload** pool | Platform pods can't be starved by apps |
| Availability | Nodes across **3 availability zones**, `max_surge` 33% for upgrades | Survive a zone outage; faster, safer upgrades |
| Upgrades | `automatic_upgrade_channel = patch`, node image auto-upgrade, **weekly maintenance window** | Patched without surprise downtime |
| Identity | **Workload Identity** (OIDC issuer) + Entra ID **Azure RBAC** for kubectl | No secrets in pods; access via Entra groups |
| Registry | ACR with **AcrPull** role for the kubelet identity, admin user disabled | No image pull secrets |
| Secrets | Key Vault (RBAC) + **CSI driver** with rotation, read through **workload identity** | Secrets mounted from Key Vault, no stored credential |
| Governance | **Azure Policy** add-on | Enforce pod security baseline |
| Observability | Container Insights → Log Analytics (MSI auth) | Logs/metrics without keys |
| GitOps | Argo CD via Helm + **app-of-apps** root application | Cluster state = Git state, with self-heal and prune |

## Usage

```bash
cd terraform
terraform init
terraform plan  -var-file=env/dev.tfvars -out tfplan
terraform apply tfplan

$(terraform output -raw get_credentials)
kubectl get applications -n argocd
```

## Key Vault secrets in pods (workload identity)

`terraform/workload-identity-example.tf` creates an application Key Vault (RBAC mode) and a user-assigned
identity for orders-api that only holds **Key Vault Secrets User** on that vault. No password, client secret or
certificate is stored anywhere:

```mermaid
sequenceDiagram
  participant Pod as orders-api pod (SA orders-api)
  participant CSI as Key Vault CSI driver
  participant Entra as Entra ID
  participant KV as Key Vault
  Pod->>CSI: mount volume (SecretProviderClass orders-api-kv)
  CSI->>Entra: projected SA token (issuer = AKS OIDC issuer)
  Entra-->>CSI: access token for id-...-orders-api (federated credential match)
  CSI->>KV: get secret orders-db-connection
  KV-->>Pod: file /mnt/secrets-store/orders-db-connection (+ optional K8s Secret)
```

1. The **federated identity credential** trusts exactly `system:serviceaccount:orders-<env>:orders-api` from
   this cluster's OIDC issuer.
2. The ServiceAccount carries `azure.workload.identity/client-id` and the pod the
   `azure.workload.identity/use: "true"` label (already in k8s-argocd-gitops), so the webhook injects the token.
3. The CSI driver swaps that token for an Entra ID token and reads the secrets named in the SecretProviderClass,
   re-reading them on rotation (`secret_rotation_enabled`).

```bash
cd terraform
az keyvault secret set --vault-name "$(terraform output -raw key_vault_name)" \
  --name orders-db-connection --value "<connection string>"
export NAMESPACE=$(terraform output -raw orders_api_namespace) CLIENT_ID=$(terraform output -raw orders_api_client_id) \
       KEY_VAULT_NAME=$(terraform output -raw key_vault_name) TENANT_ID=$(terraform output -raw tenant_id)
envsubst < ../examples/keyvault-csi/secretproviderclass.yaml | kubectl apply -f -
```

Then mount it in the Deployment as shown in `examples/keyvault-csi/deployment-patch.yaml`.

## CI/CD

GitHub Actions runs `fmt`, `validate`, **tflint** (with the azurerm ruleset), **checkov**, and `helm lint` on every
push. A manual `workflow_dispatch` runs plan + apply for the chosen environment through a protected GitHub
environment, authenticating with **OIDC**.

## Live demo deployment (your own Azure subscription)

`.github/workflows/demo-deploy.yml` deploys a **low-cost demo cluster** (2× B2ms, fits a free-trial quota),
waits for Argo CD to sync the GitOps repo, **captures evidence**, keeps the cluster up so you can explore it in
the portal, then **destroys everything**.

1. **Once:** open [Azure Cloud Shell](https://shell.azure.com) (Bash) and run
   ```bash
   curl -sSL https://raw.githubusercontent.com/sudhi4devops/aks-terraform-gitops/main/scripts/bootstrap-azure-oidc.sh | bash
   ```
   It creates an OIDC trust for this repo (no secrets), role assignments and the Terraform state storage,
   then prints four values.
2. Add those as **repository variables**: Settings → Secrets and variables → Actions → Variables.
3. **Actions → demo-deploy → Run workflow.** Pick the region (default `qatarcentral`) and how long to keep it up.

Evidence produced by the run (kept 90 days, linkable):
- the job summary: cluster config, nodes, Argo CD applications, Azure resources;
- the `deployment-evidence` artifact: Terraform plan/apply logs, outputs, `az aks show`, pods, network policies.

Typical cost: AKS Free tier control plane + 1–2 B-series nodes for about an hour, a few US dollars at most.

## Cost notes

`dev` uses the Free control-plane tier and small node counts; `prod` switches to the **Standard (SLA)** tier
automatically (`sku_tier = var.environment == "prod" ? "Standard" : "Free"`).

## License

MIT
