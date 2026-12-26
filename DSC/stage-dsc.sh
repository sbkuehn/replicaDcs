#!/usr/bin/env bash
# Copies DSC/promote-adds.zip to a private storage container, then prints the export
# commands that point the ARM, Bicep, and Terraform deployments at that copy.
#
#   eval "$(./DSC/stage-dsc.sh -l eastus)"
#
# Progress goes to stderr, so only the export commands reach eval.

set -euo pipefail

usage() {
  cat >&2 <<EOF
Usage: eval "\$($(basename "$0") -l <location> [options])"

  -l  Location for the storage account, e.g. eastus
  -g  Resource group for the storage account (default: ARM_Deploy_Staging)
  -a  Storage account name (default: stage + part of the subscription ID)
  -c  Container name (default: dsc-artifacts)
  -e  Hours until the SAS token expires (default: 4)
  -b  Rebuild promote-adds.zip first (requires PowerShell 7)
  -h  Show this help
EOF
}

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
archive="$script_dir/promote-adds.zip"
blob_name="DSC/promote-adds.zip"
location=""
resource_group="ARM_Deploy_Staging"
account=""
container="dsc-artifacts"
hours=4
rebuild=false

while getopts "l:g:a:c:e:bh" opt; do
  case "$opt" in
    l) location="$OPTARG" ;;
    g) resource_group="$OPTARG" ;;
    a) account="$OPTARG" ;;
    c) container="$OPTARG" ;;
    e) hours="$OPTARG" ;;
    b) rebuild=true ;;
    h) usage; exit 0 ;;
    *) usage; exit 1 ;;
  esac
done

if [[ -z "$location" ]]; then
  usage
  exit 1
fi
if ! [[ "$hours" =~ ^[1-9][0-9]*$ ]]; then
  echo "-e must be a whole number of hours." >&2
  exit 1
fi

if [[ "$rebuild" == true ]]; then
  if ! command -v pwsh >/dev/null; then
    echo "PowerShell 7 (pwsh) is required to rebuild the archive." >&2
    exit 1
  fi
  pwsh -NoProfile -File "$script_dir/Build-DscArchive.ps1" >&2
elif command -v unzip >/dev/null && \
     ! unzip -p "$archive" promote-adds.ps1 | cmp -s - "$script_dir/promote-adds.ps1"; then
  echo "Warning: promote-adds.ps1 differs from the copy in promote-adds.zip. Use -b to rebuild." >&2
fi

if ! subscription_id="$(az account show --query id --output tsv 2>/dev/null)"; then
  echo "Not signed in to Azure. Run 'az login' first." >&2
  exit 1
fi

if [[ -z "$account" ]]; then
  compact_id="${subscription_id//-/}"
  account="stage${compact_id:0:19}"
fi

if [[ -z "$(az storage account list --query "[?name=='$account'].name" --output tsv)" ]]; then
  echo "Creating storage account $account in $resource_group" >&2
  if [[ "$(az group exists --name "$resource_group")" != "true" ]]; then
    az group create --name "$resource_group" --location "$location" --output none
  fi
  az storage account create \
    --name "$account" \
    --resource-group "$resource_group" \
    --location "$location" \
    --sku Standard_LRS \
    --kind StorageV2 \
    --min-tls-version TLS1_2 \
    --allow-blob-public-access false \
    --output none
fi

# The Azure CLI reads these two variables, which keeps the key off the command line.
AZURE_STORAGE_ACCOUNT="$account"
AZURE_STORAGE_KEY="$(az storage account keys list --account-name "$account" --query "[0].value" --output tsv)"
export AZURE_STORAGE_ACCOUNT AZURE_STORAGE_KEY

az storage container create --name "$container" --output none
echo "Uploading $blob_name to $account/$container" >&2
az storage blob upload --container-name "$container" --name "$blob_name" \
  --file "$archive" --overwrite --no-progress --output none

# GNU date first, then the BSD date that ships with macOS.
expiry="$(date -u -d "+$hours hours" '+%Y-%m-%dT%H:%MZ' 2>/dev/null || date -u -v+"$hours"H '+%Y-%m-%dT%H:%MZ')"
sas="?$(az storage blob generate-sas --container-name "$container" --name "$blob_name" \
  --permissions r --expiry "$expiry" --https-only --output tsv)"
endpoint="$(az storage account show --name "$account" --query primaryEndpoints.blob --output tsv)"
artifacts_location="${endpoint%/}/$container/"

echo "Staged. The read-only SAS token expires at $expiry." >&2

# ARM and Bicep read the first pair. Terraform reads the second.
printf 'export DSC_ARTIFACTS_LOCATION=%q\n' "$artifacts_location"
printf 'export DSC_ARTIFACTS_SAS=%q\n' "$sas"
printf 'export TF_VAR_artifacts_location=%q\n' "$artifacts_location"
printf 'export TF_VAR_artifacts_sas_token=%q\n' "$sas"
