#!/bin/bash
# ==============================================================================
# backend.sh.tpl — NGINX on plain HTTP behind the ALB
#
# Rendered by Terraform (templatefile) and run once by cloud-init. Serves
# one page on port 80 plus /health for the target group. The ALB has
# already ended TLS by the time a request gets here, so the page reports
# how the visitor reached the ALB from X-Forwarded-Proto, the header the
# ALB adds.
# ==============================================================================

set -euo pipefail

exec > >(tee -a /var/log/alb-acm-bootstrap.log) 2>&1

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y nginx

# ------------------------------------------------------------------------------
# Instance identity, for the page
# ------------------------------------------------------------------------------
# IMDSv2 only (the instance requires tokens).
# ------------------------------------------------------------------------------

token=$(curl -s -X PUT "http://169.254.169.254/latest/api/token" \
  -H "X-aws-ec2-metadata-token-ttl-seconds: 300")
imds() {
  curl -s -H "X-aws-ec2-metadata-token: $${token}" \
    "http://169.254.169.254/latest/meta-data/$1"
}
instance_id=$(imds instance-id)
private_ip=$(imds local-ipv4)
az=$(imds placement/availability-zone)

# ------------------------------------------------------------------------------
# The page
# ------------------------------------------------------------------------------
# @PROTO@ is filled in per request by sub_filter below.
# ------------------------------------------------------------------------------

cat > /var/www/html/index.html <<HTML
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>alb-acm backend</title>
<style>
  body { margin: 0; min-height: 100vh; display: flex; align-items: center;
         justify-content: center; background: #0d1117; color: #e6edf3;
         font-family: -apple-system, "Segoe UI", Helvetica, Arial,
         sans-serif; }
  main { max-width: 760px; padding: 48px; }
  h1 { font-size: 44px; margin: 0 0 8px; }
  .lock { color: #3fb950; }
  p { font-size: 20px; color: #8b949e; line-height: 1.5; }
  .flow { font-size: 22px; margin: 32px 0; color: #e6edf3; }
  .flow b { color: #3fb950; }
  table { border-collapse: collapse; font-size: 18px; }
  td { padding: 6px 24px 6px 0; }
  td:first-child { color: #8b949e; }
</style>
</head>
<body>
<main>
  <h1><span class="lock">&#128274;</span> ${fqdn}</h1>
  <p>Served over HTTPS by an Application Load Balancer. TLS ends at the
     ALB, so the certificate your browser checked is the ALB's: click the
     padlock (or the "Not secure" warning) to see who issued it.</p>
  <div class="flow">Browser <b>&mdash;HTTPS&rarr;</b> ALB
     &mdash;HTTP inside the VPC&rarr; this server</div>
  <table>
    <tr><td>You reached the ALB over</td><td id="proto">@PROTO@</td></tr>
    <tr><td>Backend instance</td><td>$${instance_id}</td></tr>
    <tr><td>Private IP</td><td>$${private_ip}</td></tr>
    <tr><td>Availability Zone</td><td>$${az}</td></tr>
  </table>
</main>
</body>
</html>
HTML

cat > /etc/nginx/sites-available/default <<'NGINX'
server {
    listen 80 default_server;
    root /var/www/html;
    index index.html;

    location = /health {
        access_log off;
        return 200 "ok\n";
    }

    location / {
        sub_filter_once on;
        sub_filter '@PROTO@' '$http_x_forwarded_proto';
        try_files $uri $uri/ =404;
    }
}
NGINX

systemctl enable nginx
systemctl restart nginx
echo "NOTE: Bootstrap complete."
