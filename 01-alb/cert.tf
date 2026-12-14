# ==============================================================================
# DAY ONE: A SELF-SIGNED CERTIFICATE
# ==============================================================================
#
# An HTTPS listener cannot exist without a certificate, and the real one
# is not issued until someone publishes its validation record. So the
# listener starts with a self-signed certificate for the same name,
# generated here and imported into ACM (a listener only takes certificates
# from ACM or IAM). Browsers reach the site but warn "Not secure": nobody
# they trust vouches for it. That is the "before" picture.
#
# The private key ends up in Terraform state, which is acceptable for a
# throwaway lab certificate and is exactly what ACM's own certificates
# avoid: their keys never leave AWS.
# ==============================================================================

resource "tls_private_key" "self_signed" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "self_signed" {
  private_key_pem = tls_private_key.self_signed.private_key_pem

  subject {
    common_name  = local.fqdn
    organization = "alb-acm lab (self-signed)"
  }
  dns_names = [local.fqdn]

  validity_period_hours = 720

  allowed_uses = [
    "key_encipherment",
    "digital_signature",
    "server_auth",
  ]
}

resource "aws_acm_certificate" "self_signed" {
  private_key      = tls_private_key.self_signed.private_key_pem
  certificate_body = tls_self_signed_cert.self_signed.cert_pem

  tags = {
    Name = "alb-acm-self-signed"
  }
}

# ==============================================================================
# THE REAL CERTIFICATE: REQUESTED FROM ACM
# ==============================================================================
#
# A free public certificate for <host>.<zone>, validated through DNS. ACM
# answers the request with a CNAME record that someone has to publish in
# the domain's DNS; until it can see that record the certificate stays in
# PENDING_VALIDATION. Nothing here waits for it: by default publishing the
# record is manual step 2, and apply.sh prints it.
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
# AUTOMATIC VALIDATION (AUTO_VALIDATE=1 only)
# ==============================================================================
#
# The usual Terraform pattern: write each validation record into the zone,
# then wait until ACM reports the certificate ISSUED. alb.tf then puts this
# certificate on the listener straight away. With auto_validate off, both
# resources have no instances.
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

  zone_id         = data.aws_route53_zone.zone[0].zone_id
  name            = each.value.name
  type            = each.value.type
  ttl             = 300
  records         = [each.value.record]
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "lab" {
  count = var.auto_validate ? 1 : 0

  certificate_arn = aws_acm_certificate.lab.arn
  validation_record_fqdns = [
    for r in aws_route53_record.cert_validation : r.fqdn
  ]
}
