#!/bin/bash
# ==============================================================================
# destroy.sh — tear down the post-quantum TLS lab
#
# Terraform owns everything: the load balancers, the backend, the VPC, the
# ACM certificate and its validation records, and the log bucket
# (force_destroy empties it). The hosted zone itself and its other records
# are never touched.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

export AWS_DEFAULT_REGION="us-east-1"
# AWS_REGION, if set in the caller's shell, overrides AWS_DEFAULT_REGION.
export AWS_REGION="us-east-1"

# Same zone name apply.sh used.
source ./lab.env

echo "NOTE: Destroying the post-quantum TLS lab."

cd 01-lb
terraform init
terraform destroy -auto-approve
cd ..

echo "NOTE: Teardown complete."
