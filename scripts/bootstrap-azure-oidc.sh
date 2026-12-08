#!/usr/bin/env bash
# One-time setup, run in Azure Cloud Shell (Bash). It:
#   1. creates an Entra ID app that GitHub Actions can sign in as with OIDC (no secrets stored anywhere)
#   2. trusts only workflow runs from this repository's main branch
#   3. gives it Contributor + User Access Administrator on your subscription (needed for AKS role assignments)
#   4. creates the storage account that holds Terraform state
# At the end it prints the four values to add under GitHub → Settings → Secrets and variables → Actions → Variables.
set -euo pipefail

REPO="${REPO:-sudhi4devops/aks-terraform-gitops}"
LOCATION="${LOCATION:-qatarcentral}"
APP_NAME="${APP_NAME:-github-${REPO//\//-}}"
STATE_RG="rg-tfstate"
STATE_SA="${STATE_SA:-sttf$(head /dev/urandom | tr -dc a-z0-9 | head -c 10)}"

SUB_ID=$(az account show --query id -o tsv)
TENANT_ID=$(az account show --query tenantId -o tsv)

echo ">> Entra ID application for GitHub OIDC"
APP_ID=$(az ad app create --display-name "$APP_NAME" --query appId -o tsv)
az ad sp create --id "$APP_ID" --output none 2>/dev/null || true
SP_ID=$(az ad sp show --id "$APP_ID" --query id -o tsv)

az ad app federated-credential create --id "$APP_ID" --parameters "{
  \"name\": \"github-main\",
  \"issuer\": \"https://token.actions.githubusercontent.com\",
  \"subject\": \"repo:${REPO}:ref:refs/heads/main\",
  \"audiences\": [\"api://AzureADTokenExchange\"]
}" --output none

echo ">> Role assignments on subscription $SUB_ID"
for role in "Contributor" "User Access Administrator"; do
  az role assignment create --assignee-object-id "$SP_ID" --assignee-principal-type ServicePrincipal \
    --role "$role" --scope "/subscriptions/$SUB_ID" --output none
done

echo ">> Terraform state storage ($STATE_SA)"
az group create -n "$STATE_RG" -l "$LOCATION" --output none
az storage account create -n "$STATE_SA" -g "$STATE_RG" -l "$LOCATION" --sku Standard_LRS \
  --min-tls-version TLS1_2 --allow-blob-public-access false --output none
az storage container create -n tfstate --account-name "$STATE_SA" --auth-mode login --output none 2>/dev/null || \
  az storage container create -n tfstate --account-name "$STATE_SA" --output none
az role assignment create --assignee-object-id "$SP_ID" --assignee-principal-type ServicePrincipal \
  --role "Storage Blob Data Contributor" \
  --scope "$(az storage account show -n "$STATE_SA" -g "$STATE_RG" --query id -o tsv)" --output none

echo ">> Register resource providers AKS needs (takes a minute on new subscriptions)"
for ns in Microsoft.ContainerService Microsoft.OperationalInsights Microsoft.ContainerRegistry \
          Microsoft.ManagedIdentity Microsoft.Network Microsoft.OperationsManagement Microsoft.PolicyInsights; do
  az provider register --namespace "$ns" --output none
done

cat <<OUT

Add these as repository VARIABLES (not secrets) in GitHub:
  https://github.com/${REPO}/settings/variables/actions

  AZURE_CLIENT_ID        = ${APP_ID}
  AZURE_TENANT_ID        = ${TENANT_ID}
  AZURE_SUBSCRIPTION_ID  = ${SUB_ID}
  TFSTATE_STORAGE_ACCOUNT = ${STATE_SA}

Then run: Actions → demo-deploy → Run workflow.
OUT
