# aws-alb-acm

Lab for the video "HTTPS on an AWS Load Balancer: Free ACM Certificate + DNS Validation Explained". One Terraform apply builds everything with nothing waiting: the ALB serves :443 with a **self-signed** certificate, and the real ACM certificate is requested and left in PENDING_VALIDATION. Three manual steps follow, done on camera: point the name at the ALB ("Not secure"), publish the validation CNAME (ACM → Issued), swap the listener's certificate (padlock). `AUTO_VALIDATE=1` is the hands-off variant where Terraform does all three.

## Architecture

```
01-alb (one apply, nothing waits in manual mode):
  tls_private_key + tls_self_signed_cert ──> aws_acm_certificate.self_signed (imported)
  aws_acm_certificate.lab (DNS validation) ──> PENDING_VALIDATION
  VPC 10.0.1.0/24, NAT, SGs, backend, ALB, target group
  aws_lb_listener.https :443  cert = self-signed (manual) | validation[0].certificate_arn (auto)
                              ignore_changes = [certificate_arn]; depends_on aws_acm_certificate.lab
  aws_lb_listener.http :80 ──> 301 https
  auto only (count/for_each): aws_route53_record.alb (alias A), cert_validation records,
                              aws_acm_certificate_validation

Manual steps (steps.sh prints them with real values):
  1  Route 53: alb-acm CNAME → ALB DNS name (or alias A)   → browser "Not secure"
  2  Route 53: validation CNAME                             → ACM Issued
  3  EC2 console: HTTPS:443 → Edit listener → From ACM → the requested cert (match the ID)

Browser ──> alb-acm.<zone> ──> ALB :443 (TLS13-1-2-Res-PQ-2025-09, hybrid ML-KEM) ──HTTPS :443──> NGINX (private subnet, 10-year self-signed cert, not validated by the ALB) ──> NAT (apt, SSM)
```

## Layout

```
aws-alb-acm/
├── lab.env            # ZONE_NAME (any domain with public DNS) + HOST_NAME (alb-acm)
├── 01-alb/            # the only Terraform root
│   ├── main.tf        # providers (aws, tls), inputs incl. auto_validate
│   ├── cert.tf        # self-signed (imported) + requested cert; auto-only validation record + wait
│   ├── network.tf     # VPC, subnets, NAT, ALB/backend SGs
│   ├── backend.tf     # SSM-only role, Ubuntu 26.04 NGINX instance
│   ├── alb.tf         # ALB, TG, :443 (self-signed, ignore_changes), :80 redirect, auto-only alias
│   ├── outputs.tf
│   └── scripts/backend.sh.tpl   # openssl 10-year self-signed cert, NGINX :443; page shows
│                                # X-Forwarded-Proto and $ssl_protocol via sub_filter
├── apply.sh           # terraform apply → TG healthy → ALB URL + ./steps.sh (auto: → validate.sh)
├── steps.sh           # prints manual steps 1-3 (or the ones passed as args) with real values
├── validate.sh        # 8 checks; prints ALB URL; on failure runs ./steps.sh for open steps
├── destroy.sh         # terraform destroy → CLI delete of the alb-acm record and validation CNAME
├── check_env.sh       # tools, AWS login, domain's DNS (Route 53 only for AUTO_VALIDATE)
├── dns.sh             # sourced: zone_ns (public DNS), r53_zone_id, r53_serves
└── make_diagram.py    # architecture-{light,dark}.svg
```

## validate.sh checks

| # | Check | Step |
|---|---|---|
| 1 | `alb-acm.<zone>` at the zone NS is a CNAME to the ALB, or A records overlapping the ALB's IPs (alias) | 1 |
| 2 | validation CNAME at the zone NS equals ACM's value | 2 |
| 3 | ACM status ISSUED | 2 |
| 4 | listener's default cert (`describe-listener-certificates`) is the requested cert, not the self-signed one | 3 |
| 5 | `curl` without `-k` (via `--connect-to` the ALB) returns the backend page | 3 |
| 6 | page's `backend_tls` cell (NGINX `$ssl_protocol`, read with `curl -k`) is TLSv1.2/1.3 | – |
| 7 | presented cert CN = fqdn, issuer `Amazon*` (issuer == subject → "self-signed") | 3 |
| 8 | `http://` → 301 to `https://<fqdn>[:443]/` | – |

## Gotchas

- ACM gives the same validation CNAME to every certificate the account requests for the same name, so a leftover record makes the next certificate validate instantly. `destroy.sh` deletes it; the name comes from 01-alb's outputs, read before the destroy.
- `destroy.sh` deletes the `alb-acm` record (CNAME or A) only if it points at `elb.amazonaws.com`; the zone id is looked up by name, so it works without state.
- The listener `depends_on` the requested cert: after the manual swap it uses it, and ACM refuses to delete an in-use cert, so destroy must remove the listener first.
- `ignore_changes = [certificate_arn]` keeps the manual swap across reruns of apply.sh.
- Both certs have the same domain name; in the console they differ by type (Imported vs Amazon issued) and ID. steps.sh prints the requested cert's ID.
- Route 53 is NOT required in manual mode (2026-12-14): the domain can be at any DNS host. `data.aws_route53_zone` has `count = auto_validate ? 1 : 0`; scripts find the authoritative NS with `dig NS` (dns.sh `zone_ns`) and use the Route 53 API only when `r53_serves` (the account's hosted zone matches public delegation): steps.sh prints the Route 53 path or "at the DNS host", destroy.sh deletes the records or lists them. check_env.sh errors only for AUTO_VALIDATE=1 without a serving zone.
- DNS checks query the domain's own name server (dns.sh `zone_ns`, from public DNS), not the local resolver, which can cache NXDOMAIN for the SOA negative TTL.
- `terraform output -raw` with no state exits 0 with empty stdout; scripts test for empty values instead of relying on `set -e`.
- The target group is HTTPS:443; the ALB does not validate target certs, so the backend's openssl self-signed cert (10 years, CN alb-acm-backend) needs no trust setup. The page's two hops: X-Forwarded-Proto (front) and $ssl_protocol (back).
- The ALB's redirect Location includes `:443` (`https://<fqdn>:443/`); validate.sh accepts both forms.
- Pick one mode per deployment; destroy before switching AUTO_VALIDATE.
- Manual path verified end to end 2026-12-14 with the HTTPS backend: steps 1-3 done in the consoles, validate.sh 8/8 (cert valid 198 days, ISSUED ~4.5 min after the CNAME). ACM rotates intermediates (S19, S24, S20, S18 the same day): never name one; check 7 matches `Amazon*`. The AUTO_VALIDATE path is still plan-only (32 resources).

## House rules

Comment the why; comment lines ≤ 80 chars; 80-wide `# ====` / `# ----` headers in .tf/.sh/.py; scripts keep `set -euo pipefail`; Google-style docstrings; no `__pycache__`.
