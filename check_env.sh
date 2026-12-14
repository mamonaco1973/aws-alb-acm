#!/bin/bash
# ==============================================================================
# check_env.sh — confirm tools, AWS login and the domain's DNS
#
# The manual steps work at any DNS host, so all the lab needs by default is
# a domain with public DNS that you can add records to. AUTO_VALIDATE=1 is
# stricter: Terraform writes the records in Route 53, so the domain must be
# delegated to a hosted zone in this account (a freshly registered domain
# only is once the registrar's name servers match the zone's).
# ==============================================================================

source "$(dirname "$0")/lab.env"
source "$(dirname "$0")/dns.sh"

echo "NOTE: Validating that required commands are found in your PATH."
commands=("aws" "terraform" "jq" "openssl" "curl" "dig")

all_found=true
for cmd in "${commands[@]}"; do
  if ! command -v "$cmd" &> /dev/null; then
    echo "ERROR: $cmd is not found in the current PATH."
    all_found=false
  else
    echo "NOTE: $cmd is found in the current PATH."
  fi
done

if [ "$all_found" = true ]; then
  echo "NOTE: All required commands are available."
else
  echo "ERROR: One or more commands are missing."
  exit 1
fi

echo "NOTE: Checking AWS cli connection."

if ! aws sts get-caller-identity --query "Account" --output text > /dev/null; then
  echo "ERROR: Failed to connect to AWS. Please check your credentials and environment variables."
  exit 1
fi
echo "NOTE: Successfully logged into AWS."

# ------------------------------------------------------------------------------
# The domain's DNS -- Route 53 only for AUTO_VALIDATE=1
# ------------------------------------------------------------------------------

echo "NOTE: Checking public DNS for ${ZONE_NAME}."

ns=$(zone_ns)
if [[ -z "${ns}" ]]; then
  echo "ERROR: Public DNS has no name servers for ${ZONE_NAME}."
  echo "       The lab needs a domain whose public DNS you can add records to."
  exit 1
fi

zone_id=$(r53_zone_id)
if r53_serves "${zone_id}"; then
  echo "NOTE: ${ZONE_NAME} is served by Route 53 hosted zone ${zone_id}."
elif [[ "${TF_VAR_auto_validate:-false}" == "true" ]]; then
  echo "ERROR: AUTO_VALIDATE=1 needs ${ZONE_NAME} delegated to a Route 53"
  echo "       hosted zone in this account; Terraform writes the records there."
  echo "       Public DNS: ${ns}. Use the manual steps instead."
  exit 1
else
  echo "NOTE: ${ZONE_NAME} is served by ${ns}, not by Route 53 in this"
  echo "      account. Add the manual steps' records at that DNS host."
fi
