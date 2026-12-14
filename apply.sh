#!/bin/bash
# ==============================================================================
# apply.sh — build the ALB + ACM DNS validation lab
#
# One terraform apply builds everything: the ACM certificate request, the
# VPC, the NAT gateway, the backend, the ALB, its :80 redirect and the
# alias record. Only the :443 listener waits, because an ALB will not take
# a certificate that is still PENDING_VALIDATION. While Terraform waits,
# you publish the validation CNAME; this script prints it as soon as ACM
# has made it. Once ACM issues the certificate the listener goes on, the
# script waits for the health check and runs validate.sh.
#
# AUTO_VALIDATE=1 ./apply.sh lets Terraform publish the record instead, the
# way you would normally do it when the zone is in Route 53.
#
# Idempotent: if Terraform's 60-minute wait runs out, add the record and
# rerun; it carries on from where it stopped. Use one mode for the life of
# a deployment: switching from AUTO_VALIDATE=1 back to manual makes
# Terraform delete the record it created.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

export AWS_DEFAULT_REGION="us-east-1"
# AWS_REGION, if set in the caller's shell, overrides AWS_DEFAULT_REGION.
export AWS_REGION="us-east-1"

# The zone and host names, shared by every script and Terraform.
source ./lab.env

if [[ "${AUTO_VALIDATE:-0}" == "1" ]]; then
  export TF_VAR_auto_validate=true
else
  export TF_VAR_auto_validate=false
fi

./check_env.sh

fqdn="${HOST_NAME}.${ZONE_NAME}"

# ==============================================================================
# show_record: print the validation CNAME once ACM has made it
# ==============================================================================
#
# Runs in the background next to terraform apply, which has no way to show
# an output before it finishes, and the apply only finishes once the
# record is in place. It looks for a PENDING_VALIDATION certificate for
# the lab name, waits for ACM to attach the record to it (a few seconds
# after the request), prints it in one write so it cannot interleave with
# Terraform's own lines, and exits. A rerun against an already ISSUED
# certificate prints nothing; the script stops it when Terraform ends.
# ==============================================================================

show_record() {
  local arn="" rr="" name value ns

  while [[ -z "${rr}" ]]; do
    sleep 5
    arn=$(aws acm list-certificates \
      --certificate-statuses PENDING_VALIDATION \
      --query "CertificateSummaryList[?DomainName=='${fqdn}'].CertificateArn | [0]" \
      --output text 2>/dev/null || true)
    [[ -z "${arn}" || "${arn}" == "None" ]] && continue

    rr=$(aws acm describe-certificate --certificate-arn "${arn}" \
      --query "Certificate.DomainValidationOptions[0].ResourceRecord" \
      --output json 2>/dev/null || true)
    [[ "${rr}" == "null" ]] && rr=""
  done

  name=$(jq -r '.Name' <<<"${rr}")
  value=$(jq -r '.Value' <<<"${rr}")
  ns=$(aws route53 list-hosted-zones-by-name --dns-name "${ZONE_NAME}" \
    --query "HostedZones[0].Id" --output text 2>/dev/null \
    | xargs -I{} aws route53 get-hosted-zone --id {} \
      --query "DelegationSet.NameServers[0]" --output text 2>/dev/null \
    || true)

  printf '%s\n' \
    "" \
    "============================================================" \
    "ACM certificate for ${fqdn} is PENDING_VALIDATION" \
    "============================================================" \
    "" \
    "Add this record in the DNS for ${ZONE_NAME}:" \
    "" \
    "  Name:   ${name}" \
    "  Type:   CNAME" \
    "  Value:  ${value}" \
    "" \
    "Route 53 console: Hosted zones > ${ZONE_NAME} > Create record." \
    "Record name is the part before .${ZONE_NAME} (the console" \
    "adds the zone). Keep the record: ACM renews with it." \
    "" \
    "Check it (asks the zone's own name server):" \
    "  dig +short CNAME ${name} @${ns}" \
    "" \
    "Terraform holds the :443 listener until ACM says ISSUED." \
    "============================================================" \
    ""
}

# ==============================================================================
# BUILD
# ==============================================================================

if [[ "${TF_VAR_auto_validate}" == "true" ]]; then
  echo "NOTE: Building the lab (AUTO_VALIDATE=1: Terraform adds the"
  echo "      validation record)."
else
  echo "NOTE: Building the lab. Add the validation record when it appears."
  show_record &
  watcher=$!
  trap 'kill "${watcher}" 2>/dev/null || true' EXIT
fi

cd 01-alb
terraform init
terraform apply -auto-approve

tg_arn=$(terraform output -raw target_group_arn)
cd ..

# ==============================================================================
# WAIT FOR THE BACKEND
# ==============================================================================
#
# A healthy target proves NGINX finished its user data and that the ALB
# can reach it. A target group only runs health checks once a listener
# forwards to it, and only :443 does. The waiter polls for up to 10
# minutes.
# ==============================================================================

echo "NOTE: Waiting for the backend to pass the ALB health check."

if ! aws elbv2 wait target-in-service --target-group-arn "${tg_arn}"; then
  echo "ERROR: The target group has no healthy target."
  aws elbv2 describe-target-health --target-group-arn "${tg_arn}" \
    --query "TargetHealthDescriptions[].TargetHealth" --output table
  exit 1
fi

# ==============================================================================
# VALIDATE
# ==============================================================================

./validate.sh
