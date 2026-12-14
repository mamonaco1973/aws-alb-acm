#!/bin/bash
# ==============================================================================
# validate.sh — classic versus post-quantum TLS on the ALB and the NLB
#
# Every test runs from this machine (OpenSSL 3.5+) in two parts:
#
#   Negotiated   openssl s_client's handshake with the listener: the TLS
#                version and the key exchange group the listener chose.
#   Backend hop  the page the backend returns through curl: the key exchange
#                on the backend's own connection, which is the load
#                balancer's connection to its target (hop 2 on the page).
#
# Tests, run against both load balancers unless marked:
#
#   1  443   client default     classic listener picks a classical group
#   2  8443  client default     post-quantum listener picks X25519MLKEM768
#   3  8443  X25519 only        a classical client still connects
#   4  443   ML-KEM only        the classic listener refuses the handshake
#   5  8443  TLS 1.2            hybrid key exchange is TLS 1.3 only
#
# The backend hop has to match the port, whatever the client offered:
# classical behind 443 (the backend offers only classical groups there),
# hybrid ML-KEM behind 8443. The backend's page also has to name the load
# balancer and port the test went through, so the demo page can be trusted
# on camera.
#
# Checks use the load balancers' AWS names with the lab name as SNI, so a
# fresh alias record that has not reached the local resolver cannot fail
# them.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

export AWS_DEFAULT_REGION="us-east-1"
export AWS_REGION="us-east-1"

alb_fqdn=$(terraform -chdir=01-lb output -raw alb_fqdn)
nlb_fqdn=$(terraform -chdir=01-lb output -raw nlb_fqdn)
alb_dns=$(terraform -chdir=01-lb output -raw alb_dns_name)
nlb_dns=$(terraform -chdir=01-lb output -raw nlb_dns_name)
classic_policy=$(terraform -chdir=01-lb output -raw classic_policy)
pq_policy=$(terraform -chdir=01-lb output -raw pq_policy)

echo ""
echo "============================================================"
echo "Post-Quantum TLS Lab - Validation Output"
echo "============================================================"
echo ""
printf "NOTE: %-16s %s\n" "Classic (443):" "${classic_policy}"
printf "NOTE: %-16s %s\n" "PQ (8443):" "${pq_policy}"
printf "NOTE: %-16s %s\n" "Local OpenSSL:" "$(openssl version | awk '{print $2}')"
echo ""

# ------------------------------------------------------------------------------
# Wait until every load balancer node is ready
# ------------------------------------------------------------------------------
# A new NLB's TLS listeners take several minutes to reach every node: in
# testing, the node in one zone reset most handshakes for about 10 minutes
# after creation while the other was already fine. So each node address is
# probed on each TLS listener until five handshakes in a row succeed.
# ------------------------------------------------------------------------------

node_ready() {
  local ip=$1 name=$2 port=$3 n
  for n in 1 2 3 4 5; do
    timeout 10 openssl s_client -connect "${ip}:${port}" -servername "${name}" \
      </dev/null 2>/dev/null | grep -q "^New, TLS" || return 1
  done
}

echo "NOTE: Waiting for every load balancer node to complete TLS handshakes."

for target in "${alb_fqdn}:${alb_dns}" "${nlb_fqdn}:${nlb_dns}"; do
  name=${target%%:*}
  dns=${target#*:}

  for i in $(seq 1 60); do
    ips=$(dig +short "${dns}" | grep -E '^[0-9.]+$' || true)
    ready=true
    [[ -z "${ips}" ]] && ready=false

    for ip in ${ips}; do
      for port in 443 8443; do
        node_ready "${ip}" "${name}" "${port}" || { ready=false; break 2; }
      done
    done

    ${ready} && break

    if [[ $i -eq 60 ]]; then
      echo "ERROR: ${name} nodes still failing handshakes after 20 minutes."
      exit 1
    fi
    sleep 20
  done
done
echo ""

# ------------------------------------------------------------------------------
# handshake DNS NAME PORT [OPENSSL ARGS...]
# ------------------------------------------------------------------------------
# Prints "PROTOCOL GROUP", or "refused" if no handshake completed. OpenSSL
# reports the group as "Negotiated TLS1.3 group" on TLS 1.3 and as the
# peer's temporary key on TLS 1.2.
# ------------------------------------------------------------------------------

handshake() {
  local dns=$1 name=$2 port=$3
  shift 3
  local out proto group
  out=$(timeout 15 openssl s_client -connect "${dns}:${port}" \
    -servername "${name}" "$@" </dev/null 2>&1 || true)

  proto=$(sed -n 's/^New, \(TLSv[0-9.]*\), Cipher is .*/\1/p' <<<"${out}" | head -n 1)
  if [[ -z "${proto}" ]]; then
    echo "refused"
    return
  fi

  group=$(sed -n 's/^Negotiated TLS1.3 group: \(.*\)/\1/p' <<<"${out}" | head -n 1)
  if [[ -z "${group}" ]]; then
    group=$(sed -n 's/^\(Peer\|Server\) Temp Key: \([^,]*\),.*/\2/p' <<<"${out}" | head -n 1)
  fi
  echo "${proto} ${group:-unknown}"
}

# ------------------------------------------------------------------------------
# backend_hop DNS NAME PORT [CURL ARGS...]
# ------------------------------------------------------------------------------
# Fetches the backend's page through the listener and prints the protocol
# and key exchange of the backend's own connection, then "|" and the load
# balancer and port the page says it came through.
# ------------------------------------------------------------------------------

backend_hop() {
  local dns=$1 name=$2 port=$3
  shift 3
  local page proto group
  if ! page=$(curl -sS --fail --max-time 10 "$@" \
      --connect-to "${name}:${port}:${dns}:${port}" \
      "https://${name}:${port}/" 2>/dev/null); then
    echo "no response"
    return
  fi
  field_div() { sed -n "s/.*<div class=\"[a-z]*\" id=\"$1\">\([^<]*\)<.*/\1/p" <<<"${page}" | head -n 1; }
  local via
  via=$(sed -n 's/.*<div class="name" id="lb">\([^<]*\)<.*/\1/p' <<<"${page}" | head -n 1)
  echo "$(field_div tls_protocol) $(field_div kx_group)|${via}"
}

# ------------------------------------------------------------------------------
# check RESULT EXPECT
# ------------------------------------------------------------------------------
#   pq        TLS 1.3 with a hybrid ML-KEM group
#   classic   TLS 1.3 with a classical group
#   tls12     TLS 1.2 (always classical)
#   refused   no handshake
# ------------------------------------------------------------------------------

check() {
  local result=$1 expect=$2
  case "${expect}" in
    pq)      [[ "${result}" == "TLSv1.3 "* && "${result}" == *MLKEM* ]] ;;
    classic) [[ "${result}" == "TLSv1.3 "* && "${result}" != *MLKEM* ]] ;;
    tls12)   [[ "${result}" == "TLSv1.2 "* && "${result}" != *MLKEM* ]] ;;
    refused) [[ "${result}" == "refused" ]] ;;
  esac
}

# ------------------------------------------------------------------------------
# Tests: NUMBER|LISTENER|PORT|CLIENT LABEL|OPENSSL ARGS|CURL ARGS|EXPECT
# ------------------------------------------------------------------------------

tests=(
  "1|443|default||-|classic"
  "2|8443|default||-|pq"
  "3|8443|X25519 only|-groups X25519|--curves X25519|classic"
  "4|443|ML-KEM only|-groups X25519MLKEM768|skip|refused"
  "5|8443|TLS 1.2|-tls1_2|--tlsv1.2 --tls-max 1.2|tls12"
)

failed=0

printf "%-3s %-9s %-12s %-23s %-23s %s\n" \
  "#" "Listener" "Client" "Negotiated" "Backend hop" "Check"
printf "%-3s %-9s %-12s %-23s %-23s %s\n" \
  "--" "--------" "-----------" "----------------------" "----------------------" "-----"

run_test() {
  local lb=$1 dns=$2 name=$3 num=$4 port=$5 client=$6 ossl_args=$7 curl_args=$8 expect=$9
  local result hop status

  # shellcheck disable=SC2086
  result=$(handshake "${dns}" "${name}" "${port}" ${ossl_args})

  local via=""
  if [[ "${curl_args}" == "skip" ]]; then
    hop="-"
  elif [[ "${curl_args}" == "-" ]]; then
    hop=$(backend_hop "${dns}" "${name}" "${port}")
  else
    # shellcheck disable=SC2086
    hop=$(backend_hop "${dns}" "${name}" "${port}" ${curl_args})
  fi
  if [[ "${hop}" == *"|"* ]]; then
    via=${hop#*|}
    hop=${hop%%|*}
  fi

  # Hop 2 depends only on the backend port: 443 classical, 8443 ML-KEM.
  local hop_expect=classic
  [[ "${port}" == "8443" ]] && hop_expect=pq

  if ! check "${result}" "${expect}"; then
    status="FAIL (want ${expect})"
    failed=$((failed + 1))
  elif [[ "${hop}" != "-" ]] && ! check "${hop}" "${hop_expect}"; then
    status="FAIL (hop 2 want ${hop_expect})"
    failed=$((failed + 1))
  elif [[ "${hop}" != "-" && "${via}" != "${lb} :${port}" ]]; then
    status="FAIL (page says ${via:-nothing})"
    failed=$((failed + 1))
  else
    status="PASS"
  fi

  printf "%-3s %-9s %-12s %-23s %-23s %s\n" \
    "${num}" "${lb} ${port}" "${client}" "${result}" "${hop}" "${status}"
}

for lb in ALB NLB; do
  if [[ "${lb}" == "ALB" ]]; then
    dns=${alb_dns}; name=${alb_fqdn}
  else
    dns=${nlb_dns}; name=${nlb_fqdn}
  fi

  for t in "${tests[@]}"; do
    IFS='|' read -r num port client ossl_args curl_args expect <<<"${t}"
    run_test "${lb}" "${dns}" "${name}" "${num}" "${port}" "${client}" \
      "${ossl_args}" "${curl_args}" "${expect}"
  done
done

echo ""
echo "NOTE: Demo pages (hop 1 browser -> LB, hop 2 LB -> server):"
echo "NOTE:   https://${alb_fqdn}/       ALB, classic listener"
echo "NOTE:   https://${alb_fqdn}:8443/  ALB, post-quantum listener"
echo "NOTE:   https://${nlb_fqdn}/       NLB, classic listener"
echo "NOTE:   https://${nlb_fqdn}:8443/  NLB, post-quantum listener"
echo "NOTE: AWS's own record of each handshake: ./logs.sh (logs land every ~5 minutes)."
echo ""

if [[ ${failed} -gt 0 ]]; then
  echo "ERROR: ${failed} test(s) failed."
  exit 1
fi
echo "NOTE: All tests passed."
