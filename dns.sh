#!/bin/bash
# ==============================================================================
# dns.sh — where the domain's DNS lives (sourced by the other scripts)
#
# The manual steps work at ANY DNS host: Route 53, GoDaddy, Cloudflare, a
# company DNS. So the scripts find the domain's authoritative name server
# through public DNS, and only use the Route 53 API when this account's
# hosted zone is the one the domain is delegated to. Only AUTO_VALIDATE=1
# needs Route 53, because Terraform writes the records there.
#
# Needs ZONE_NAME (lab.env). Read-only.
# ==============================================================================

set -euo pipefail

# ------------------------------------------------------------------------------
# zone_ns — one authoritative name server for ZONE_NAME, from public DNS
# ------------------------------------------------------------------------------
# Asking it directly skips local resolvers, which can cache "no such name"
# from before a record existed.
# ------------------------------------------------------------------------------

zone_ns() {
  dig +short NS "${ZONE_NAME}" | sed 's/\.$//' | sort | head -n 1 || true
}

# ------------------------------------------------------------------------------
# r53_zone_id — this account's public hosted zone for ZONE_NAME, if any
# ------------------------------------------------------------------------------
# Prints the bare zone id, or nothing. Never fails: no zone is a normal
# answer when the domain lives at another DNS host.
# ------------------------------------------------------------------------------

r53_zone_id() {
  local id
  id=$(aws route53 list-hosted-zones-by-name --dns-name "${ZONE_NAME}" \
    --query "HostedZones[?Name=='${ZONE_NAME}.' && Config.PrivateZone==\`false\`].Id | [0]" \
    --output text 2>/dev/null || true)
  [[ "${id}" == "None" ]] && id=""
  echo "${id#/hostedzone/}"
}

# ------------------------------------------------------------------------------
# r53_serves ZONE_ID — true if public DNS is delegated to that hosted zone
# ------------------------------------------------------------------------------
# A hosted zone can exist without serving the domain (left over, or the
# registrar still points elsewhere); records added there are invisible to
# ACM and browsers, so it only counts when the name servers match.
# ------------------------------------------------------------------------------

r53_serves() {
  local id=$1 zone_set public_set
  [[ -z "${id}" ]] && return 1
  zone_set=$(aws route53 get-hosted-zone --id "${id}" \
    --query "DelegationSet.NameServers" --output text | tr '\t' '\n' \
    | sed 's/\.$//' | sort)
  public_set=$(dig +short NS "${ZONE_NAME}" | sed 's/\.$//' | sort)
  [[ -n "${public_set}" && "${zone_set}" == "${public_set}" ]]
}
