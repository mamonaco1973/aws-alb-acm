#!/bin/bash
# ==============================================================================
# logs.sh — AWS's own record of each client handshake
#
# The ALB's connection logs and the NLB's access logs both carry
# tls_keyexchange: the key exchange the load balancer negotiated with the
# client. This pulls the logs from the lab bucket and prints the most
# recent handshakes per listener port.
#
#   ALB connection log:  2 client_ip, 4 listener_port, 5 tls_protocol,
#                        13 tls_keyexchange
#   NLB access log:      6 client ip:port, 7 destination ip:port,
#                        16 tls_protocol_version, 17 tls_keyexchange
#
# Values read like x25519 or X25519MLKEM768; "-" means the handshake did not
# finish. Internet scanners find the listeners within minutes, so the client
# column tells your own tests apart from their TLS 1.0-1.2 probes.
#
# Both load balancers write a file about every 5 minutes; run validate.sh,
# wait, then run this.
#
#   ./logs.sh        last 20 handshakes per load balancer
#   ./logs.sh -v     also print one raw line of each log
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

export AWS_DEFAULT_REGION="us-east-1"
export AWS_REGION="us-east-1"

verbose=false
[[ "${1:-}" == "-v" ]] && verbose=true

bucket=$(terraform -chdir=01-lb output -raw log_bucket)

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

for lb in alb nlb; do
  aws s3 cp "s3://${bucket}/${lb}/" "${work}/${lb}/" --recursive \
    --exclude "*" --include "*.log.gz" --quiet
done

echo ""
echo "============================================================"
echo "Post-Quantum TLS Lab - Load Balancer Logs"
echo "============================================================"

# ------------------------------------------------------------------------------
# ALB connection logs
# ------------------------------------------------------------------------------

echo ""
echo "ALB connection logs (s3://${bucket}/alb/)"
echo ""

alb_lines=$(find "${work}/alb" -name "*.log.gz" -exec zcat {} + 2>/dev/null | sort || true)

if [[ -z "${alb_lines}" ]]; then
  echo "NOTE: No ALB connection logs yet. Try again in a few minutes."
else
  ${verbose} && { echo "Raw: $(head -n 1 <<<"${alb_lines}")"; echo ""; }
  printf "%-28s %-16s %-5s %-8s %s\n" "Time" "Client" "Port" "Protocol" "Key exchange"
  awk '{ printf "%-28s %-16s %-5s %-8s %s\n", $1, $2, $4, $5, $13 }' <<<"${alb_lines}" | tail -n 20
fi

# ------------------------------------------------------------------------------
# NLB access logs
# ------------------------------------------------------------------------------

echo ""
echo "NLB access logs (s3://${bucket}/nlb/)"
echo ""

nlb_lines=$(find "${work}/nlb" -name "*.log.gz" -exec zcat {} + 2>/dev/null \
  | grep -v '^#' | sort -k3 || true)

if [[ -z "${nlb_lines}" ]]; then
  echo "NOTE: No NLB access logs yet. Try again in a few minutes."
else
  ${verbose} && { echo "Raw: $(head -n 1 <<<"${nlb_lines}")"; echo ""; }
  printf "%-28s %-16s %-5s %-8s %s\n" "Time" "Client" "Port" "Protocol" "Key exchange"
  awk '{ split($6, c, ":"); n = split($7, d, ":");
         printf "%-28s %-16s %-5s %-8s %s\n", $3, c[1], d[n], $16, $17 }' \
    <<<"${nlb_lines}" | tail -n 20
fi
echo ""
