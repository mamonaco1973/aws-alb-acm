# HTTPS on an AWS Load Balancer — Free ACM Certificate and DNS Validation

AWS Certificate Manager (ACM) gives you **public TLS certificates for free**,
and an **Application Load Balancer** can use them on an HTTPS listener. ACM
also renews them on its own, so nothing expires at 2 a.m. The catch is the
step in between. ACM won't issue a certificate until you prove you control
the domain, and a new certificate sits in **Pending validation** until you
do. That is where most people get stuck.

This lab builds everything first and leaves that part to you, **by hand**,
so you can see each piece:

* **`./apply.sh`** builds the whole lab in one Terraform apply, with
  nothing to wait for. The ALB serves HTTPS on `:443` with a
  **self-signed** certificate, `:80` redirects to HTTPS, and an NGINX
  backend in a private subnet answers the ALB over HTTPS with its own
  long-lived self-signed certificate. The real certificate is requested
  from ACM and left in **Pending validation**. No DNS records are created.
* **Step 1:** you point `alb-acm.<your zone>` at the ALB. The site loads,
  but the browser says **Not secure**.
* **Step 2:** you add ACM's validation CNAME to the zone. ACM finds it and
  the certificate becomes **Issued**.
* **Step 3:** you swap the listener's certificate from the self-signed one
  to the ACM one. Reload: **padlock**, issued by Amazon.
* **`./validate.sh`** checks all of it end to end.

`apply.sh` ends by printing steps 1–3 with your record names, values and
certificate ID filled in. Set `AUTO_VALIDATE=1` to see the hands-off
version, where Terraform does steps 1–3 itself. That is how you would
normally do it when the zone is in Route 53.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="architecture-dark.svg">
  <img alt="You add two records to the Route 53 zone: alb-acm pointing at the ALB, and the ACM validation CNAME. ACM looks the CNAME up and issues the certificate, and you swap it onto the ALB HTTPS listener in place of the self-signed certificate it started with. A browser looks up the name in Route 53, connects to the ALB over HTTPS on 443 (port 80 redirects to HTTPS), and the ALB forwards over HTTPS to an NGINX backend in a private subnet, which uses its own ten-year self-signed certificate and reaches out through a NAT gateway." src="architecture-light.svg">
</picture>

Regenerate the diagrams with `python make_diagram.py`.

## How DNS validation works

* **ACM gives you a random CNAME under your own domain.** It looks like
  this:

  ```
  _3f2a9c...e1.alb-acm.example.com.  CNAME  _8b07d4...51.xxxxxxxxxx.acm-validations.aws.
  ```

  Both sides are random strings that ACM made for this account and this
  name.
* **Only someone who controls the zone can publish it.** Anyone can
  *request* a certificate for any name. Making that exact random name exist
  in your domain's DNS is the proof that you own it.
* **ACM's validator looks the record up and issues the certificate.** It
  keeps checking for up to 72 hours. Once the record answers with the right
  value, which usually takes a few minutes, the status changes from
  `PENDING_VALIDATION` to `ISSUED`.
* **The same record keeps auto-renewal working. Leave it in place.** ACM
  certificates expire: the one in this lab, issued in December 2026, was
  valid for 198 days. ACM starts renewing well before that. It
  validates again through the **same** CNAME, with no action from
  you, as long as the record is still there and the certificate is in use.
  Delete the record and the renewal stalls. You then get an email from AWS
  and, if no one acts, an expired certificate on your load balancer.
* **The record goes wherever your domain's DNS is served.** That is not
  always AWS. If the domain's name servers are at GoDaddy, Cloudflare,
  Namecheap or your company's DNS, add the CNAME there. ACM doesn't care
  who hosts it, only that public DNS returns it. This lab uses a Route 53
  zone.

The CNAME is the same each time. Request another certificate for the same
name from the same AWS account and ACM hands out the same validation
record. If it is still in DNS, the new certificate is issued within
minutes with no work at all. That is why `destroy.sh` deletes it: the next
run of the lab should start at **Pending validation** again.

Email validation also exists, but the email goes to addresses like
`admin@` the domain, and it has to be repeated for every renewal. DNS
validation is what AWS recommends.

### Why a self-signed certificate first?

An HTTPS listener can't exist without a certificate, and it won't take one
that is still pending. Starting on a self-signed certificate lets the whole
lab, ALB included, build in one go with nothing waiting. It also gives the
"before" picture: the browser connects and encrypts, but warns, because no
authority it trusts vouches for the certificate. Terraform generates it
with its `tls` provider and imports it into ACM. A listener only takes
certificates from ACM or IAM, so the ACM list shows it as **Imported**,
next to the requested one, which is **Amazon issued**.

### Two TLS hops, two kinds of certificate

TLS ends at the ALB, and the ALB opens a second TLS connection to the
backend:

| Hop | Certificate | Who checks it |
|---|---|---|
| browser → ALB | the ACM certificate (self-signed until step 3) | **the browser**, against the certificate authorities it trusts |
| ALB → backend | the backend's own **self-signed certificate, valid for ten years**, made at boot | **nobody**: the ALB encrypts to its targets but does not validate their certificates |

That is why the same kind of certificate is wrong on the front and fine on
the back. The front certificate has to come from a CA that browsers trust,
and ACM gives you one for free that renews itself. The back certificate
only has to encrypt the hop inside the VPC, so a long-lived self-signed one
means nothing to buy, trust or renew. An ACM public certificate couldn't go
on the instance anyway: ACM never hands out its private key.

The browser-facing hop is also **post-quantum**. The `:443` listener uses
`ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09`, AWS's recommended policy plus
hybrid ML-KEM key exchange. Current Chrome, Edge and Firefox (and OpenSSL
3.5) negotiate `X25519MLKEM768` with it; older clients still connect with
classical X25519. The policy costs nothing extra, and it is independent of
the certificate: the ACM certificate stays an ordinary RSA one.

The demo page shows both hops: how you reached the ALB
(`X-Forwarded-Proto`, which the ALB adds) and how the ALB reached the
server (NGINX's own `$ssl_protocol`).

## The manual steps

After `./apply.sh` finishes, it prints these steps with this lab's values
filled in (this is `./steps.sh`):

```
============================================================
Manual steps (README: The manual steps)
============================================================

Step 1  Point alb-acm.mikes-cloud-solutions.com at the ALB
        Route 53 > Hosted zones > mikes-cloud-solutions.com > Create record
          Record name:  alb-acm
          Record type:  CNAME
          Value:        alb-acm-447462456.us-east-1.elb.amazonaws.com
        Open https://alb-acm.mikes-cloud-solutions.com/
        The page loads, but the browser says "Not secure".

Step 2  Validate the ACM certificate
        Route 53 > Hosted zones > mikes-cloud-solutions.com > Create record
          Record name:  _4e527f4af8e4b9ab985836ca59405fc1.alb-acm
          Record type:  CNAME
          Value:        _c39bbb0dba28ffc8d4a949552e1ae2ad.wzccmgtwzk.acm-validations.aws.
        Check it:
          dig +short CNAME _4e527f4af8e4b9ab985836ca59405fc1.alb-acm.mikes-cloud-solutions.com. @ns-1241.awsdns-27.org
        Certificate Manager: wait for Issued (a few minutes).

Step 3  Put the ACM certificate on the HTTPS listener
        EC2 > Load balancers > alb-acm > Listeners and rules
        > select HTTPS:443 > Manage listener > Edit listener
        > Default SSL/TLS server certificate > From ACM > alb-acm.mikes-cloud-solutions.com
          certificate ID c76c7412-e7a8-43d6-a8d6-85fca2e7b903
        Save, then reload the page: padlock, issued by Amazon.

Then run ./validate.sh
============================================================
```

The record names are printed the way the Route 53 console's **Record
name** box wants them, without the zone, which the console adds itself.
Many DNS hosts do the same, and pasting the full name gives you a doubled
name such as `...alb-acm.example.com.example.com`.

To print them again, run `./steps.sh`. `./validate.sh` also prints the
steps that are still open, after its results.

Before step 1, the ALB already answers at its own AWS name,
`https://alb-acm-<id>.us-east-1.elb.amazonaws.com/` (`apply.sh` and
`validate.sh` print the URL). Expect a warning there too: the certificate
is self-signed, and it's for `alb-acm.<your zone>`, not the AWS name.

### Step 1: point the name at the ALB

**Route 53 console** → **Hosted zones** → your zone → **Create record**:

| Field | Value |
|---|---|
| Record name | `alb-acm` |
| Record type | `CNAME` |
| Value | the ALB's DNS name from `apply.sh`, `alb-acm-<id>.us-east-1.elb.amazonaws.com` |

Then **Create records**. An alias record works just as well: switch on
**Alias**, choose **Alias to Application and Classic Load Balancer**,
region `us-east-1`, then the `alb-acm` load balancer, with record type `A`.

Open `https://alb-acm.<your zone>/`. The page loads, but not cleanly:

* Chrome and Edge stop at **Your connection is not private**
  (`NET::ERR_CERT_AUTHORITY_INVALID`). **Advanced** → **Continue** shows
  the page with **Not secure** in the address bar.
* Click **Not secure** → **Certificate details**. The certificate is for
  the right name, but it's issued by itself: `alb-acm lab (self-signed)`.

The connection is encrypted either way. What's missing is a certificate
authority the browser trusts to say this really is your site.

A name that you looked up before the record existed can stay "not found"
in your local DNS cache for up to 15 minutes. That's Route 53's default:
resolvers keep a "no such name" answer for the lesser of the zone's SOA
TTL (900 seconds) and its minimum field. If the browser can't find the
site, flush the cache or wait.

### Step 2: validate the ACM certificate

**Certificate Manager console** → **List certificates**. Two certificates
have the lab's name:

| Type | Status | What it is |
|---|---|---|
| Imported | Issued | the self-signed certificate the ALB uses now |
| Amazon issued | **Pending validation** | the real one |

Open the **Amazon issued** certificate. Under **Domains** it shows the
**CNAME name** and **CNAME value**, the same record `apply.sh` printed.
Add it in Route 53, in the same zone as step 1:

| Field | Value |
|---|---|
| Record name | the CNAME name without the zone, `_<random>.alb-acm` |
| Record type | `CNAME` |
| Value | the CNAME value, `_<random>.<random>.acm-validations.aws.` |

Then **Create records**. Check it yourself with the `dig` command that
`apply.sh` printed. It asks one of your zone's own name servers directly,
so a stale local cache can't fool it:

```bash
dig +short CNAME _<random>.alb-acm.example.com. @ns-123.awsdns-45.com
```

Refresh the certificate page until the status is **Issued**, which usually
takes a few minutes.

The certificate page also has a **Create records in Route 53** button that
writes this record for you. The lab skips it so you can see what the record
is; `AUTO_VALIDATE=1` does the same thing from Terraform.

### Step 3: put the ACM certificate on the listener

**EC2 console** → **Load Balancers** → `alb-acm` → **Listeners and rules**
→ select **HTTPS:443** → **Manage listener** → **Edit listener**. Under **Default
SSL/TLS server certificate**:

* **Certificate source:** From ACM
* **Certificate:** the `alb-acm.<your zone>` certificate whose ID matches
  the one `apply.sh` printed. Both certificates have the same name, and
  the ID tells them apart.

**Save changes**, then reload the page. The warning is gone. The padlock's
certificate details now say it was issued by **Amazon**, through an
`Amazon RSA 2048` intermediate, and chain to an Amazon root that browsers
trust. ACM rotates its intermediates, so the letter and number after
`2048` change from one certificate to the next; `validate.sh` only checks
that the issuer is Amazon.

The same change from the CLI:

```bash
aws elbv2 modify-listener \
  --listener-arn "$(terraform -chdir=01-alb output -raw https_listener_arn)" \
  --certificates CertificateArn="$(terraform -chdir=01-alb output -raw certificate_arn)"
```

Terraform won't undo this. The listener has `ignore_changes` on its
certificate, so a later `./apply.sh` leaves your choice alone.

### Then validate

```bash
./validate.sh
```

## The automatic way

```bash
AUTO_VALIDATE=1 ./apply.sh
```

Terraform does steps 1–3 itself, the usual way in Terraform:

* an alias `A` record for `alb-acm.<your zone>`
* an `aws_route53_record` for each of the certificate's
  `domain_validation_options`
* an `aws_acm_certificate_validation` resource that waits until ACM
  reports `ISSUED`, which the `:443` listener takes its certificate from

That is the only path where anything waits. It is usually a few minutes,
spent while the rest of the lab builds. `apply.sh` then runs `validate.sh`
by itself. The validation record is still there afterwards and still
needed for renewals; the only difference is that Terraform owns it.

Use one mode for the life of a deployment. To switch, run `./destroy.sh`
first.

## Prerequisites

* [An AWS Account](https://aws.amazon.com/console/)
* A **domain whose public DNS you can add records to**, at any DNS host:
  Route 53, GoDaddy, Cloudflare, Namecheap or your company's DNS. This lab
  uses `mikes-cloud-solutions.com`; set `ZONE_NAME` in `lab.env` to use
  your own. `HOST_NAME` (default `alb-acm`) is the label in front of it.
  Only `AUTO_VALIDATE=1` needs a **Route 53 hosted zone** for the domain in
  this account, because Terraform writes the records there.
* [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)
* [Terraform](https://developer.hashicorp.com/terraform/install)
* `jq`, `dig`, `curl` and `openssl` in PATH

`check_env.sh` checks all of these. It finds the name servers that public
DNS gives for the domain: if this account's Route 53 hosted zone is the
one they point at, `steps.sh` prints Route 53's menu path and `destroy.sh`
deletes your records for you; otherwise the steps say "at the DNS host
for your domain" and `destroy.sh` lists the records for you to delete.
With `AUTO_VALIDATE=1`, a domain that Route 53 doesn't serve is an error.

## Download

```bash
git clone https://github.com/mamonaco1973/aws-alb-acm.git
cd aws-alb-acm
```

## Deploy

```bash
./apply.sh                    # then the manual steps
AUTO_VALIDATE=1 ./apply.sh    # Terraform does the steps too
```

`apply.sh`:
1. `check_env.sh`: tools, AWS credentials, and where the domain's DNS is
   hosted (Route 53 is required only with `AUTO_VALIDATE=1`).
2. `terraform apply` in `01-alb/`: the VPC with public and private subnets
   and a NAT gateway, the backend, the self-signed certificate, the ALB
   with its `:443` and `:80` listeners, and the ACM certificate request.
   About 3 minutes, most of it the ALB (about 2½ minutes) and the NAT
   gateway, which build in parallel. Nothing waits on the certificate.
3. Waits for the ALB's health check to report the backend healthy, so the
   page works as soon as the name points at the ALB.
4. Prints the ALB's URL and the manual steps (`steps.sh`), or with
   `AUTO_VALIDATE=1` runs `validate.sh`.

## Validate

```bash
./validate.sh
```

After all three steps:

```
============================================================
ALB + ACM DNS Validation Lab - Validation Output
============================================================

NOTE: Site:         https://alb-acm.mikes-cloud-solutions.com/
NOTE: ALB:          https://alb-acm-447462456.us-east-1.elb.amazonaws.com/
NOTE: Certificate:  c76c7412-e7a8-43d6-a8d6-85fca2e7b903
NOTE: Expires:      2027-06-30T16:39:35-04:00
NOTE: Renewal:      ELIGIBLE

#  Check               Result                                             Status
-- ------------------  -------------------------------------------------  ------
1  Site record         CNAME -> ALB                                       PASS
2  Validation CNAME    matches what ACM expects                           PASS
3  ACM status          ISSUED                                             PASS
4  Listener cert       ACM certificate c76c7412...                        PASS
5  HTTPS               200, backend page, certificate trusted             PASS
6  Backend hop         TLSv1.3, self-signed backend certificate           PASS
7  Certificate issuer  Amazon RSA 2048 S18                                PASS
8  HTTP redirect       301 to https://alb-acm...                          PASS

NOTE: All checks passed. https://alb-acm.mikes-cloud-solutions.com/ is live with a
NOTE: certificate from ACM, which renews it through the same CNAME.
```

| # | Check | What it proves | Step |
|---|---|---|---|
| 1 | Site record | `alb-acm.<zone>` points at the ALB, as a CNAME or an alias | 1 |
| 2 | Validation CNAME | the zone's name server returns the value ACM expects (needed for renewals) | 2 |
| 3 | ACM status | the certificate is `ISSUED` | 2 |
| 4 | Listener cert | `:443` uses the ACM certificate, not the self-signed one | 3 |
| 5 | HTTPS | `https://alb-acm.<zone>/` returns the backend page with the certificate checked, as a browser would (`curl` without `-k`) | 3 |
| 6 | Backend hop | the page says the ALB reached the backend over TLS 1.2 or 1.3 | – |
| 7 | Certificate issuer | the ALB presents a certificate for the lab name, issued by Amazon | 3 |
| 8 | HTTP redirect | `http://` answers `301` to `https://` | – |

Run it at any point. Each failure names the step it is waiting for, and
the instructions for every step still open follow the results, with this
lab's values filled in. Straight after `apply.sh`, before any manual step:

```
============================================================
ALB + ACM DNS Validation Lab - Validation Output
============================================================

NOTE: Site:         https://alb-acm.mikes-cloud-solutions.com/
NOTE: ALB:          https://alb-acm-447462456.us-east-1.elb.amazonaws.com/
NOTE: Certificate:  c76c7412-e7a8-43d6-a8d6-85fca2e7b903
NOTE: Expires:      not issued yet
NOTE: Renewal:      INELIGIBLE

#  Check               Result                                             Status
-- ------------------  -------------------------------------------------  ------
1  Site record         no record yet (step 1)                             FAIL
2  Validation CNAME    not found (step 2)                                 FAIL
3  ACM status          PENDING_VALIDATION (step 2)                        FAIL
4  Listener cert       still the self-signed certificate (step 3)         FAIL
5  HTTPS               certificate not trusted (self-signed)              FAIL
6  Backend hop         TLSv1.3, self-signed backend certificate           PASS
7  Certificate issuer  self-signed (step 3)                               FAIL
8  HTTP redirect       301 to https://alb-acm...                          PASS

ERROR: 6 check(s) failed.

(then the instructions for every step still open, as above)
```

The DNS checks ask the zone's own name server, and checks 5–8 connect to
the ALB's own AWS name while sending the lab name for SNI, `Host` and the
certificate check. That way a local DNS cache can't fail them.

## Teardown

```bash
./destroy.sh
```

1. `terraform destroy`: the ALB, the backend, the VPC and both
   certificates (and, after `AUTO_VALIDATE=1`, Terraform's DNS records).
   The `:443` listener goes before the requested certificate, because ACM
   won't delete a certificate that a listener still uses.
2. The two records you added in the manual steps, deleted with the AWS CLI
   when this account's Route 53 hosted zone serves the domain: the
   `alb-acm` record (CNAME or alias, only if it points at a load balancer)
   and the validation CNAME. A record that is already gone is skipped. At
   any other DNS host, `destroy.sh` lists the two records for you to
   delete there. Do delete the validation CNAME: ACM gives the next
   certificate for the same name the same record, so a leftover one skips
   step 2.

The hosted zone and its other records are never touched. `destroy.sh` is
safe to run again, and it works at any point, before or after the manual
steps.

## Cost

Per hour while the lab is up, in us-east-1:

* an ALB (about $0.0225 an hour, plus a small capacity-unit charge)
* a NAT gateway ($0.045 an hour plus $0.045 per GB through it)
* one `t3.micro` (about $0.0104 an hour) with an 8 GiB volume
* public IPv4 addresses for the ALB nodes and the NAT gateway ($0.005 an
  hour each)

That is roughly **$0.10 an hour**, and the NAT gateway is the biggest single
line. **The ACM public certificate is free**, and so are its renewals and
the imported self-signed one. You pay only for the load balancer that uses
them. If your domain is in Route 53, the hosted zone you already have costs
$0.50 a month.

## Files

| Path | Purpose |
|------|---------|
| `lab.env` | `ZONE_NAME` and `HOST_NAME`, sourced by the scripts and passed to Terraform |
| `01-alb/main.tf` | Providers and inputs, including `auto_validate` |
| `01-alb/cert.tf` | The self-signed certificate (imported into ACM), the ACM certificate request, and with `auto_validate` its validation record and wait |
| `01-alb/network.tf` | VPC, public and private subnets, NAT gateway, ALB and backend security groups |
| `01-alb/backend.tf` | Backend role (SSM only) and the private Ubuntu 26.04 instance |
| `01-alb/alb.tf` | ALB, target group, `:443` listener (self-signed, `ignore_changes` on its certificate), `:80` redirect, alias record with `auto_validate` |
| `01-alb/outputs.tf` | Certificate ARNs, the validation record, the ALB's DNS name, the listener |
| `01-alb/scripts/backend.sh.tpl` | The backend's ten-year self-signed certificate, NGINX on 443, and the demo page |
| `check_env.sh` | Tools, AWS login, where the domain's DNS is hosted |
| `dns.sh` | Sourced helper: the domain's own name server from public DNS, and the Route 53 hosted zone if this account's serves the domain |
| `apply.sh` / `validate.sh` / `destroy.sh` | Lab lifecycle |
| `steps.sh` | Prints the manual steps with this lab's values; `./steps.sh 2 3` prints only those |
| `make_diagram.py` | Regenerates `architecture-{light,dark}.svg` |

## Notes from building it

* **ACM reused the same validation CNAME every time.** Four certificate
  requests for `alb-acm.mikes-cloud-solutions.com` over one day, each
  deleted before the next, all got the same `_4e527f...` record. That is
  why `destroy.sh` deletes it: a leftover record skips step 2.
* **An ALB listener won't take a pending certificate**, and an HTTPS
  listener needs one to exist. Earlier versions of this lab waited for
  `ISSUED` before creating `:443` (in Terraform, or with a polling script).
  Starting on a self-signed certificate removed every wait from the manual
  path, and it gives the video its "Not secure" before-picture.
* **A target group runs no health checks until a listener forwards to
  it.** The `:80` listener only redirects, so the backend reports healthy
  only once `:443` exists.
* **The ALB's redirect keeps the port it is given.** With `port = "443"`
  the `Location` header is `https://alb-acm.<zone>:443/`. Browsers treat it
  the same as `https://alb-acm.<zone>/`.
* **`terraform output -raw` exits 0 with nothing on stdout when there is no
  state**, so `set -e` doesn't catch an undeployed lab. The scripts check
  for empty values instead.
* **Validation took about 4½ minutes** from adding the CNAME to `ISSUED`.
* **ACM rotates its intermediates.** Two certificates for the same name on
  the same day came from `Amazon RSA 2048 S19`, `S24`, `S20` and `S18`.
* **Timings** in us-east-1: the apply is about 3 minutes of Terraform
  (ALB 2m22s, NAT gateway 1m34s, in parallel) and about 4¾ minutes for
  the whole of `apply.sh`, including the health check. `destroy.sh` takes
  about 2 minutes.
