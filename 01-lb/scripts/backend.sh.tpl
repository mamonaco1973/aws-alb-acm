#!/bin/bash
# ==============================================================================
# backend.sh.tpl — build the post-quantum TLS lab backend
#
# NGINX with TLS on two ports, both serving one demo page:
#
#   443   reached from the classic listeners       (ALB 443, NLB 443)
#   8443  reached from the post-quantum listeners  (ALB 8443, NLB 8443)
#
# Ubuntu 26.04 ships OpenSSL 3.5, so NGINX can negotiate the hybrid
# ML-KEM groups with the load balancers. Only 8443 offers them: 443 is
# classical only, so the classic listeners are classical on both hops.
#
# The page draws the request's two hops:
#
#   hop 1  browser -> load balancer   from the listener's policy (the
#                                     backend never sees this handshake)
#   hop 2  load balancer -> backend   measured: the key exchange of the
#                                     connection NGINX is on
#
# It names the load balancer (the ALB adds X-Forwarded-Proto, the NLB adds
# no headers) and the listener (by port), colours each hop amber for
# classical or green for post-quantum, and sums the result up in one line.
#
# Progress goes to /var/log/pq-tls-bootstrap.log. The last step writes
# /var/lib/pq-tls/ready, which apply.sh waits for.
# ==============================================================================

set -euxo pipefail
exec > >(tee -a /var/log/pq-tls-bootstrap.log) 2>&1

CERT_DIR="/etc/nginx/lab-cert"

export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y nginx openssl

rm -f /etc/nginx/sites-enabled/default

openssl version
nginx -v

# ------------------------------------------------------------------------------
# Self-signed certificate
# ------------------------------------------------------------------------------
# Only the load balancers ever see it, and neither checks a target's
# certificate, so a ten-year self-signed one made here is all it needs.
# ------------------------------------------------------------------------------

mkdir -p "$${CERT_DIR}"
openssl req -x509 -nodes -days 3650 \
  -newkey ec -pkeyopt ec_paramgen_curve:P-256 \
  -keyout "$${CERT_DIR}/backend.key" -out "$${CERT_DIR}/backend.crt" \
  -subj "/CN=pq-tls-backend.internal" \
  -addext "subjectAltName=DNS:pq-tls-backend.internal"
chmod 600 "$${CERT_DIR}/backend.key"

# ------------------------------------------------------------------------------
# Demo page
# ------------------------------------------------------------------------------
# Static HTML with @NAME@ placeholders; the sub_filter lines in the server
# block below swap in the values from the maps for each request. The id
# attributes let validate.sh read the values back.
# ------------------------------------------------------------------------------

mkdir -p /var/www/lab
cat > /var/www/lab/index.html <<'EOF'
<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>@LB@ :@PORT@ · @KIND_TITLE@ · Post-Quantum TLS Lab</title>
  <style>
    :root {
      --bg0: #070b14; --bg1: #0d1526; --card: rgba(255,255,255,.045);
      --edge: rgba(255,255,255,.10); --text: #eef2f8; --muted: #8b97ab;
      --pq: #34d399; --pq-glow: rgba(52,211,153,.45);
      --cl: #fbbf24; --cl-glow: rgba(251,191,36,.40);
      --sans: Inter, "Segoe UI", system-ui, -apple-system, Helvetica, Arial, sans-serif;
      --mono: "JetBrains Mono", "SFMono-Regular", Menlo, Consolas, ui-monospace, monospace;
    }
    * { box-sizing: border-box; }
    html, body { margin: 0; min-height: 100%; }
    body {
      font-family: var(--sans); color: var(--text);
      background:
        radial-gradient(1200px 600px at 15% -10%, rgba(99,102,241,.18), transparent 60%),
        radial-gradient(900px 500px at 110% 110%, var(--accent-glow), transparent 60%),
        linear-gradient(160deg, var(--bg0), var(--bg1));
      display: flex; flex-direction: column; align-items: center;
      padding: 4vh 4vw 3vh;
    }
    body.listener-pq      { --accent: var(--pq); --accent-glow: rgba(52,211,153,.16); }
    body.listener-classic { --accent: var(--cl); --accent-glow: rgba(251,191,36,.14); }
    .wrap { width: 100%; max-width: 1500px; }

    /* ---------------------------------------------------------------- header */
    .eyebrow { font-size: 15px; letter-spacing: .32em; text-transform: uppercase;
               color: var(--muted); font-weight: 600; }
    /* The badge always sits on its own row under the policy line. Beside
       the title it fit on :443 but wrapped on :8443, so the diagram moved
       between pages and a crossfade jumped instead of only recolouring. */
    .head { display: flex; flex-direction: column; align-items: flex-start;
            gap: 32px; margin-top: 14px; }
    h1 { margin: 0; font-size: clamp(40px, 4.4vw, 76px); line-height: 1.02;
         font-weight: 800; letter-spacing: -.02em; }
    h1 .port { color: var(--accent); }
    .policy { margin-top: 14px; font-family: var(--mono); font-size: 19px; color: var(--muted); }
    .policy b { color: var(--text); font-weight: 500; }
    .badge { padding: 14px 26px; border-radius: 999px; font-weight: 800; font-size: 20px;
             letter-spacing: .14em; text-transform: uppercase; white-space: nowrap;
             color: var(--accent); border: 2px solid var(--accent);
             box-shadow: 0 0 32px var(--accent-glow), inset 0 0 24px var(--accent-glow);
             background: rgba(0,0,0,.25); }

    /* ------------------------------------------------------------------ flow */
    .flow { margin-top: 8vh; display: grid; align-items: center;
            grid-template-columns: minmax(190px, 1fr) 2fr minmax(190px, 1fr) 2fr minmax(190px, 1fr); }
    .node { background: var(--card); border: 1px solid var(--edge); border-radius: 22px;
            padding: 30px 18px 26px; text-align: center; min-height: 210px;
            display: flex; flex-direction: column; align-items: center; justify-content: center;
            box-shadow: 0 20px 50px rgba(0,0,0,.35); backdrop-filter: blur(6px); }
    .node svg { width: 54px; height: 54px; stroke: var(--text); fill: none; stroke-width: 1.6;
                stroke-linecap: round; stroke-linejoin: round; opacity: .9; }
    .node .name { margin-top: 14px; font-size: 26px; font-weight: 700; white-space: nowrap; }
    .node .sub { margin-top: 4px; font-size: 16px; color: var(--muted); }
    .node.lb { border-color: var(--accent); box-shadow: 0 0 40px var(--accent-glow), 0 20px 50px rgba(0,0,0,.35); }
    .node.lb svg { stroke: var(--accent); }
    .lb-icon { display: none; }
    body.lb-ALB .icon-alb, body.lb-NLB .icon-nlb { display: inline; }

    .hop { position: relative; padding: 0 14px; text-align: center; }
    .hop .step { font-size: 14px; letter-spacing: .24em; text-transform: uppercase;
                 color: var(--muted); font-weight: 700; }
    .hop .kx { margin: 10px 0 14px; font-family: var(--mono); font-size: clamp(20px, 1.7vw, 30px);
               font-weight: 700; }
    .hop .line { height: 8px; border-radius: 8px; position: relative; }
    .hop .line::after { content: ""; position: absolute; right: -4px; top: 50%;
                        width: 18px; height: 18px; transform: translateY(-50%) rotate(45deg);
                        border-top: 8px solid; border-right: 8px solid; border-color: inherit;
                        border-radius: 3px; }
    .hop .tag { display: inline-block; margin-top: 16px; padding: 6px 16px; border-radius: 999px;
                font-size: 15px; font-weight: 800; letter-spacing: .14em; text-transform: uppercase; }
    .hop .how { margin-top: 10px; font-size: 14px; color: var(--muted); }
    .hop.pq .kx, .hop.pq .tag { color: var(--pq); }
    .hop.pq .line { background: linear-gradient(90deg, rgba(52,211,153,.25), var(--pq));
                    box-shadow: 0 0 22px var(--pq-glow); border-color: var(--pq); }
    .hop.pq .tag { background: rgba(52,211,153,.12); border: 1px solid rgba(52,211,153,.5); }
    .hop.classic .kx, .hop.classic .tag { color: var(--cl); }
    .hop.classic .line { background: linear-gradient(90deg, rgba(251,191,36,.25), var(--cl));
                         box-shadow: 0 0 22px var(--cl-glow); border-color: var(--cl); }
    .hop.classic .tag { background: rgba(251,191,36,.12); border: 1px solid rgba(251,191,36,.5); }

    /* --------------------------------------------------------------- verdict */
    .verdict { margin-top: 8vh; padding: 28px 34px; border-radius: 20px;
               background: var(--card); border: 1px solid var(--edge);
               border-left: 6px solid var(--accent); font-size: clamp(20px, 1.6vw, 28px);
               line-height: 1.45; }
    .verdict b { font-weight: 700; }
    .verdict .pq { color: var(--pq); }
    .verdict .cl { color: var(--cl); }

    /* --------------------------------------------------------------- details */
    .details { margin-top: 6vh; display: grid; gap: 14px 28px;
               grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); }
    .d { border-top: 1px solid var(--edge); padding-top: 10px; }
    .d .k { font-size: 12px; letter-spacing: .2em; text-transform: uppercase; color: var(--muted);
            font-weight: 700; }
    .d .v { margin-top: 6px; font-family: var(--mono); font-size: 15px; word-break: break-all; }
    .foot { margin-top: 3vh; font-size: 13px; color: var(--muted); }
  </style>
</head>
<body class="lb-@LB@ listener-@HOP1@">
<div class="wrap">

  <div class="eyebrow">Post-Quantum TLS Lab</div>
  <div class="head">
    <div>
      <h1 id="title">@LB_NAME@ <span class="port">:@PORT@</span></h1>
      <div class="policy">Listener policy <b id="policy">@POLICY@</b></div>
    </div>
    <div class="badge" id="kind">@KIND_TITLE@ listener</div>
  </div>

  <div class="flow">
    <div class="node">
      <svg viewBox="0 0 24 24"><rect width="20" height="14" x="2" y="3" rx="2"/><line x1="8" x2="16" y1="21" y2="21"/><line x1="12" x2="12" y1="17" y2="21"/></svg>
      <div class="name">Your browser</div>
      <div class="sub">the client</div>
    </div>

    <div class="hop @HOP1@">
      <div class="step">Hop 1</div>
      <div class="kx" id="hop1_kx">@HOP1_KX@</div>
      <div class="line"></div>
      <div class="tag" id="hop1">@HOP1_TAG@</div>
      <div class="how">set by the listener policy · confirm in DevTools</div>
    </div>

    <div class="node lb">
      <svg class="lb-icon icon-alb" viewBox="0 0 24 24"><path d="M16 3h5v5"/><path d="M8 3H3v5"/><path d="M12 22v-8.3a4 4 0 0 0-1.172-2.872L3 3"/><path d="m15 9 6-6"/></svg>
      <svg class="lb-icon icon-nlb" viewBox="0 0 24 24"><rect x="16" y="16" width="6" height="6" rx="1"/><rect x="2" y="16" width="6" height="6" rx="1"/><rect x="9" y="2" width="6" height="6" rx="1"/><path d="M5 16v-3a1 1 0 0 1 1-1h12a1 1 0 0 1 1 1v3"/><path d="M12 12V8"/></svg>
      <div class="name" id="lb">@LB@ :@PORT@</div>
      <div class="sub">ends your TLS</div>
    </div>

    <div class="hop @HOP2@">
      <div class="step">Hop 2</div>
      <div class="kx" id="kx_group">@KX_GROUP@</div>
      <div class="line"></div>
      <div class="tag" id="hop2">@HOP2_TAG@</div>
      <div class="how">measured by this server</div>
    </div>

    <div class="node">
      <svg viewBox="0 0 24 24"><rect width="20" height="8" x="2" y="2" rx="2"/><rect width="20" height="8" x="2" y="14" rx="2"/><line x1="6" x2="6.01" y1="6" y2="6"/><line x1="6" x2="6.01" y1="18" y2="18"/></svg>
      <div class="name">This server</div>
      <div class="sub">NGINX · OpenSSL 3.5</div>
    </div>
  </div>

  <div class="verdict" id="verdict">@VERDICT@</div>

  <div class="details">
    <div class="d"><div class="k">Hop 2 protocol</div><div class="v" id="tls_protocol">@TLS_PROTOCOL@</div></div>
    <div class="d"><div class="k">Hop 2 cipher</div><div class="v" id="tls_cipher">@TLS_CIPHER@</div></div>
    <div class="d"><div class="k">Groups the @LB@ offered</div><div class="v" id="peer_groups">@PEER_GROUPS@</div></div>
    <div class="d"><div class="k">Client</div><div class="v" id="client">@CLIENT@</div></div>
    <div class="d"><div class="k">Rendered</div><div class="v">@TIME@</div></div>
  </div>

  <div class="foot">Hop 1 is your browser's handshake with the load balancer; the server never sees it.
    Hop 2 is the load balancer's own TLS connection to this server.</div>
</div>
</body>
</html>
EOF

# ------------------------------------------------------------------------------
# NGINX maps
# ------------------------------------------------------------------------------
# $ssl_curve is the group of this connection (hop 2). Depending on the NGINX
# build it is a name or, for groups OpenSSL has no NID for, a hex code
# point; the map turns the hybrid code points into names.
# ------------------------------------------------------------------------------

cat > /etc/nginx/conf.d/lab-maps.conf <<'EOF'
# Which load balancer: only the ALB adds X-Forwarded-Proto.
map $http_x_forwarded_proto $lab_lb {
    ""      "NLB";
    default "ALB";
}

map $lab_lb $lab_lb_name {
    "ALB"   "Application Load Balancer";
    default "Network Load Balancer";
}

# Which listener: the backend port matches the front listener port.
map $server_port $lab_hop1 {
    8443    "pq";
    default "classic";
}

map $server_port $lab_kind_title {
    8443    "Post-quantum";
    default "Classic";
}

map $server_port $lab_policy {
    8443    "${pq_policy}";
    default "${classic_policy}";
}

# Hop 1 is what the listener's policy gives a modern browser.
map $server_port $lab_hop1_kx {
    8443    "X25519MLKEM768";
    default "X25519";
}

map $lab_hop1 $lab_hop1_tag {
    "pq"    "Post-quantum";
    default "Classical";
}

# Hop 2 is measured on this connection.
map $ssl_curve $lab_kx_group {
    ""        "none";
    "0x11ec"  "X25519MLKEM768";
    "0x11eb"  "SecP256r1MLKEM768";
    "0x11ed"  "SecP384r1MLKEM1024";
    default   $ssl_curve;
}

map $lab_kx_group $lab_hop2 {
    ~*mlkem   "pq";
    default   "classic";
}

map $lab_hop2 $lab_hop2_tag {
    "pq"    "Post-quantum";
    default "Classical";
}

# One line that says what the picture shows.
map "$lab_lb:$lab_hop1:$lab_hop2" $lab_verdict {
    "ALB:classic:classic" '<b class="cl">Classical on both hops.</b> This server offers only classical groups on 443; the ALB would otherwise use ML-KEM toward it.';
    "ALB:pq:pq"           '<b class="pq">Post-quantum on both hops.</b> The PQ policy lets your browser negotiate hybrid ML-KEM, and the ALB uses it toward the server too.';
    "NLB:classic:classic" '<b class="cl">Classical on both hops.</b> This server offers only classical groups on 443, and the NLB follows the listener&rsquo;s policy toward its target as well.';
    "NLB:pq:pq"           '<b class="pq">Post-quantum on both hops.</b> The PQ policy lets your browser negotiate hybrid ML-KEM, and the NLB uses it toward the server too.';
    "~:pq$"               'Hop 2 to this server is <b class="pq">post-quantum</b>.';
    default               'Hop 2 to this server is <b class="cl">classical</b>.';
}

# The client: behind the ALB it is in X-Forwarded-For; the NLB keeps the
# client's own address.
map $http_x_forwarded_for $lab_client {
    ""      $remote_addr;
    default "$http_x_forwarded_for (via $remote_addr)";
}

log_format lab '$remote_addr [$time_local] $lab_lb:$server_port '
               '$ssl_protocol kx=$lab_kx_group "$request" $status';
EOF

# ------------------------------------------------------------------------------
# NGINX servers
# ------------------------------------------------------------------------------
# One server per port, because the key exchange groups are the difference:
#
#   443   classical groups only. The ALB offers its targets the hybrid
#         ML-KEM groups whatever the listener's policy, so without this the
#         ALB's classic listener would be post-quantum on hop 2. Limiting
#         443 makes both classic listeners classical end to end.
#   8443  the hybrid ML-KEM groups first, then the classical ones: a load
#         balancer that offers ML-KEM gets it, one that does not still
#         connects.
#
# Each server has its own listening port, so each gets its own SSL context
# and its own ssl_ecdh_curve. Everything else is shared in lab-site.conf.
# TLS 1.2 stays on because NLB HTTPS health checks fail against TLS
# 1.3-only targets.
# ------------------------------------------------------------------------------

mkdir -p /etc/nginx/snippets
cat > /etc/nginx/snippets/lab-site.conf <<EOF
ssl_certificate     $${CERT_DIR}/backend.crt;
ssl_certificate_key $${CERT_DIR}/backend.key;
ssl_protocols       TLSv1.2 TLSv1.3;

access_log /var/log/nginx/lab.log lab;
root       /var/www/lab;

location = /health {
    default_type text/plain;
    return 200 "ok\n";
}

location / {
    default_type text/html;
    try_files    /index.html =404;
    add_header   Cache-Control "no-store" always;

    sub_filter_once off;
    sub_filter '@LB@'           '\$lab_lb';
    sub_filter '@LB_NAME@'      '\$lab_lb_name';
    sub_filter '@PORT@'         '\$server_port';
    sub_filter '@POLICY@'       '\$lab_policy';
    sub_filter '@KIND_TITLE@'   '\$lab_kind_title';
    sub_filter '@HOP1@'         '\$lab_hop1';
    sub_filter '@HOP1_KX@'      '\$lab_hop1_kx';
    sub_filter '@HOP1_TAG@'     '\$lab_hop1_tag';
    sub_filter '@HOP2@'         '\$lab_hop2';
    sub_filter '@HOP2_TAG@'     '\$lab_hop2_tag';
    sub_filter '@KX_GROUP@'     '\$lab_kx_group';
    sub_filter '@VERDICT@'      '\$lab_verdict';
    sub_filter '@TLS_PROTOCOL@' '\$ssl_protocol';
    sub_filter '@TLS_CIPHER@'   '\$ssl_cipher';
    sub_filter '@PEER_GROUPS@'  '\$ssl_curves';
    sub_filter '@CLIENT@'       '\$lab_client';
    sub_filter '@TIME@'         '\$time_iso8601';
}
EOF

cat > /etc/nginx/sites-available/lab <<'EOF'
# Classic listeners: classical groups only.
server {
    listen 443 ssl default_server;
    ssl_ecdh_curve X25519:prime256v1:secp384r1;
    include snippets/lab-site.conf;
}

# Post-quantum listeners: hybrid ML-KEM first, classical as a fallback.
server {
    listen 8443 ssl default_server;
    ssl_ecdh_curve X25519MLKEM768:SecP256r1MLKEM768:SecP384r1MLKEM1024:X25519:prime256v1:secp384r1;
    include snippets/lab-site.conf;
}
EOF
ln -sf /etc/nginx/sites-available/lab /etc/nginx/sites-enabled/lab

nginx -t
systemctl enable nginx
systemctl restart nginx

mkdir -p /var/lib/pq-tls
touch /var/lib/pq-tls/ready
