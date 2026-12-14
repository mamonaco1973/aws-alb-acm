# HTTPS on an AWS Load Balancer — Free ACM Certificate and DNS Validation

AWS Certificate Manager (ACM) gives you **public TLS certificates for free**,
and an **Application Load Balancer** can use them on an HTTPS listener with
one setting. ACM also renews them on its own, so nothing expires at 2 a.m.
The catch is the step in between. ACM won't issue a certificate until you
prove you control the domain, and a new certificate sits in **Pending
validation** until you do. That is where most people get stuck.

This lab does that step **by hand**, so you can see what it is:

1. Terraform builds the whole lab: an ALB with a `:80` → HTTPS redirect,
   an NGINX backend in a private subnet, the alias record that points
   `alb-acm.<your zone>` at the ALB, and a request to ACM for a
   certificate for that name. ACM answers with a **CNAME record** and
   leaves the certificate in `PENDING_VALIDATION`.
2. **You** add that CNAME to your DNS zone. `apply.sh` prints the exact
   record and waits. Check it with `dig` and watch ACM switch to `ISSUED`.
3. Terraform puts the issued certificate on the ALB's `:443` listener.

The manual step comes last on purpose. Only the HTTPS listener needs the
certificate, and an ALB won't take one that is still pending, so
everything else is already built while you work in the DNS console.

`validate.sh` then proves that a browser gets a trusted, Amazon-issued
certificate. Set `AUTO_VALIDATE=1` to see the hands-off version, where
Terraform adds the record itself. That is how you would normally do it
when the zone is in Route 53.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="architecture-dark.svg">
  <img alt="You add the ACM validation CNAME to the Route 53 zone. ACM looks it up and issues the certificate, which goes on the ALB HTTPS listener. A browser looks up the name in Route 53, connects to the ALB over HTTPS on 443 (port 80 redirects to HTTPS), and the ALB forwards plain HTTP to an NGINX backend in a private subnet that reaches out through a NAT gateway." src="architecture-light.svg">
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
  certificates expire (VALIDITY), and ACM starts renewing them well before
  that. It validates again through the **same** CNAME,
  with no action from you, as long as the record is still there and the
  certificate is in use. Delete the record and the renewal stalls. You
  then get an email from AWS and, if no one acts, an expired certificate
  on your load balancer.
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

## The manual step

When `apply.sh` reaches the certificate, it stops and prints something like
this:

```
============================================================
ACM certificate for alb-acm.example.com is PENDING_VALIDATION
============================================================

Add this record in the DNS for example.com:

  Name:   _3f2a9c...e1.alb-acm.example.com.
  Type:   CNAME
  Value:  _8b07d4...51.xxxxxxxxxx.acm-validations.aws.

...
NOTE: Waiting up to 60 minutes for ISSUED.
NOTE: [  0m] DNS: record not found  ACM: PENDING_VALIDATION
```

In the **Route 53 console**:

1. **Hosted zones** → your zone → **Create record**.
2. **Record name:** the part of the name *before* your zone, such as
   `_3f2a9c...e1.alb-acm`. The console adds `.example.com` itself. Many
   DNS hosts do the same, and pasting the full name there gives you a
   doubled name such as `...alb-acm.example.com.example.com`.
3. **Record type:** CNAME. **Value:** paste it as shown. TTL doesn't
   matter much; the default is fine.
4. **Create records.**

Check the record yourself, asking one of your zone's own name servers:

```bash
dig +short CNAME _3f2a9c...e1.alb-acm.example.com @ns-123.awsdns-45.com
```

`apply.sh` prints that exact command, with your record and name server
filled in. It asks the zone's name server directly. Your local resolver may
have looked the name up before the record existed and can keep that "no
such name" answer for as long as the zone's SOA allows (a day by default in
Route 53). The script prints one line each time something changes, then
carries on by itself:

```
NOTE: [  1m] DNS: record found      ACM: PENDING_VALIDATION
NOTE: [  3m] DNS: record found      ACM: ISSUED
NOTE: Certificate for alb-acm.example.com is ISSUED.
```

Two shortcuts that the lab skips on purpose: the ACM console has a
**Create records in Route 53** button on the certificate page, and
`AUTO_VALIDATE=1 ./apply.sh` has Terraform write the record (see below).

If nothing happens within `VALIDATION_TIMEOUT_MIN` minutes (60 by default),
`apply.sh` exits with a message. Fix the record and run `./apply.sh` again:
it carries on from where it stopped.

## The automatic way

```bash
AUTO_VALIDATE=1 ./apply.sh
```

`01-alb` then does the usual Terraform pattern itself: an
`aws_route53_record` for each of the certificate's
`domain_validation_options`, and an `aws_acm_certificate_validation`
resource that waits until ACM reports `ISSUED`, while the rest of the
lab builds. Nothing is printed and nothing waits on you. The record is still there afterwards and still
needed for renewals. The only difference is that Terraform owns it. Use one
mode for the life of a deployment: switching back to manual makes
Terraform delete the record it created.

## Prerequisites

* [An AWS Account](https://aws.amazon.com/console/)
* A **public Route 53 hosted zone** for your domain, delegated from the
  registrar. This lab uses `mikes-cloud-solutions.com`; set `ZONE_NAME` in
  `lab.env` to use your own. `HOST_NAME` (default `alb-acm`) is the label in
  front of it.
* [AWS CLI](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html)
* [Terraform](https://developer.hashicorp.com/terraform/install)
* `jq`, `dig`, `curl` and `openssl` in PATH

`check_env.sh` checks all of these. It also confirms that public DNS for
the zone points at the Route 53 name servers. If it doesn't, ACM can't see
the record and the certificate never leaves Pending validation.

## Download

```bash
git clone https://github.com/mamonaco1973/aws-alb-acm.git
cd aws-alb-acm
```

## Deploy

```bash
./apply.sh                    # manual validation: you add the CNAME
AUTO_VALIDATE=1 ./apply.sh    # Terraform adds the CNAME
```

`apply.sh`:
1. `check_env.sh`: tools, AWS credentials, hosted zone and delegation.
2. `terraform apply` in `01-alb/`: the ACM certificate request, the VPC
   with public and private subnets and a NAT gateway, the backend, the ALB
   with its target group and `:80` redirect listener, and the `alb-acm`
   alias record. With `AUTO_VALIDATE=1` it also adds the validation record
   and waits for `ISSUED`.
3. In manual mode, prints the validation record and polls the zone's name
   server and `aws acm describe-certificate` until the certificate is
   `ISSUED`.
4. `terraform apply` in `02-https/`: the `:443` listener with the
   certificate.
5. Waits for the ALB's health check to report the backend healthy. A
   target group only runs health checks once a listener uses it, so this
   comes after the `:443` listener.
6. `validate.sh`.

`02-https` finds the certificate by name, and it only looks for `ISSUED`
certificates. Run it while the certificate is still pending and it stops
at once with "no certificate found". An HTTPS listener can't use a
certificate that hasn't been issued.

## Validate

```bash
./validate.sh
```

VALIDATE_OUTPUT

| # | Check | What it proves |
|---|---|---|
| 1 | ACM status | the certificate is `ISSUED` |
| 2 | Validation CNAME | the zone's name server returns the value ACM expects (needed for renewals) |
| 3 | HTTPS | `https://alb-acm.<zone>/` returns the backend page with the certificate checked, as a browser would (`curl` without `-k`) |
| 4 | Certificate issuer | the ALB presents a certificate for the lab name, issued by Amazon |
| 5 | HTTP redirect | `http://` answers `301` to `https://` |

Checks 3 to 5 connect to the ALB's own AWS name and send the lab name for
SNI, `Host` and the certificate check. That way a fresh alias record that
hasn't reached your resolver yet can't fail them. Open the site in a
browser and click the padlock to see the same certificate.

## Teardown

```bash
./destroy.sh
```

1. `02-https`: the `:443` listener. It goes first, because ACM won't
   delete a certificate that a listener still uses.
2. `01-alb`: the ALB, the backend, the VPC and the certificate (and, after
   `AUTO_VALIDATE=1`, Terraform's validation record).
3. The validation record you added by hand, deleted with the AWS CLI. If it
   is already gone, the script says so and carries on.

The hosted zone and its other records are never touched. `destroy.sh` is
safe to run again, and it also works after an `apply.sh` that stopped at
the manual step.

## Cost

Per hour while the lab is up, in us-east-1:

* an ALB (about $0.0225 an hour, plus a small capacity-unit charge)
* a NAT gateway ($0.045 an hour plus $0.045 per GB through it)
* one `t3.micro` (about $0.0104 an hour) with an 8 GiB volume
* public IPv4 addresses for the ALB nodes and the NAT gateway ($0.005 an
  hour each)

That is roughly **$0.10 an hour**, and the NAT gateway is the biggest single
line. **The ACM public certificate is free**, and so are its renewals. You
pay only for the load balancer that uses it. Route 53 charges $0.50 a month
for the hosted zone you already have; alias queries to the ALB are free.

## Files

| Path | Purpose |
|------|---------|
| `lab.env` | `ZONE_NAME` and `HOST_NAME`, sourced by the scripts and passed to Terraform |
| `01-alb/main.tf` | Providers and inputs, including `auto_validate` |
| `01-alb/cert.tf` | The ACM certificate request; the validation record and wait only with `auto_validate` |
| `01-alb/network.tf` | VPC, public and private subnets, NAT gateway, ALB and backend security groups |
| `01-alb/backend.tf` | Backend role (SSM only) and the private Ubuntu 26.04 instance |
| `01-alb/alb.tf` | ALB, target group, `:80` redirect, alias record |
| `01-alb/outputs.tf` | Certificate ARN, the validation record's name, type and value, ALB name |
| `01-alb/scripts/backend.sh.tpl` | NGINX on port 80 and the demo page |
| `02-https/main.tf` | The `:443` listener, with the `ISSUED` certificate looked up by name |
| `check_env.sh` | Tools, AWS login, zone delegation |
| `apply.sh` / `validate.sh` / `destroy.sh` | Lab lifecycle, including the manual step |
| `make_diagram.py` | Regenerates `architecture-{light,dark}.svg` |

## Notes from building it

NOTES
