# aws-alb-acm

Lab for the video "HTTPS on an AWS Load Balancer: Free ACM Certificate + DNS Validation Explained". An ACM public certificate is requested with DNS validation, the validation CNAME is added **by hand** (the point of the video), and an ALB then serves HTTPS with it. `AUTO_VALIDATE=1` is the hands-off variant where Terraform writes the record.

## Architecture

```
01-alb:   aws_acm_certificate (DNS) ──> PENDING_VALIDATION, outputs the CNAME
          + VPC, NAT, backend, ALB, target group, :80 redirect, alias A (everything but :443)
              │  (manual) you add the CNAME in Route 53; apply.sh polls dig @zone-NS + describe-certificate
              │  (AUTO_VALIDATE=1) aws_route53_record + aws_acm_certificate_validation inside 01
              v  ISSUED
02-https: :443 listener only; data aws_lb / aws_lb_target_group by name, aws_acm_certificate (statuses=ISSUED, most_recent)
Browser ──> Route 53 alias A alb-acm.<zone> ──> ALB :443 (cert, TLS13-1-2-2021-06) ──HTTP :80──> NGINX (private subnet)
                                                ALB :80 ──> 301 https
                                                NGINX ──> NAT gateway (apt, SSM)
```

## Layout

```
aws-alb-acm/
├── lab.env            # ZONE_NAME (existing public zone) + HOST_NAME (alb-acm)
├── 01-alb/            # cert request (+ validation record only when auto_validate), VPC 10.0.1.0/24,
│   │                  # NAT, SGs, backend, ALB, TG, :80 redirect, alias record
│   └── scripts/backend.sh.tpl   # NGINX :80, page shows X-Forwarded-Proto via sub_filter
├── 02-https/          # the :443 listener only
├── apply.sh           # 01 apply → print record + poll until ISSUED → 02 apply → TG healthy → validate
├── validate.sh        # 5 checks: ISSUED, CNAME @zone NS, HTTPS no -k, issuer Amazon, 80→301
├── destroy.sh         # 02 (skipped if empty state) → 01 → CLI delete of the hand-made CNAME
├── check_env.sh       # tools, AWS login, zone delegation
└── make_diagram.py    # architecture-{light,dark}.svg
```

## Gotchas

- ACM gives the same validation CNAME to every certificate the account requests for the same name, so a leftover record makes the next certificate validate instantly. `destroy.sh` deletes the record for that reason; the record name comes from 01-alb's outputs, read before its destroy.
- DNS checks query the zone's own name server (`DelegationSet.NameServers[0]`), not the local resolver, which can cache NXDOMAIN for the SOA negative TTL.
- The manual step is last because only the :443 listener needs the cert (ALBs reject a PENDING_VALIDATION cert). 02-https's lookup only finds ISSUED certs, so `destroy.sh` skips 02 when its state is empty (a run that stopped at the manual step).
- A target group runs no health checks until a listener uses it; the :80 listener only redirects, so apply.sh waits for target health after 02-https.
- Switching an existing deployment from AUTO_VALIDATE=1 to manual makes Terraform delete its record. Pick one mode per deployment.

## House rules

Comment the why; comment lines ≤ 80 chars; 80-wide `# ====` / `# ----` headers in .tf/.sh/.py; scripts keep `set -euo pipefail`; Google-style docstrings; no `__pycache__`.
