#!/bin/bash
# ==============================================================================
# destroy.sh — tear down the ALB + ACM DNS validation lab
#
# Terraform removes the lab and both certificates. The :443 listener goes
# before the requested certificate, which ACM insists on once the listener
# uses it. Terraform also removes the DNS records if it made them
# (AUTO_VALIDATE=1).
#
# The two records from the manual steps are then deleted with the CLI:
#
#   <host>.<zone>         step 1, the name pointing at the ALB
#   the validation CNAME  step 2
#
# The validation record has to go too. ACM gives the same validation CNAME
# to every certificate this account requests for the same name, so a
# leftover record would make the next run's certificate validate by itself
# and step 2 would have nothing to show.
#
# The hosted zone and its other records are never touched. Safe to rerun:
# each step skips what is already gone.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

export AWS_DEFAULT_REGION="us-east-1"
# AWS_REGION, if set in the caller's shell, overrides AWS_DEFAULT_REGION.
export AWS_REGION="us-east-1"

# Same names apply.sh used.
source ./lab.env

fqdn="${HOST_NAME}.${ZONE_NAME}"

# ==============================================================================
# THE LAB AND BOTH CERTIFICATES
# ==============================================================================

cd 01-alb
terraform init

# Read before the destroy: the record's name only exists in the state.
rr_name=$(terraform output -raw validation_record_name 2>/dev/null || true)

if [[ -n "$(terraform state list 2>/dev/null)" ]]; then
  echo "NOTE: Destroying the ALB, the backend, the VPC and the certificates."
  # The variable only decides which resources exist; the state already
  # knows, so any value works for a destroy.
  TF_VAR_auto_validate=false terraform destroy -auto-approve
else
  echo "NOTE: 01-alb has nothing deployed."
fi
cd ..

# ==============================================================================
# THE HAND-MADE RECORDS
# ==============================================================================
#
# Route 53 deletes a record only when the request repeats it exactly (name,
# type, TTL and value, or the alias target), so each record is read back
# first and sent as is.
# ==============================================================================

zone_id=$(aws route53 list-hosted-zones-by-name --dns-name "${ZONE_NAME}" \
  --query "HostedZones[?Name=='${ZONE_NAME}.' && Config.PrivateZone==\`false\`].Id | [0]" \
  --output text)

# ------------------------------------------------------------------------------
# find_record NAME TYPE
# ------------------------------------------------------------------------------
# Prints the record set as JSON, or nothing if there is none.
# ------------------------------------------------------------------------------

find_record() {
  local name=$1 type=$2
  aws route53 list-resource-record-sets --hosted-zone-id "${zone_id}" \
    --start-record-name "${name}" --start-record-type "${type}" \
    --max-items 1 --output json \
    | jq -c --arg n "${name,,}" --arg t "${type}" \
      '.ResourceRecordSets[]
       | select((.Name | ascii_downcase) == $n and .Type == $t)'
}

delete_record() {
  local record=$1
  aws route53 change-resource-record-sets --hosted-zone-id "${zone_id}" \
    --change-batch "$(jq -n --argjson r "${record}" \
      '{Changes: [{Action: "DELETE", ResourceRecordSet: $r}]}')" \
    > /dev/null
}

# ------------------------------------------------------------------------------
# Step 1's record: <host>.<zone>
# ------------------------------------------------------------------------------
# A CNAME or an alias A record, whichever was made. Deleted only if it
# points at a load balancer, so an unrelated record that happens to use
# the lab's name is left alone.
# ------------------------------------------------------------------------------

site_found=no
for type in CNAME A; do
  record=$(find_record "${fqdn}." "${type}")
  [[ -z "${record}" ]] && continue
  site_found=yes
  if grep -q "elb\.amazonaws\.com" <<<"${record}"; then
    echo "NOTE: Deleting ${type} record ${fqdn}."
    delete_record "${record}"
  else
    echo "WARN: ${fqdn} (${type}) does not point at a load balancer;"
    echo "      left in place."
  fi
done
if [[ "${site_found}" == "no" ]]; then
  echo "NOTE: Record ${fqdn} is already gone."
fi

# ------------------------------------------------------------------------------
# Step 2's record: the validation CNAME
# ------------------------------------------------------------------------------

if [[ -z "${rr_name}" ]]; then
  echo "NOTE: No validation record name on file; nothing more to delete."
else
  record=$(find_record "${rr_name}" CNAME)
  if [[ -z "${record}" ]]; then
    echo "NOTE: Validation record ${rr_name%.} is already gone."
  else
    echo "NOTE: Deleting validation record ${rr_name%.}."
    delete_record "${record}"
  fi
fi

echo "NOTE: Teardown complete."
