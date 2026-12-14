#!/bin/bash
# ==============================================================================
# steps.sh — print the manual steps with this lab's values filled in
#
#   ./steps.sh          all three steps (apply.sh runs this at the end)
#   ./steps.sh 2 3      only those steps (validate.sh passes the ones
#                       that are still open)
#
# Record names are printed relative to the zone, the way the Route 53
# console's "Record name" box wants them: the console adds the zone
# itself, and pasting the full name gives a doubled one.
#
# Read-only: it only reads Terraform outputs and the zone's name servers.
# ==============================================================================

set -euo pipefail

cd "$(dirname "$0")"

source ./lab.env
source ./dns.sh

# One terraform output call for all values: each call takes about three
# seconds, which adds up on camera.
outputs=$(terraform -chdir=01-alb output -json 2>/dev/null || echo '{}')
out() {
  jq -r --arg k "$1" '.[$k].value // empty' <<<"${outputs}"
}

fqdn=$(out fqdn)
cert_arn=$(out certificate_arn)
alb_dns=$(out alb_dns_name)
rr_name=$(out validation_record_name)
rr_value=$(out validation_record_value)

if [[ -z "${cert_arn}" || -z "${alb_dns}" ]]; then
  echo "ERROR: The lab is not deployed. Run ./apply.sh first."
  exit 1
fi

# The domain's own name server, whichever DNS host serves it.
ns=$(zone_ns)

# Console wording: Route 53's own menu path when this account's hosted zone
# serves the domain, otherwise the generic "your DNS host".
if r53_serves "$(r53_zone_id)"; then
  where="Route 53 > Hosted zones > ${ZONE_NAME} > Create record"
else
  where="At the DNS host for ${ZONE_NAME}, add a record"
fi

site_label=${fqdn%."${ZONE_NAME}"}
rr_label=${rr_name%.}
rr_label=${rr_label%."${ZONE_NAME}"}

steps=("$@")
[[ ${#steps[@]} -eq 0 ]] && steps=(1 2 3)

echo ""
echo "============================================================"
echo "Manual steps (README: The manual steps)"
echo "============================================================"

for step in "${steps[@]}"; do
  case "${step}" in
    1)
      cat <<EOF

Step 1  Point ${fqdn} at the ALB
        ${where}
          Record name:  ${site_label}
          Record type:  CNAME
          Value:        ${alb_dns}
        Open https://${fqdn}/
        The page loads, but the browser says "Not secure".
EOF
      ;;
    2)
      cat <<EOF

Step 2  Validate the ACM certificate
        ${where}
          Record name:  ${rr_label}
          Record type:  CNAME
          Value:        ${rr_value}
        Check it:
          dig +short CNAME ${rr_name} @${ns}
        Certificate Manager: wait for Issued (a few minutes).
EOF
      ;;
    3)
      cat <<EOF

Step 3  Put the ACM certificate on the HTTPS listener
        EC2 > Load balancers > alb-acm > Listeners and rules
        > select HTTPS:443 > Manage listener > Edit listener
        > Default SSL/TLS server certificate > From ACM > ${fqdn}
          certificate ID ${cert_arn##*/}
        Save, then reload the page: padlock, issued by Amazon.
EOF
      ;;
  esac
done

echo ""
echo "Then run ./validate.sh"
echo "============================================================"
echo ""
