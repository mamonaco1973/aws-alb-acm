# ==============================================================================
# ACM CERTIFICATE
# ==============================================================================
#
# A free public certificate for <host>.<zone>, validated through DNS. ACM
# answers the request with a CNAME record that someone has to publish in
# the domain's DNS; until it can see that record the certificate stays in
# PENDING_VALIDATION. By default that is left to you (the point of the
# lab): apply.sh prints the record as soon as ACM has made it.
#
# The certificate lives in us-east-1, the ALB's region: an ALB can only use
# an ACM certificate from its own region. (CloudFront is the exception that
# always wants us-east-1.)
# ==============================================================================

resource "aws_acm_certificate" "lab" {
  domain_name       = local.fqdn
  validation_method = "DNS"

  tags = {
    Name = "alb-acm-cert"
  }
}

# ACM gives one validation record per name on the certificate. There is
# only one name here, so the lab works with that single record.
locals {
  dvo = one(aws_acm_certificate.lab.domain_validation_options)
}

# ==============================================================================
# THE VALIDATION RECORD (AUTO_VALIDATE=1 only)
# ==============================================================================
#
# The usual Terraform pattern writes each validation record into the zone
# for you. With auto_validate off this has no instances and publishing the
# record is left to you (apply.sh prints it).
#
# allow_overwrite lets this take over a record that was added by hand
# earlier for the same certificate.
# ==============================================================================

resource "aws_route53_record" "cert_validation" {
  for_each = var.auto_validate ? {
    for dvo in aws_acm_certificate.lab.domain_validation_options :
    dvo.domain_name => {
      name   = dvo.resource_record_name
      type   = dvo.resource_record_type
      record = dvo.resource_record_value
    }
  } : {}

  zone_id         = data.aws_route53_zone.zone.zone_id
  name            = each.value.name
  type            = each.value.type
  ttl             = 300
  records         = [each.value.record]
  allow_overwrite = true
}

# ==============================================================================
# WAIT FOR ISSUED
# ==============================================================================
#
# Creates nothing in AWS: it only waits until ACM reports the certificate
# ISSUED. The :443 listener takes its certificate ARN from here, so
# Terraform builds everything else in parallel and holds back only the
# listener, because an ALB will not take a certificate that is still
# PENDING_VALIDATION.
#
# In manual mode there are no record names to pass; the wait simply lasts
# until someone publishes the CNAME and ACM finds it. If that takes longer
# than the timeout, the apply fails and a rerun picks up the wait again.
# ==============================================================================

resource "aws_acm_certificate_validation" "lab" {
  certificate_arn = aws_acm_certificate.lab.arn
  validation_record_fqdns = var.auto_validate ? [
    for r in aws_route53_record.cert_validation : r.fqdn
  ] : null

  timeouts {
    create = "60m"
  }
}
