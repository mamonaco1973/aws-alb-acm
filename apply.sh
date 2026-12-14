#!/bin/bash
# ==============================================================================
# apply.sh — build the post-quantum TLS lab
#
# 01-lb: VPC, ACM certificate, log bucket, one NGINX backend on Ubuntu
#        26.04, and an ALB and an NLB, each with a classic (443) and a
#        post-quantum (8443) TLS listener.
#
# The script waits for the backend to finish its bootstrap and for every
# target group to report healthy, then runs validate.sh.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

export AWS_DEFAULT_REGION="us-east-1"
# AWS_REGION, if set in the caller's shell, overrides AWS_DEFAULT_REGION.
export AWS_REGION="us-east-1"

# The hosted zone name, shared by check_env.sh and Terraform.
source ./lab.env

./check_env.sh

# ==============================================================================
# BUILD
# ==============================================================================

echo "NOTE: Building the load balancers, the backend and the log bucket."

cd 01-lb
terraform init
terraform apply -auto-approve

backend_id=$(terraform output -raw backend_instance_id)
target_group_arns=$(terraform output -json target_group_arns | jq -r '.[]')
cd ..

# ==============================================================================
# WAIT FOR THE BACKEND
# ==============================================================================
#
# User data installs NGINX and writes /var/lib/pq-tls/ready when it is up.
# SSM Run Command checks for that file; it also needs the SSM agent to have
# registered first.
# ==============================================================================

echo "NOTE: Waiting for backend ${backend_id} to start NGINX."

for i in $(seq 1 60); do
  cmd_id=$(aws ssm send-command \
    --instance-ids "${backend_id}" \
    --document-name "AWS-RunShellScript" \
    --parameters 'commands=["test -f /var/lib/pq-tls/ready && echo READY || (tail -n 1 /var/log/pq-tls-bootstrap.log; false)"]' \
    --query "Command.CommandId" --output text 2>/dev/null || true)

  if [[ -n "${cmd_id}" ]]; then
    sleep 5
    result=$(aws ssm get-command-invocation \
      --command-id "${cmd_id}" --instance-id "${backend_id}" \
      --query "StandardOutputContent" --output text 2>/dev/null || true)

    if [[ "${result}" == READY* ]]; then
      echo "NOTE: Backend ${backend_id} is ready."
      break
    fi
  fi

  if [[ $i -eq 60 ]]; then
    echo "ERROR: Backend ${backend_id} not ready after 15 minutes."
    echo "       Check /var/log/pq-tls-bootstrap.log through Session Manager."
    exit 1
  fi
  sleep 10
done

# ==============================================================================
# WAIT FOR THE TARGET GROUPS
# ==============================================================================
#
# Every target group has to report its target healthy, which proves each
# load balancer can reach the backend on the port it was given.
# ==============================================================================

for tg_arn in ${target_group_arns}; do
  tg_name=$(basename "$(dirname "${tg_arn}")")
  echo "NOTE: Waiting for target group ${tg_name} to report healthy."

  if ! aws elbv2 wait target-in-service --target-group-arn "${tg_arn}"; then
    echo "ERROR: Target group ${tg_name} has no healthy target."
    aws elbv2 describe-target-health --target-group-arn "${tg_arn}" \
      --query "TargetHealthDescriptions[].TargetHealth" --output table
    exit 1
  fi
done

# ==============================================================================
# VALIDATE
# ==============================================================================

./validate.sh
