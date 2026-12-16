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
| Secrets | Key Vault **CSI driver** with rotation | Secrets mounted from Key Vault |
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

## CI/CD

GitHub Actions runs `fmt`, `validate`, **tflint** (with the azurerm ruleset), **checkov**, and `helm lint` on every
push. A manual `workflow_dispatch` runs plan + apply for the chosen environment through a protected GitHub
environment, authenticating with **OIDC**.

## Cost estimate on pull requests

When a pull request changes the Terraform code, `.github/workflows/cost-estimate.yml` runs
[Infracost](https://www.infracost.io) on the base branch and on the pull request, then comments the
**monthly cost difference**. `infracost.yml` sets which environments are priced: `dev` and `prod`.

**Setup (once):** create a free Infracost API key, then add it as a repository **secret** named
`INFRACOST_API_KEY` (Settings → Secrets and variables → Actions → Secrets). Without the secret the job
skips the estimate and still passes. It is always skipped for forks and Dependabot, which cannot read the secret.

**Reading the comment:**

- Look at the **difference** first. It is what merging would add to (or remove from) the monthly bill at list price.
- Check `dev` and `prod` separately. The same change can cost far more in `prod`, which has larger VMs and more nodes.
- An increase is not a failure. Ask whether it is expected and explained in the pull request.
- No difference does not always mean free. Usage-based charges, such as Log Analytics ingestion and network
  traffic, depend on real use and are not known from the code.
- Both node pools autoscale, so the real bill moves with the node count. Treat the total as an estimate, not a ceiling.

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
