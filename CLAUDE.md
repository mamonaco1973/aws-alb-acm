# aws-alb-acm

Lab for the video "HTTPS on an AWS Load Balancer: Free ACM Certificate + DNS Validation Explained". An ACM public certificate is requested with DNS validation, the validation CNAME is added **by hand** (the point of the video), and an ALB then serves HTTPS with it. `AUTO_VALIDATE=1` is the hands-off variant where Terraform writes the record.

## Architecture

```
01-alb (one apply): aws_acm_certificate (DNS) ──> PENDING_VALIDATION
          + VPC, NAT, backend, ALB, target group, :80 redirect, alias A (built in parallel)
          aws_acm_certificate_validation (always; record fqdns only with AUTO_VALIDATE=1, 60m timeout)
              │  (manual) apply.sh's background show_record prints the CNAME; you add it in Route 53
              v  ISSUED
          aws_lb_listener.https (certificate_arn from the validation resource → created last)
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
├── apply.sh           # show_record & + terraform apply (blocks on ISSUED) → TG healthy → validate
├── validate.sh        # 5 checks: ISSUED, CNAME @zone NS, HTTPS no -k, issuer Amazon, 80→301
├── destroy.sh         # terraform destroy → CLI delete of the hand-made CNAME
├── check_env.sh       # tools, AWS login, zone delegation
└── make_diagram.py    # architecture-{light,dark}.svg
```

## Gotchas

- ACM gives the same validation CNAME to every certificate the account requests for the same name, so a leftover record makes the next certificate validate instantly. `destroy.sh` deletes the record for that reason; the record name comes from 01-alb's outputs, read before its destroy.
- DNS checks query the zone's own name server (`DelegationSet.NameServers[0]`), not the local resolver, which can cache NXDOMAIN for the SOA negative TTL.
- Only the :443 listener needs the cert (ALBs reject a PENDING_VALIDATION cert); it takes `aws_acm_certificate_validation.lab.certificate_arn`, so Terraform holds just that resource.
- terraform apply can't print outputs mid-apply, so apply.sh runs `show_record` in the background: finds the PENDING_VALIDATION cert for the fqdn via list-certificates, waits for its ResourceRecord, prints the box in one printf, exits; killed by an EXIT trap.
- A target group runs no health checks until a listener forwards to it; the :80 listener only redirects, so apply.sh waits for target health after the apply.
- Switching an existing deployment from AUTO_VALIDATE=1 to manual makes Terraform delete its record. Pick one mode per deployment.

## House rules

Comment the why; comment lines ≤ 80 chars; 80-wide `# ====` / `# ----` headers in .tf/.sh/.py; scripts keep `set -euo pipefail`; Google-style docstrings; no `__pycache__`.
