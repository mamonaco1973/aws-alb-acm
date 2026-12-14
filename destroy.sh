#!/bin/bash
# ==============================================================================
# destroy.sh — tear down the ALB + ACM DNS validation lab
#
# Order matters: the :443 listener first, because ACM refuses to delete a
# certificate that a listener still uses; then the rest of the lab and the
# certificate; then the validation record, if it was added by hand
# (Terraform deletes the one it created with AUTO_VALIDATE=1).
#
# The hand-made record has to go too. ACM gives the same validation CNAME
# to every certificate this account requests for the same name, so a
# leftover record would make the next run's certificate validate at once
# and the manual step would have nothing to show.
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

# ==============================================================================
# PHASE 2: THE HTTPS LISTENER
# ==============================================================================
#
# Skipped when it was never built. Its certificate lookup only finds an
# ISSUED certificate, so a destroy after a run that stopped at the manual
# step would otherwise fail on that lookup.
# ==============================================================================

cd 02-https
terraform init
if [[ -n "$(terraform state list 2>/dev/null)" ]]; then
  echo "NOTE: Removing the :443 listener."
  terraform destroy -auto-approve
else
  echo "NOTE: 02-https has nothing deployed."
fi
cd ..

# ==============================================================================
# PHASE 1: THE LAB AND THE CERTIFICATE
# ==============================================================================

cd 01-alb
terraform init

rr_name=$(terraform output -raw validation_record_name 2>/dev/null || true)
zone_id=$(terraform output -raw zone_id 2>/dev/null || true)

if [[ -n "$(terraform state list 2>/dev/null)" ]]; then
  echo "NOTE: Destroying the ALB, the backend, the VPC and the certificate."
  # The variable only decides whether the record is Terraform's; the
  # state already knows, so any value works for a destroy.
  TF_VAR_auto_validate=false terraform destroy -auto-approve
else
  echo "NOTE: 01-alb has nothing deployed."
fi
cd ..

# ==============================================================================
# THE HAND-MADE VALIDATION RECORD
# ==============================================================================
#
# Route 53 deletes a record only when the request repeats it exactly (name,
# type, TTL and value), so the record is read back first and sent as is.
# ==============================================================================

if [[ -z "${rr_name}" || -z "${zone_id}" ]]; then
  echo "NOTE: No validation record name on file; nothing more to delete."
else
  record=$(aws route53 list-resource-record-sets \
    --hosted-zone-id "${zone_id}" \
    --start-record-name "${rr_name}" --start-record-type CNAME \
    --max-items 1 --output json \
    | jq -c --arg n "${rr_name,,}" \
      '.ResourceRecordSets[] | select((.Name | ascii_downcase) == $n
                                     and .Type == "CNAME")')

  if [[ -z "${record}" ]]; then
    echo "NOTE: Validation record ${rr_name} is already gone."
  else
    echo "NOTE: Deleting validation record ${rr_name}."
    aws route53 change-resource-record-sets --hosted-zone-id "${zone_id}" \
      --change-batch "$(jq -n --argjson r "${record}" \
        '{Changes: [{Action: "DELETE", ResourceRecordSet: $r}]}')" \
      > /dev/null
  fi
fi

echo "NOTE: Teardown complete."
