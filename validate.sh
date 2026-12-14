#!/bin/bash
# ==============================================================================
# validate.sh — check the certificate, its DNS record and the HTTPS site
#
#   1  ACM status          the certificate is ISSUED
#   2  Validation CNAME    the zone's name server returns the value ACM
#                          expects (it must stay there for renewals)
#   3  HTTPS               https://<fqdn>/ returns the backend page, with
#                          the certificate checked by curl (no -k)
#   4  Certificate issuer  the ALB presents an Amazon-issued certificate
#                          for <fqdn>
#   5  HTTP redirect       http://<fqdn>/ answers 301 to https://
#
# Tests 3-5 connect to the ALB's own AWS name while using <fqdn> for SNI,
# Host and certificate checks, so a fresh alias record that has not
# reached the local resolver yet cannot fail them.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

export AWS_DEFAULT_REGION="us-east-1"
export AWS_REGION="us-east-1"

fqdn=$(terraform -chdir=01-alb output -raw fqdn 2>/dev/null || true)
cert_arn=$(terraform -chdir=01-alb output -raw certificate_arn 2>/dev/null || true)
zone_id=$(terraform -chdir=01-alb output -raw zone_id 2>/dev/null || true)
rr_name=$(terraform -chdir=01-alb output -raw validation_record_name 2>/dev/null || true)
rr_value=$(terraform -chdir=01-alb output -raw validation_record_value 2>/dev/null || true)
alb_dns=$(terraform -chdir=01-alb output -raw alb_dns_name 2>/dev/null || true)
listener=$(terraform -chdir=02-https output -raw listener_arn 2>/dev/null || true)

# With no state, terraform output warns and still exits 0 with nothing on
# stdout, so set -e cannot catch a phase that has not been built yet.
if [[ -z "${cert_arn}" || -z "${alb_dns}" ]]; then
  echo "ERROR: 01-alb is not deployed. Run ./apply.sh first."
  exit 1
fi
if [[ -z "${listener}" ]]; then
  echo "ERROR: The :443 listener (02-https) is not deployed yet. ./apply.sh"
  echo "       adds it once the certificate is ISSUED."
  exit 1
fi

cert=$(aws acm describe-certificate --certificate-arn "${cert_arn}" \
  --output json | jq '.Certificate')

echo ""
echo "============================================================"
echo "ALB + ACM DNS Validation Lab - Validation Output"
echo "============================================================"
echo ""
printf "NOTE: %-14s %s\n" "Site:" "https://${fqdn}/"
printf "NOTE: %-14s %s\n" "ALB:" "${alb_dns}"
printf "NOTE: %-14s %s\n" "Certificate:" "${cert_arn##*/}"
printf "NOTE: %-14s %s\n" "Expires:" "$(jq -r '.NotAfter' <<<"${cert}")"
printf "NOTE: %-14s %s\n" "Renewal:" \
  "$(jq -r '.RenewalEligibility' <<<"${cert}") (managed by ACM)"
printf "NOTE: %-14s %s\n" "In use by:" \
  "$(jq -r '.InUseBy | length' <<<"${cert}") resource(s)"
echo ""

failed=0

result() {
  local num=$1 name=$2 detail=$3 ok=$4 status=PASS
  if [[ "${ok}" != "yes" ]]; then
    status=FAIL
    failed=$((failed + 1))
  fi
  printf "%-3s %-20s %-46s %s\n" "${num}" "${name}" "${detail}" "${status}"
}

printf "%-3s %-20s %-46s %s\n" "#" "Check" "Result" "Status"
printf "%-3s %-20s %-46s %s\n" "--" "-------------------" \
  "---------------------------------------------" "------"

# ------------------------------------------------------------------------------
# 1 ACM status
# ------------------------------------------------------------------------------

status=$(jq -r '.Status' <<<"${cert}")
ok=no
[[ "${status}" == "ISSUED" ]] && ok=yes
result 1 "ACM status" "${status}" "${ok}"

# ------------------------------------------------------------------------------
# 2 Validation CNAME
# ------------------------------------------------------------------------------
# Asked of the zone's own name server, not the local resolver, which may
# still hold a cached "no such name" from before the record existed.
# ------------------------------------------------------------------------------

ns=$(aws route53 get-hosted-zone --id "${zone_id}" \
  --query "DelegationSet.NameServers[0]" --output text)
got=$(dig +short CNAME "${rr_name}" @"${ns}" | head -n 1 || true)
got_n=$(tr '[:upper:]' '[:lower:]' <<<"${got%.}")
want_n=$(tr '[:upper:]' '[:lower:]' <<<"${rr_value%.}")

ok=no
if [[ -z "${got_n}" ]]; then
  detail="not found"
elif [[ "${got_n}" == "${want_n}" ]]; then
  detail="${got_n:0:38}... matches"
  ok=yes
else
  detail="wrong value ${got_n:0:30}..."
fi
result 2 "Validation CNAME" "${detail}" "${ok}"

# ------------------------------------------------------------------------------
# 3 HTTPS with a trusted certificate
# ------------------------------------------------------------------------------
# No -k: curl checks the chain against the system trust store and the name
# against the certificate, exactly as a browser would.
# ------------------------------------------------------------------------------

ok=no
if page=$(curl -sS --fail --max-time 15 \
    --connect-to "${fqdn}:443:${alb_dns}:443" \
    "https://${fqdn}/" 2>&1); then
  if grep -q "<title>alb-acm backend</title>" <<<"${page}" \
     && grep -q '<td id="proto">https</td>' <<<"${page}"; then
    detail="200, backend page, certificate trusted"
    ok=yes
  else
    detail="200, but not the backend page"
  fi
else
  detail=$(tail -n 1 <<<"${page}" | cut -c 1-46)
fi
result 3 "HTTPS" "${detail}" "${ok}"

# ------------------------------------------------------------------------------
# 4 Certificate issuer and name
# ------------------------------------------------------------------------------

ok=no
pem=$(timeout 15 openssl s_client -connect "${alb_dns}:443" \
  -servername "${fqdn}" </dev/null 2>/dev/null \
  | openssl x509 2>/dev/null || true)
if [[ -n "${pem}" ]]; then
  issuer=$(openssl x509 -noout -issuer <<<"${pem}" \
    | sed -n 's/.*CN *= *\([^,]*\).*/\1/p')
  subject=$(openssl x509 -noout -subject <<<"${pem}" \
    | sed -n 's/.*CN *= *\([^,]*\).*/\1/p')
  detail="CN=${subject}, by ${issuer}"
  [[ "${subject}" == "${fqdn}" && "${issuer}" == Amazon* ]] && ok=yes
else
  detail="no certificate"
fi
result 4 "Certificate issuer" "${detail:0:46}" "${ok}"

# ------------------------------------------------------------------------------
# 5 HTTP redirect
# ------------------------------------------------------------------------------
# The ALB keeps the port it was told to use, so the Location header may
# read https://<fqdn>:443/; both forms go to the same place.
# ------------------------------------------------------------------------------

ok=no
read -r code location < <(curl -sS -o /dev/null --max-time 15 \
  --connect-to "${fqdn}:80:${alb_dns}:80" \
  -w '%{http_code} %{redirect_url}\n' "http://${fqdn}/" 2>/dev/null \
  || echo "000 -")
if [[ "${code}" == "301" && ( "${location}" == "https://${fqdn}/" \
      || "${location}" == "https://${fqdn}:443/" ) ]]; then
  ok=yes
fi
result 5 "HTTP redirect" "${code} -> ${location}" "${ok}"

echo ""
echo "NOTE: Open https://${fqdn}/ in a browser and click the padlock to"
echo "NOTE: see the Amazon-issued certificate."
echo ""

if [[ ${failed} -gt 0 ]]; then
  echo "ERROR: ${failed} check(s) failed."
  exit 1
fi
echo "NOTE: All checks passed."
