#!/bin/bash
# ==============================================================================
# apply.sh — build the ALB + ACM DNS validation lab
#
# One terraform apply builds everything and nothing waits: the VPC, the
# NAT gateway, the backend, the ALB with a self-signed certificate on :443
# and a redirect on :80, and an ACM certificate request that stays in
# PENDING_VALIDATION. The script waits for the backend to pass the health
# check, then prints the three manual steps (steps.sh) with this lab's
# values filled in:
#
#   1  point <host>.<zone> at the ALB       -> browser says "Not secure"
#   2  publish the validation CNAME         -> ACM issues the certificate
#   3  swap the :443 listener's certificate -> browser shows the padlock
#
# Run ./validate.sh after step 3.
#
# AUTO_VALIDATE=1 ./apply.sh has Terraform do all three steps itself, the
# way you would normally do it when the zone is in Route 53, and runs
# validate.sh at the end.
#
# Idempotent: a rerun changes nothing, and ignore_changes on the listener
# keeps a certificate you swapped in by hand. Use one mode for the life of
# a deployment.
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

# ==============================================================================
# BUILD
# ==============================================================================

if [[ "${TF_VAR_auto_validate}" == "true" ]]; then
  echo "NOTE: Building the lab (AUTO_VALIDATE=1: Terraform also adds the"
  echo "      DNS records and puts the issued certificate on :443)."
else
  echo "NOTE: Building the lab with a self-signed certificate on :443."
fi

cd 01-alb
terraform init
terraform apply -auto-approve

alb_dns=$(terraform output -raw alb_dns_name)
tg_arn=$(terraform output -raw target_group_arn)
cd ..

# ==============================================================================
# WAIT FOR THE BACKEND
# ==============================================================================
#
# A healthy target proves NGINX finished its user data and that the ALB
# can reach it, so step 1 shows a working page straight away. The waiter
# polls for up to 10 minutes.
# ==============================================================================

echo "NOTE: Waiting for the backend to pass the ALB health check."

if ! aws elbv2 wait target-in-service --target-group-arn "${tg_arn}"; then
  echo "ERROR: The target group has no healthy target."
  aws elbv2 describe-target-health --target-group-arn "${tg_arn}" \
    --query "TargetHealthDescriptions[].TargetHealth" --output table
  exit 1
fi

if [[ "${TF_VAR_auto_validate}" == "true" ]]; then
  ./validate.sh
  exit 0
fi

# ==============================================================================
# THE MANUAL STEPS
# ==============================================================================

echo "NOTE: Lab built. The ALB answers at https://${alb_dns}/"
echo "NOTE: (self-signed: expect a certificate warning)."
./steps.sh
