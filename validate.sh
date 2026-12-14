#!/bin/bash
# ==============================================================================
# validate.sh — check the manual steps and the HTTPS site end to end
#
#   1  Site record         <fqdn> points at the ALB              (step 1)
#   2  Validation CNAME    the zone's name server returns the
#                          value ACM expects; it must stay there
#                          for renewals                          (step 2)
#   3  ACM status          the certificate is ISSUED             (step 2)
#   4  Listener cert       :443 uses the ACM certificate, not
#                          the self-signed one                   (step 3)
#   5  HTTPS               https://<fqdn>/ returns the backend
#                          page, certificate checked by curl
#                          (no -k)
#   6  Backend hop         the ALB reached the backend over TLS
#                          (the backend's own self-signed
#                          certificate, which the ALB does not
#                          validate)
#   7  Certificate issuer  the ALB presents an Amazon-issued
#                          certificate for <fqdn>
#   8  HTTP redirect       http://<fqdn>/ answers 301 to https://
#
# Run it after the manual steps; a failure names the step to look at, and
# the instructions for every step still open are printed at the end.
#
# DNS checks ask the zone's own name server, not the local resolver, which
# may still hold a cached "no such name" from before a record existed.
# Checks 5-8 connect to the ALB's AWS name while using <fqdn> for SNI,
# Host and the certificate check, for the same reason.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

# ZONE_NAME, for finding the domain's own name server (dns.sh).
source ./lab.env
source ./dns.sh

export AWS_DEFAULT_REGION="us-east-1"
export AWS_REGION="us-east-1"

# ------------------------------------------------------------------------------
# Lab values
# ------------------------------------------------------------------------------
# With no state, terraform output warns and still exits 0 with nothing on
# stdout, so set -e cannot catch a lab that has not been built.
# ------------------------------------------------------------------------------

# One terraform output call for all values: each call takes about three
# seconds, which adds up on camera.
outputs=$(terraform -chdir=01-alb output -json 2>/dev/null || echo '{}')
out() {
  jq -r --arg k "$1" '.[$k].value // empty' <<<"${outputs}"
}

fqdn=$(out fqdn)
cert_arn=$(out certificate_arn)
self_arn=$(out self_signed_certificate_arn)
rr_name=$(out validation_record_name)
rr_value=$(out validation_record_value)
alb_dns=$(out alb_dns_name)
listener_arn=$(out https_listener_arn)

if [[ -z "${cert_arn}" || -z "${alb_dns}" || -z "${listener_arn}" ]]; then
  echo "ERROR: The lab is not deployed. Run ./apply.sh first."
  exit 1
fi

cert=$(aws acm describe-certificate --certificate-arn "${cert_arn}" \
  --output json | jq '.Certificate')
# The domain's own name server, whichever DNS host serves it.
ns=$(zone_ns)

echo ""
echo "============================================================"
echo "ALB + ACM DNS Validation Lab - Validation Output"
echo "============================================================"
echo ""
printf "NOTE: %-13s %s\n" "Site:" "https://${fqdn}/"
printf "NOTE: %-13s %s\n" "ALB:" "https://${alb_dns}/"
printf "NOTE: %-13s %s\n" "Certificate:" "${cert_arn##*/}"
printf "NOTE: %-13s %s\n" "Expires:" \
  "$(jq -r '.NotAfter // "not issued yet"' <<<"${cert}")"
printf "NOTE: %-13s %s\n" "Renewal:" \
  "$(jq -r '.RenewalEligibility' <<<"${cert}")"
echo ""

failed=0
# Manual steps still to do, printed with instructions at the end.
open_steps=()

need() {
  [[ " ${open_steps[*]} " == *" $1 "* ]] || open_steps+=("$1")
}

result() {
  local num=$1 name=$2 detail=$3 ok=$4 status=PASS
  if [[ "${ok}" != "yes" ]]; then
    status=FAIL
    failed=$((failed + 1))
  fi
  printf "%-2s %-19s %-50s %s\n" "${num}" "${name}" "${detail:0:50}" "${status}"
}

lower() {
  tr '[:upper:]' '[:lower:]' <<<"${1%.}"
}

printf "%-2s %-19s %-50s %s\n" "#" "Check" "Result" "Status"
printf "%-2s %-19s %-50s %s\n" "--" "------------------" \
  "-------------------------------------------------" "------"

# ------------------------------------------------------------------------------
# 1 Site record
# ------------------------------------------------------------------------------
# Either kind of record counts: a CNAME to the ALB's DNS name (what the
# README suggests for step 1), or an alias A record, which the name server
# answers with the ALB's addresses.
# ------------------------------------------------------------------------------

ok=no
site_cname=$(dig +short CNAME "${fqdn}" @"${ns}" | head -n 1 || true)
if [[ -n "${site_cname}" ]]; then
  if [[ "$(lower "${site_cname}")" == "$(lower "${alb_dns}")" ]]; then
    detail="CNAME -> ALB"
    ok=yes
  else
    detail="CNAME -> ${site_cname} (not the ALB)"
  fi
else
  site_ips=$(dig +short A "${fqdn}" @"${ns}" | sort || true)
  alb_ips=$(dig +short A "${alb_dns}" | sort || true)
  if [[ -z "${site_ips}" ]]; then
    detail="no record yet (step 1)"
  elif [[ -n "$(comm -12 <(echo "${site_ips}") <(echo "${alb_ips}"))" ]]; then
    detail="alias A -> ALB"
    ok=yes
  else
    detail="A record, not the ALB's addresses"
  fi
fi
result 1 "Site record" "${detail}" "${ok}"
[[ "${ok}" == "yes" ]] || need 1

# ------------------------------------------------------------------------------
# 2 Validation CNAME
# ------------------------------------------------------------------------------

ok=no
got=$(dig +short CNAME "${rr_name}" @"${ns}" | head -n 1 || true)
if [[ -z "${got}" ]]; then
  detail="not found (step 2)"
elif [[ "$(lower "${got}")" == "$(lower "${rr_value}")" ]]; then
  detail="matches what ACM expects"
  ok=yes
else
  detail="wrong value ${got}"
fi
result 2 "Validation CNAME" "${detail}" "${ok}"
[[ "${ok}" == "yes" ]] || need 2

# ------------------------------------------------------------------------------
# 3 ACM status
# ------------------------------------------------------------------------------

status=$(jq -r '.Status' <<<"${cert}")
ok=no
detail=${status}
if [[ "${status}" == "ISSUED" ]]; then
  ok=yes
elif [[ "${status}" == "PENDING_VALIDATION" ]]; then
  detail="PENDING_VALIDATION (step 2)"
fi
result 3 "ACM status" "${detail}" "${ok}"
[[ "${ok}" == "yes" ]] || need 2

# ------------------------------------------------------------------------------
# 4 Listener certificate
# ------------------------------------------------------------------------------

ok=no
in_use=$(aws elbv2 describe-listener-certificates \
  --listener-arn "${listener_arn}" \
  --query "Certificates[?IsDefault].CertificateArn | [0]" --output text)
if [[ "${in_use}" == "${cert_arn}" ]]; then
  id=${cert_arn##*/}
  detail="ACM certificate ${id%%-*}..."
  ok=yes
elif [[ "${in_use}" == "${self_arn}" ]]; then
  detail="still the self-signed certificate (step 3)"
else
  detail="another certificate: ${in_use##*/}"
fi
result 4 "Listener cert" "${detail}" "${ok}"
[[ "${ok}" == "yes" ]] || need 3

# ------------------------------------------------------------------------------
# 5 HTTPS with a trusted certificate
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
elif grep -q "self-signed\|SSL certificate problem" <<<"${page}"; then
  detail="certificate not trusted (self-signed)"
else
  detail=$(tail -n 1 <<<"${page}")
fi
result 5 "HTTPS" "${detail}" "${ok}"

# ------------------------------------------------------------------------------
# 6 Backend hop
# ------------------------------------------------------------------------------
# The page reports NGINX's $ssl_protocol for the connection the ALB made to
# it. -k here only skips checking the ALB's certificate, so this check
# works before step 3 as well; the hop it reads is the second one.
# ------------------------------------------------------------------------------

ok=no
hop=$(curl -sk --max-time 15 --connect-to "${fqdn}:443:${alb_dns}:443" \
  "https://${fqdn}/" 2>/dev/null \
  | sed -n 's/.*<td id="backend_tls">\([^<]*\)<.*/\1/p' | head -n 1 || true)
if [[ "${hop}" == TLSv1.[23] ]]; then
  detail="${hop}, self-signed backend certificate"
  ok=yes
elif [[ -z "${hop}" ]]; then
  detail="no page"
else
  detail="not TLS (${hop})"
fi
result 6 "Backend hop" "${detail}" "${ok}"

# ------------------------------------------------------------------------------
# 7 Certificate issuer and name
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
  if [[ "${issuer}" == "${subject}" ]]; then
    detail="self-signed (step 3)"
  else
    detail="${issuer}"
    [[ "${subject}" == "${fqdn}" && "${issuer}" == Amazon* ]] && ok=yes
  fi
else
  detail="no certificate"
fi
result 7 "Certificate issuer" "${detail}" "${ok}"

# ------------------------------------------------------------------------------
# 8 HTTP redirect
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
  detail="301 to https://${fqdn%%.*}..."
  ok=yes
else
  detail="${code} -> ${location}"
fi
result 8 "HTTP redirect" "${detail}" "${ok}"

echo ""

if [[ ${failed} -gt 0 ]]; then
  echo "ERROR: ${failed} check(s) failed."
  # Checks 5-8 follow from the steps or the build; if every step is done they
  # failed for another reason, and the table says which.
  if [[ ${#open_steps[@]} -gt 0 ]]; then
    ./steps.sh "${open_steps[@]}"
  fi
  exit 1
fi
echo "NOTE: All checks passed. https://${fqdn}/ is live with a"
echo "NOTE: certificate from ACM, which renews it through the same CNAME."
