#!/usr/bin/env bash
# Deploys the replica domain controllers with the Azure CLI, from the Bicep or ARM template.
# Works locally (after `az login`) or in Azure Cloud Shell (Bash).
# For Terraform, follow Terraform/README.md.
#
# The VMs download the DSC archive from GitHub by default. Use -u to stage the local
# archive in a private storage account and have the VMs download from there instead.

set -euo pipefail

usage() {
  cat <<EOF
Usage: $(basename "$0") -g <resource-group> -l <location> [options]

  -g  Resource group name (created if it doesn't exist)
  -l  Location, e.g. eastus
  -t  Template to deploy: bicep (default) or arm
  -u  Upload the DSC archive to a storage account instead of using GitHub
  -s  Subscription name or ID (defaults to the current az account)
  -p  Parameters file (defaults to the one beside the template)
  -v  Validate only
  -w  What-if: preview changes without deploying
  -h  Show this help
EOF
}

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
resource_group=""
location=""
template="bicep"
subscription=""
parameters_file=""
mode="create"
upload=false

while getopts "g:l:t:s:p:uvwh" opt; do
  case "$opt" in
    g) resource_group="$OPTARG" ;;
    l) location="$OPTARG" ;;
    t) template="$OPTARG" ;;
    s) subscription="$OPTARG" ;;
    p) parameters_file="$OPTARG" ;;
    u) upload=true ;;
    v) mode="validate" ;;
    w) mode="what-if" ;;
    h) usage; exit 0 ;;
    *) usage; exit 1 ;;
  esac
done

if [[ -z "$resource_group" || -z "$location" ]]; then
  usage
  exit 1
fi

case "$template" in
  bicep)
    template_file="$script_dir/Bicep/azuredeploy.bicep"
    parameters_file="${parameters_file:-$script_dir/Bicep/azuredeploy.bicepparam}"
    ;;
  arm)
    template_file="$script_dir/ARM/azuredeploy.json"
    parameters_file="${parameters_file:-$script_dir/ARM/azuredeploy.parameters.json}"
    ;;
  *)
    echo "-t must be bicep or arm. For Terraform, see Terraform/README.md." >&2
    exit 1
    ;;
esac

if ! az account show --output none 2>/dev/null; then
  echo "Not signed in to Azure. Run 'az login' first." >&2
  exit 1
fi

if [[ -n "$subscription" ]]; then
  az account set --subscription "$subscription"
fi
echo "Subscription: $(az account show --query name --output tsv)"

if [[ "$upload" == true ]]; then
  staged="$("$script_dir/DSC/stage-dsc.sh" -l "$location")"
  eval "$staged"
fi

# A .bicepparam file reads DSC_ARTIFACTS_LOCATION and DSC_ARTIFACTS_SAS by itself.
# A JSON parameters file cannot, so the values are passed as overrides.
if [[ "$parameters_file" == *.bicepparam ]]; then
  parameters=("$parameters_file")
else
  parameters=("@$parameters_file")
  if [[ -n "${DSC_ARTIFACTS_LOCATION:-}" ]]; then
    parameters+=("_artifactsLocation=$DSC_ARTIFACTS_LOCATION")
    parameters+=("_artifactsLocationSasToken=${DSC_ARTIFACTS_SAS:-}")
  fi
fi
echo "DSC archive: ${DSC_ARTIFACTS_LOCATION:-from the parameters file (GitHub by default)}"

if [[ "$(az group exists --name "$resource_group")" != "true" ]]; then
  echo "Creating resource group $resource_group in $location"
  az group create --name "$resource_group" --location "$location" --output none
fi

deployment_name="azuredeploy-$(date -u +%m%d-%H%M)"

case "$mode" in
  validate)
    az deployment group validate \
      --resource-group "$resource_group" \
      --template-file "$template_file" \
      --parameters "${parameters[@]}" \
      --output none
    echo "Template is valid."
    ;;
  what-if)
    az deployment group what-if \
      --resource-group "$resource_group" \
      --template-file "$template_file" \
      --parameters "${parameters[@]}"
    ;;
  create)
    echo "Starting deployment $deployment_name (domain controller promotion can take 30+ minutes)"
    az deployment group create \
      --name "$deployment_name" \
      --resource-group "$resource_group" \
      --template-file "$template_file" \
      --parameters "${parameters[@]}" \
      --query "properties.outputs.domainControllers.value" \
      --output table
    ;;
esac
