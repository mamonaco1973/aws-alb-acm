#!/bin/bash
# ==============================================================================
# apply.sh — build the ALB + ACM DNS validation lab
#
# 01-alb    requests the ACM certificate and builds everything else: VPC,
#           NAT gateway, backend, ALB, :80 redirect and alias record.
# (manual)  you publish the validation CNAME; this script prints it and
#           waits for ACM to issue the certificate.
# 02-https  puts the issued certificate on the ALB's :443 listener, then
#           the script waits for the health check and runs validate.sh.
#
# The manual step comes last because only the :443 listener needs the
# certificate: an ALB will not take one that is still PENDING_VALIDATION.
#
# AUTO_VALIDATE=1 ./apply.sh lets Terraform publish the record instead, the
# way you would normally do it when the zone is in Route 53.
#
# Idempotent: rerun it after a timeout, or once the record is in place, and
# it carries on from where it stopped. Use one mode for the life of a
# deployment: switching from AUTO_VALIDATE=1 back to manual makes Terraform
# delete the record it created.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

export AWS_DEFAULT_REGION="us-east-1"
# AWS_REGION, if set in the caller's shell, overrides AWS_DEFAULT_REGION.
export AWS_REGION="us-east-1"

# The zone and host names, shared by every script and both phases.
source ./lab.env

# How long to wait for ISSUED once the record is printed, in minutes.
VALIDATION_TIMEOUT_MIN="${VALIDATION_TIMEOUT_MIN:-60}"

if [[ "${AUTO_VALIDATE:-0}" == "1" ]]; then
  export TF_VAR_auto_validate=true
else
  export TF_VAR_auto_validate=false
fi

./check_env.sh

# ==============================================================================
# PHASE 1: THE CERTIFICATE REQUEST AND THE WHOLE LAB AROUND IT
# ==============================================================================

if [[ "${TF_VAR_auto_validate}" == "true" ]]; then
  echo "NOTE: Building the lab (AUTO_VALIDATE=1: Terraform adds the"
  echo "      validation record and waits for ISSUED)."
else
  echo "NOTE: Building the lab and requesting the certificate."
fi

cd 01-alb
terraform init
terraform apply -auto-approve

fqdn=$(terraform output -raw fqdn)
cert_arn=$(terraform output -raw certificate_arn)
zone_id=$(terraform output -raw zone_id)
rr_name=$(terraform output -raw validation_record_name)
rr_type=$(terraform output -raw validation_record_type)
rr_value=$(terraform output -raw validation_record_value)
tg_arn=$(terraform output -raw target_group_arn)
cd ..

cert_status() {
  aws acm describe-certificate --certificate-arn "${cert_arn}" \
    --query "Certificate.Status" --output text
}

# ==============================================================================
# THE MANUAL STEP: PUBLISH THE VALIDATION RECORD
# ==============================================================================
#
# The DNS check asks one of the zone's own name servers directly. A local
# resolver that looked the name up before the record existed can cache
# the "no such name" answer for as long as the zone's SOA allows (a day by
# default in Route 53), which would make the record look missing long
# after ACM has found it.
# ==============================================================================

status=$(cert_status)

if [[ "${status}" != "ISSUED" ]]; then
  ns=$(aws route53 get-hosted-zone --id "${zone_id}" \
    --query "DelegationSet.NameServers[0]" --output text)

  echo ""
  echo "============================================================"
  echo "ACM certificate for ${fqdn} is ${status}"
  echo "============================================================"
  echo ""
  echo "Add this record in the DNS for ${ZONE_NAME}:"
  echo ""
  echo "  Name:   ${rr_name}"
  echo "  Type:   ${rr_type}"
  echo "  Value:  ${rr_value}"
  echo ""
  echo "Route 53 console: Hosted zones > ${ZONE_NAME} > Create record."
  echo "Record name is the part before .${ZONE_NAME} (the console adds"
  echo "the zone), type CNAME, and the value as shown. Keep the record:"
  echo "ACM needs it again for every automatic renewal."
  echo ""
  echo "Check it yourself with:"
  echo "  dig +short CNAME ${rr_name} @${ns}"
  echo ""
  echo "NOTE: Waiting up to ${VALIDATION_TIMEOUT_MIN} minutes for ISSUED."

  want=$(tr '[:upper:]' '[:lower:]' <<<"${rr_value%.}")
  last_dns=""
  last_status=""
  deadline=$(( $(date +%s) + VALIDATION_TIMEOUT_MIN * 60 ))
  started=$(date +%s)

  while true; do
    got=$(dig +short CNAME "${rr_name}" @"${ns}" 2>/dev/null | head -n 1 || true)
    got=$(tr '[:upper:]' '[:lower:]' <<<"${got%.}")
    if [[ -z "${got}" ]]; then
      dns="record not found"
    elif [[ "${got}" == "${want}" ]]; then
      dns="record found"
    else
      dns="record has the wrong value (${got})"
    fi

    status=$(cert_status)
    elapsed=$(( ($(date +%s) - started) / 60 ))

    # One line per change, so the log reads as the story of the step.
    if [[ "${dns}" != "${last_dns}" || "${status}" != "${last_status}" ]]; then
      printf "NOTE: [%3dm] DNS: %-17s ACM: %s\n" "${elapsed}" "${dns}" "${status}"
      last_dns=${dns}
      last_status=${status}
    fi

    case "${status}" in
      ISSUED)
        break
        ;;
      FAILED|VALIDATION_TIMED_OUT|REVOKED|EXPIRED|INACTIVE)
        echo "ERROR: ACM reports ${status}. Run ./destroy.sh and start again."
        exit 1
        ;;
    esac

    if (( $(date +%s) >= deadline )); then
      echo "ERROR: Still ${status} after ${VALIDATION_TIMEOUT_MIN} minutes."
      echo "       Check the record above with dig, then rerun ./apply.sh."
      echo "       ACM keeps trying for 72 hours before it gives up."
      exit 1
    fi
    sleep 15
  done
fi

echo "NOTE: Certificate for ${fqdn} is ISSUED."

# ==============================================================================
# PHASE 2: THE HTTPS LISTENER
# ==============================================================================

echo "NOTE: Adding the :443 listener with the issued certificate."

cd 02-https
terraform init
terraform apply -auto-approve
cd ..

# ==============================================================================
# WAIT FOR THE BACKEND
# ==============================================================================
#
# A healthy target proves NGINX finished its user data and that the ALB
# can reach it. A target group only runs health checks once a listener
# uses it, so this has to wait for 02-https. The waiter polls for up to 10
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
