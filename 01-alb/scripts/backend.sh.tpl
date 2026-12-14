#!/bin/bash
# ==============================================================================
# backend.sh.tpl — NGINX on HTTPS behind the ALB, long-lived self-signed
#
# Rendered by Terraform (templatefile) and run once by cloud-init. Serves
# one page on port 443 plus /health for the target group.
#
# The request crosses two TLS connections:
#
#   browser -> ALB   the ALB's certificate (ACM), which browsers check
#   ALB -> here      this server's own self-signed certificate
#
# The second one can be self-signed and long-lived because nobody checks
# it: an ALB encrypts to its targets but does not validate their
# certificates, and no browser ever sees this one. It still encrypts the
# hop inside the VPC. An ACM public certificate could not go here anyway:
# ACM never hands out its private key.
#
# The page shows both hops: X-Forwarded-Proto (added by the ALB) for the
# first, and NGINX's own $ssl_protocol for the second.
# ==============================================================================

set -euo pipefail

exec > >(tee -a /var/log/alb-acm-bootstrap.log) 2>&1

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y nginx openssl

# ------------------------------------------------------------------------------
# The backend's own certificate: self-signed, ten years
# ------------------------------------------------------------------------------
# Ten years so that nothing ever has to renew it for the life of the
# instance. The name in it does not matter: the ALB does not check it.
# ------------------------------------------------------------------------------

mkdir -p /etc/nginx/ssl
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -subj "/CN=alb-acm-backend/O=alb-acm lab (self-signed backend)" \
  -keyout /etc/nginx/ssl/backend.key -out /etc/nginx/ssl/backend.crt
chmod 600 /etc/nginx/ssl/backend.key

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
# @PROTO@ and @BACKEND_TLS@ are filled in per request by sub_filter below.
# ------------------------------------------------------------------------------

cat > /var/www/html/index.html <<HTML
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>alb-acm backend</title>
<style>
  body { margin: 0; min-height: 100vh; display: flex; align-items: flex-start;
         justify-content: center; background: #0d1117; color: #e6edf3;
         font-family: -apple-system, "Segoe UI", Helvetica, Arial,
         sans-serif; }
  /* Everything is sized in vw, so the page fills the window at any size
     and the host name stays on one line (the page is shown on video). */
  main { width: 92vw; padding: 3vw 0; }
  h1 { font-size: max(24px, 4.4vw); margin: 0 0 1vw; white-space: nowrap; }
  .lock { color: #3fb950; }
  p { font-size: max(15px, 1.6vw); color: #8b949e; line-height: 1.5; }
  .flow { font-size: max(16px, 1.9vw); margin: 2vw 0; color: #e6edf3; }
  .flow b { color: #3fb950; }
  table { border-collapse: collapse; font-size: max(15px, 1.5vw); }
  td { padding: 6px 32px 6px 0; }
  td:first-child { color: #8b949e; }
</style>
</head>
<body>
<main>
  <h1><span class="lock">&#128274;</span> ${fqdn}</h1>
  <p>Served over HTTPS by an Application Load Balancer. TLS ends at the
     ALB, so the certificate your browser checked is the ALB's: click the
     padlock (or the "Not secure" warning) to see who issued it.</p>
  <div class="flow">Browser <b>&mdash;HTTPS (ALB certificate)&rarr;</b> ALB
     <b>&mdash;HTTPS (self-signed)&rarr;</b> this server</div>
  <table>
    <tr><td>You reached the ALB over</td><td id="proto">@PROTO@</td></tr>
    <tr><td>The ALB reached this server over</td>
        <td id="backend_tls">@BACKEND_TLS@</td></tr>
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
    listen 443 ssl default_server;
    ssl_certificate     /etc/nginx/ssl/backend.crt;
    ssl_certificate_key /etc/nginx/ssl/backend.key;
    ssl_protocols       TLSv1.2 TLSv1.3;

    root /var/www/html;
    index index.html;

    location = /health {
        access_log off;
        return 200 "ok\n";
    }

    location / {
        sub_filter_once on;
        sub_filter '@PROTO@' '$http_x_forwarded_proto';
        sub_filter '@BACKEND_TLS@' '$ssl_protocol';
        try_files $uri $uri/ =404;
    }
}
NGINX

systemctl enable nginx
systemctl restart nginx
echo "NOTE: Bootstrap complete."
