#!/bin/sh
# Deploy a tested Git revision to an already provisioned Azure sandbox.
set -eu
cd "$(dirname "$0")/.."
for dependency in az docker git terraform helm kubectl kubelogin openssl; do
  command -v "$dependency" >/dev/null || { echo "Missing $dependency" >&2; exit 1; }
done
if [ -n "$(git status --porcelain)" ]; then echo 'Deploy a clean checkout.' >&2; exit 1; fi
output() { terraform -chdir=infra/azure output -raw "$1"; }
registry=$(output registry)
name=$(output registry_name)
rg=$(output resource_group)
cluster=$(output cluster)
tag=$(git rev-parse --short=12 HEAD)
umask 077
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
export KUBECONFIG="$temp/config"
az aks get-credentials --file "$KUBECONFIG" --resource-group "$rg" --name "$cluster" --format exec
kubelogin convert-kubeconfig -l azurecli
az acr login --name "$name"
for component in users ledger gateway risk; do
  docker buildx build --platform linux/amd64 --push -t "$registry/$component:$tag" -f "$component/Dockerfile" .
done
sh scripts/secret.sh
sh scripts/chart.sh deploy --set-string registry="$registry" --set-string tag="$tag"
kubectl get pods -n payflow
