# Post-Quantum TLS on AWS — ALB and NLB, Classic versus ML-KEM

Traffic you encrypt today can be recorded today and decrypted later. A large
enough quantum computer would break the elliptic-curve key exchange (X25519,
P-256) that protects almost every TLS connection, and an attacker doesn't
need that computer yet to collect the ciphertext. This is the **"harvest
now, decrypt later"** problem. It is why the TLS key exchange is the first
part of the internet moving to post-quantum cryptography.

The fix that browsers, OpenSSL and AWS have settled on is a **hybrid key
exchange**: **X25519MLKEM768** runs classical X25519 and **ML-KEM-768**
(the NIST post-quantum KEM, FIPS 203) side by side and combines the two
secrets. An attacker has to break both. Chrome, Edge and Firefox already
offer it by default, and so does **OpenSSL 3.5**.

Since November 2025, **Application and Network Load Balancers** support it
too, through security policies with `PQ` in their names. It is **opt-in**:
a listener keeps its classical policy until you change it. Nothing else
changes and it costs nothing extra. The certificate stays the same (still
RSA or ECDSA), and clients that don't know ML-KEM still connect.

This lab puts the two side by side on **one ALB and one NLB**:

* **Port 443** uses a classic policy (`ELBSecurityPolicy-TLS13-1-2-2021-06`).
* **Port 8443** uses a post-quantum policy
  (`ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09`).

Behind both sits one NGINX backend on Ubuntu 26.04 with OpenSSL 3.5. It
offers only classical groups on 443 and adds hybrid ML-KEM on 8443, so each
classic listener is classical end to end and each post-quantum listener is
post-quantum end to end. Every URL serves a demo page that draws the request's two hops, browser to load
balancer and load balancer to server, each coloured amber for classical or
green for post-quantum. `validate.sh` checks each listener with the
`openssl` on your workstation. Both load balancers log the key exchange of
every client handshake to S3, and `logs.sh` reads it back.

It uses **Terraform** and a few shell scripts to build, prove and tear down
the lab.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="architecture-dark.svg">
  <img alt="A workstation with OpenSSL 3.5 connects to an ALB on 443 with the classic policy, which negotiates X25519, and on 8443 with the post-quantum policy, which negotiates X25519MLKEM768. It connects to an NLB on the same two ports. Both load balancers use one ACM certificate and write each handshake's key exchange to an S3 bucket that logs.sh reads. Both load balancers reach the NGINX backend with X25519 on 443, where it offers only classical groups, and with X25519MLKEM768 on 8443. The backend sits in a private subnet and reaches out through a NAT gateway." src="architecture-light.svg">
</picture>

Regenerate the diagrams with `python make_diagram.py`.

## Classic and post-quantum listeners

| Listener | Policy | Key exchange groups | Result with OpenSSL 3.5 |
|---|---|---|---|
| ALB / NLB `:443` | `ELBSecurityPolicy-TLS13-1-2-2021-06` | classical only | `X25519` |
| ALB / NLB `:8443` | `ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09` | `X25519MLKEM768`, `SecP256r1MLKEM768`, `SecP384r1MLKEM1024`, plus classical | `X25519MLKEM768` |

AWS publishes six `-PQ-2025-09` policies for each load balancer type, with
the same TLS version and cipher range as their classical counterparts, plus
FIPS variants. `TLS13-1-2-Res-PQ` is the one AWS recommends. It allows TLS
1.3 and 1.2, so the lab can show that a TLS 1.2 client still connects (with
a classical exchange). `ELBSecurityPolicy-TLS13-1-3-PQ-2025-09` is the strict
choice that refuses TLS 1.2. Hybrid key exchange only exists in TLS 1.3.
Both policies are Terraform variables (`classic_policy`, `pq_policy`).

### Why ports, not paths

A security policy belongs to a **listener**. The key exchange is settled
during the TLS handshake, before the ALB has seen a host name in a request
or a path. Path rules and host rules only choose where an already-decrypted
request goes. So comparing two policies on one load balancer means two
listeners, which means two ports. The alternative is a second ALB/NLB pair,
both on 443.

## What the tests show

`validate.sh` runs every test against both load balancers from your
workstation. **Negotiated** is the handshake `openssl s_client` made with the
listener. **Backend hop** is what NGINX reports for its own connection,
fetched through the same listener with `curl`.

| # | Listener | Client | ALB negotiated | ALB backend hop | NLB negotiated | NLB backend hop |
|---|---|---|---|---|---|---|
| 1 | 443 classic | default | X25519 | X25519 | X25519 | X25519 |
| 2 | 8443 PQ | default | **X25519MLKEM768** | X25519MLKEM768 | **X25519MLKEM768** | X25519MLKEM768 |
| 3 | 8443 PQ | X25519 only | X25519 | X25519MLKEM768 | X25519 | X25519MLKEM768 |
| 4 | 443 classic | ML-KEM only | refused | – | refused | – |
| 5 | 8443 PQ | TLS 1.2 | TLS 1.2 X25519 | X25519MLKEM768 | TLS 1.2 X25519 | X25519MLKEM768 |

What to take from it:

* **Test 2:** the post-quantum listener gives a modern client a hybrid
  ML-KEM key exchange, with no change on the client side.
* **Tests 3 and 5:** the post-quantum policy is backward compatible. A
  client that doesn't offer ML-KEM, or only speaks TLS 1.2, still connects
  with a classical exchange. Switching a listener is safe for old clients.
* **Test 4:** the classic listener has no ML-KEM at all. A client that
  insists on it gets no handshake.
* **The backend hop follows the port.** `validate.sh` checks it: X25519
  behind 443, X25519MLKEM768 behind 8443, whatever the client offered.
* **The backend decides the ALB's hop 2, not the listener.** The ALB offers
  its targets the full hybrid ML-KEM group list from **both** listeners, so
  when the backend allowed ML-KEM on 443 too, the ALB's classic listener
  reached it with X25519MLKEM768. The NLB follows the listener: from the
  classic listener it offers only classical groups. AWS's documentation
  maps each listener policy to a backend policy but doesn't spell this out
  (observed in us-east-1 in December 2026). The lab therefore limits 443 on
  the backend to `X25519:prime256v1:secp384r1`, which makes the ALB match
  the NLB. To see the ALB's own behaviour again, give the 443 server in
  `backend.sh.tpl` the same `ssl_ecdh_curve` as 8443.

## The demo pages

Each of the four URLs serves a page built for presenting. It names the
load balancer and listener in large type, shows the listener's policy, and
draws the request's path:

```
Your browser ──hop 1──▶ ALB or NLB ──hop 2──▶ This server (NGINX)
```

* **Hop 1** is your browser's handshake with the load balancer. The load
  balancer ends that TLS, so the server never sees it. The page shows what
  the listener's policy gives a modern browser: `X25519` on 443,
  `X25519MLKEM768` on 8443. Confirm it in the browser: in Chrome or Edge,
  open DevTools, then **Privacy and security** (formerly **Security**).
* **Hop 2** is the load balancer's own TLS connection to the server, and it
  is **measured**: NGINX reports the key exchange of the connection it is
  on.

Amber means classical, green means post-quantum. One line under the
picture says what you are looking at:

| URL | Hop 1 | Hop 2 | The page says |
|---|---|---|---|
| `https://pq-alb.<zone>/` | X25519 | X25519 | Classical on both hops |
| `https://pq-alb.<zone>:8443/` | X25519MLKEM768 | X25519MLKEM768 | Post-quantum on both hops |
| `https://pq-nlb.<zone>/` | X25519 | X25519 | Classical on both hops |
| `https://pq-nlb.<zone>:8443/` | X25519MLKEM768 | X25519MLKEM768 | Post-quantum on both hops |

<table>
  <tr>
    <td><img alt="ALB port 443 page: classic listener, both hops X25519 in amber" src="images/demo-alb-443.png"></td>
    <td><img alt="ALB port 8443 page: post-quantum listener, both hops X25519MLKEM768 in green" src="images/demo-alb-8443.png"></td>
  </tr>
  <tr>
    <td><img alt="NLB port 443 page: classic listener, both hops X25519 in amber" src="images/demo-nlb-443.png"></td>
    <td><img alt="NLB port 8443 page: post-quantum listener, both hops X25519MLKEM768 in green" src="images/demo-nlb-8443.png"></td>
  </tr>
</table>

A suggested order for a demo is NLB 443, then NLB 8443: the same load
balancer turns from amber to green by changing only the listener policy.
The ALB does the same on 443 and 8443. Then `./logs.sh` shows AWS's own
record of each handshake.

## Prerequisites

* [An AWS Account](https://aws.amazon.com/console/)
* A **public Route 53 hosted zone** for your domain, delegated from the
  registrar. This lab uses `mikes-cloud-solutions.com`; set `ZONE_NAME` in
  `lab.env` (the only place it lives) to use your own. The host labels
  (`pq-alb`, `pq-nlb`) are Terraform variables with defaults.
* [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)
* [Terraform](https://developer.hashicorp.com/terraform/install)
* **OpenSSL 3.5 or newer** on your workstation, and a `curl` linked against
  it (Ubuntu 26.04 has both). Older OpenSSL doesn't know ML-KEM, so every
  connection would look classical.
* `jq` and `dig` in PATH

`check_env.sh` checks all of these, including `openssl version` and ML-KEM
support. It also confirms that public DNS for the zone points at the
Route 53 name servers.

## Download

```bash
git clone https://github.com/mamonaco1973/aws-post-quantum-tls-lab.git
cd aws-post-quantum-tls-lab
```

## Deploy

```bash
./apply.sh
```

`apply.sh`:
1. `check_env.sh`: tools, OpenSSL 3.5, AWS credentials, hosted zone and
   delegation.
2. `terraform apply` in `01-lb/`: VPC with public and private subnets and a
   NAT gateway, the ACM certificate and its DNS validation, the S3 log
   bucket, the backend, the ALB, the NLB, their listeners and the `pq-alb`
   and `pq-nlb` alias records.
3. Waits, through SSM Run Command, for the backend to finish its user data
   and start NGINX.
4. Waits for all four target groups to report the backend healthy.
5. `validate.sh`.

Terraform takes about 4 minutes, most of it the ALB and NLB (about two and a
half minutes each, in parallel). Before testing, `validate.sh` then waits
until every node of both load balancers completes clean handshakes on both
TLS listeners. A **new NLB's TLS listeners can take about 10 minutes to
reach every node** (see the notes below), so the first validation can sit at
that step for a while.

## Validate

```bash
./validate.sh
```

```
============================================================
Post-Quantum TLS Lab - Validation Output
============================================================

NOTE: Classic (443):   ELBSecurityPolicy-TLS13-1-2-2021-06
NOTE: PQ (8443):       ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09
NOTE: Local OpenSSL:   3.5.5

NOTE: Waiting for every load balancer node to complete TLS handshakes.

#   Listener  Client       Negotiated              Backend hop             Check
--  --------  -----------  ----------------------  ----------------------  -----
1   ALB 443   default      TLSv1.3 X25519          TLSv1.3 X25519          PASS
2   ALB 8443  default      TLSv1.3 X25519MLKEM768  TLSv1.3 X25519MLKEM768  PASS
3   ALB 8443  X25519 only  TLSv1.3 X25519          TLSv1.3 X25519MLKEM768  PASS
4   ALB 443   ML-KEM only  refused                 -                       PASS
5   ALB 8443  TLS 1.2      TLSv1.2 X25519          TLSv1.3 X25519MLKEM768  PASS
1   NLB 443   default      TLSv1.3 X25519          TLSv1.3 X25519          PASS
2   NLB 8443  default      TLSv1.3 X25519MLKEM768  TLSv1.3 X25519MLKEM768  PASS
3   NLB 8443  X25519 only  TLSv1.3 X25519          TLSv1.3 X25519MLKEM768  PASS
4   NLB 443   ML-KEM only  refused                 -                       PASS
5   NLB 8443  TLS 1.2      TLSv1.2 X25519          TLSv1.3 X25519MLKEM768  PASS

NOTE: Demo pages (hop 1 browser -> LB, hop 2 LB -> server):
NOTE:   https://pq-alb.mikes-cloud-solutions.com/       ALB, classic listener
NOTE:   https://pq-alb.mikes-cloud-solutions.com:8443/  ALB, post-quantum listener
NOTE:   https://pq-nlb.mikes-cloud-solutions.com/       NLB, classic listener
NOTE:   https://pq-nlb.mikes-cloud-solutions.com:8443/  NLB, post-quantum listener
NOTE: AWS's own record of each handshake: ./logs.sh (logs land every ~5 minutes).

NOTE: All tests passed.
```

The checks connect to the load balancers' own AWS names and send the lab
name as SNI. That way a fresh alias record that hasn't reached your
resolver yet can't fail them. You can repeat any test by hand:

```bash
# Post-quantum listener: look for "Negotiated TLS1.3 group: X25519MLKEM768"
openssl s_client -connect pq-alb.<zone>:8443 -servername pq-alb.<zone> </dev/null

# Classic listener: OpenSSL prints a classical TLS 1.3 group as
# "Peer Temp Key: X25519, 253 bits" instead
openssl s_client -connect pq-alb.<zone>:443 -servername pq-alb.<zone> </dev/null

# Force a classical client against the post-quantum listener
openssl s_client -connect pq-alb.<zone>:8443 -servername pq-alb.<zone> -groups X25519 </dev/null
```

### In a browser

See [The demo pages](#the-demo-pages) below.

## Logs: AWS's own record

```bash
./logs.sh        # last 20 handshakes per load balancer
./logs.sh -v     # plus one raw line of each log
```

The ALB's **connection logs** (not its access logs, which have no
key-exchange field) and the NLB's **access logs** both record
`tls_keyexchange` for every client handshake. Both are delivered to
`s3://pq-tls-logs-<account-id>/` in files about every 5 minutes:

```
ALB connection logs (s3://pq-tls-logs-123456789012/alb/)

Time                         Client           Port  Protocol Key exchange
2026-12-08T00:06:10.341282Z  203.0.113.10     443   TLSv1.3  x25519
2026-12-08T00:06:10.483568Z  203.0.113.10     8443  TLSv1.3  X25519MLKEM768
2026-12-08T00:07:46.626244Z  198.51.100.27    443   TLSv1.2  -
2026-12-08T00:07:46.698903Z  198.51.100.27    443   TLSv1.1  -

NLB access logs (s3://pq-tls-logs-123456789012/nlb/)

Time                         Client           Port  Protocol Key exchange
2026-12-08T00:05:46          203.0.113.10     443   tlsv13   x25519
2026-12-08T00:05:47          203.0.113.10     8443  tlsv13   X25519MLKEM768
```

A `-` means the handshake didn't finish. Internet scanners find the
listeners within minutes and probe them with old TLS versions; the client
column tells your own tests apart. In production, these fields are how you measure
how much of your traffic is already post-quantum before you move more
listeners over.

## Teardown

```bash
./destroy.sh
```

Terraform owns everything in the lab: the load balancers, the backend, the
VPC, the ACM certificate and its validation records, and the log bucket
(`force_destroy` empties it). The hosted zone and its other records
are never touched.

## Cost

Per hour while the lab is up, in us-east-1:

* an ALB and an NLB (about $0.0225 an hour each, plus a small capacity-unit
  charge)
* a NAT gateway ($0.045 an hour plus $0.045 per GB through it)
* one `t3.micro` (about $0.0104 an hour) with an 8 GiB volume
* public IPv4 addresses for the load balancer nodes and the NAT gateway
  ($0.005 an hour each)

That is roughly **$0.13 an hour**; the NAT gateway is the biggest single
line. The post-quantum policies cost nothing extra. The ACM certificate is
free, and the S3 logs are a few kilobytes that expire after 7 days.

## Files

| Path | Purpose |
|------|---------|
| `01-lb/main.tf` | Providers and inputs, including `classic_policy` and `pq_policy` |
| `01-lb/network.tf` | VPC, public and private subnets, NAT gateway, ALB/NLB/backend security groups |
| `01-lb/cert.tf` | DNS-validated ACM certificate for `pq-alb` and `pq-nlb` |
| `01-lb/backend.tf` | Backend role (SSM only) and the private Ubuntu 26.04 backend |
| `01-lb/alb.tf` | ALB with connection logs, 443 and 8443 listeners, target groups, alias record |
| `01-lb/nlb.tf` | NLB with access logs, TLS 443 and 8443 listeners, target groups, alias record |
| `01-lb/logs.tf` | S3 log bucket and the policy both log services need |
| `01-lb/outputs.tf` | Names, policies, bucket, target groups |
| `01-lb/scripts/backend.sh.tpl` | NGINX: classical groups on 443, ML-KEM on 8443; the demo page |
| `lab.env` | The hosted zone name, sourced by the scripts and passed to Terraform |
| `check_env.sh` | Tools, OpenSSL 3.5 with ML-KEM, AWS login, zone delegation |
| `apply.sh` / `validate.sh` / `logs.sh` / `destroy.sh` | Lab lifecycle |
| `make_diagram.py` | Regenerates `architecture-{light,dark}.svg` |

## Notes from building it

* **A new NLB's TLS listeners take a while to reach every node.** For about
  10 minutes after creation, the NLB node in one Availability Zone reset
  most handshakes on both TLS listeners while the other node was fine. A
  TCP listener on the same node worked every time, so the network path and
  the backend were not the problem. The NLB's access log recorded those
  attempts as `Failed:UnmappedConnectionError`. `validate.sh` waits until
  every node of each load balancer completes five handshakes in a row
  before it tests. ALB nodes were ready as soon as the ALB was.
* **Mixing policies on one load balancer works.** A classic and a
  post-quantum listener sit side by side on the same ALB and the same NLB,
  with the same certificate.
* **OpenSSL names the group in two different ways.** On a hybrid exchange it
  prints `Negotiated TLS1.3 group: X25519MLKEM768`. On a classical TLS 1.3
  exchange it prints only `Peer Temp Key: X25519`. `validate.sh` reads both.
* **NGINX needs nothing special on Ubuntu 26.04.** OpenSSL 3.5 offers the
  hybrid groups by default. The lab sets `ssl_ecdh_curve` per port (one
  `server` block each, sharing `snippets/lab-site.conf`): classical only on
  443, hybrid first on 8443. It also maps the hybrid code points (`0x11ec`
  X25519MLKEM768, `0x11eb` SecP256r1MLKEM768, `0x11ed` SecP384r1MLKEM1024) to
  names in case an NGINX build prints them in hex.
* **Keep TLS 1.2 on a TLS backend behind an NLB.** NLB HTTPS health checks
  fail against targets that only speak TLS 1.3, so the backend allows both.
* **The ALB logs the key exchange in connection logs, not access logs.**
  Field 13 of the connection log, `tls_keyexchange`. In the NLB's access log
  it is field 17. Values look like `x25519` or `X25519MLKEM768`.
* **Two log writers, two bucket policy statements.** ALB logs come from the
  Elastic Load Balancing account for the region (or the newer
  `logdelivery.elasticloadbalancing.amazonaws.com` principal). NLB logs come
  from `delivery.logs.amazonaws.com`, which also needs `s3:GetBucketAcl`.
* **Security group rule descriptions reject apostrophes.** A description
  like "backend's own TLS" fails the AWS pattern check at plan time.
* **The backend's certificate is self-signed, on purpose.** Neither load
  balancer checks the certificate a target presents, so the backend makes a
  ten-year self-signed one at boot and nothing ever has to renew it.
* **The user data is gzipped.** The bootstrap script carries the whole demo
  page, which takes it past EC2's 16 KB user data limit; Terraform sends it
  with `base64gzip()` and cloud-init unpacks it.
