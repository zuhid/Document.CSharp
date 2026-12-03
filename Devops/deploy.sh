#!/bin/bash

# Provisions the Zuhid.Document infrastructure in Devops/Bicep.
#
# Same shape as scripts.sh -- variables and functions at the top, calls in the execute
# block at the bottom -- with one deliberate difference: every call down there stays
# commented out, including `clear`. This file deploys to Azure, so running it by
# accident must do nothing at all. Uncomment exactly the line you want, then run it.

################################################## variables ##################################################
# Resolved from the script's own path rather than $PWD: this file sits one level below
# the repository root, so a relative "Devops/Bicep" would only work when invoked from
# the root. BASH_SOURCE (not $0) so the paths are still right when the file is sourced.
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bicep_dir="$script_dir/Bicep"
bicep_resource_group_prefix="rg-zuhid-document"
# Only used when a resource group has to be created; existing groups keep their region.
bicep_location="eastus"

################################################## functions ##################################################

# Compiles main.bicep and one environment's parameter file. Touches nothing in Azure,
# so it needs no login -- this is the check to run before a deployment.
build_bicep() {
  environment="${1:-dev}"
  # Bicep is not bundled with the az CLI; `az bicep install` fetches it once.
  az bicep build --file "$bicep_dir/main.bicep" --stdout > /dev/null || return 1
  az bicep build-params --file "$bicep_dir/main.$environment.bicepparam" --stdout > /dev/null || return 1
  echo "Compiled $bicep_dir/main.bicep with main.$environment.bicepparam"
}

# Deploys the infrastructure for one environment: dev | test | prod.
# Prints a what-if diff and waits for confirmation before changing anything.
deploy_bicep() {
  environment="${1:-dev}"
  resource_group="${2:-$bicep_resource_group_prefix-$environment}"
  location="${3:-$bicep_location}"
  build_bicep "$environment" || return 1
  az group create --name "$resource_group" --location "$location" --output none || return 1
  # No --template-file: the .bicepparam file names its own template in its `using`
  # line, and the az CLI rejects both being passed together.
  # Deployment names are kept in the resource group's history forever and must be
  # unique, so the name is time-stamped rather than fixed.
  az deployment group create \
    --name "document-$environment-$(date -u +%Y%m%d-%H%M%S)" \
    --resource-group "$resource_group" \
    --parameters "$bicep_dir/main.$environment.bicepparam" \
    --query properties.outputs \
    --confirm-with-what-if
}

################################################## execute ##################################################
# clear
# build_bicep dev
deploy_bicep dev
