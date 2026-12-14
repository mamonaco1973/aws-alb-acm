# ==============================================================================
# ACM CERTIFICATE FOR THE LOAD BALANCERS
# ==============================================================================
#
# A regular ACM public certificate, validated through DNS, used by all four
# TLS listeners (classic and post-quantum on both load balancers). The
# certificate itself is classical (RSA): post-quantum TLS on ELB today means
# a post-quantum key exchange, not post-quantum signatures. The key exchange
# is what protects recorded traffic from being decrypted later
# ("harvest now, decrypt later"); the signature only has to hold up during
# the handshake itself.
# ==============================================================================

resource "aws_acm_certificate" "lb" {
  domain_name               = local.alb_fqdn
  subject_alternative_names = [local.nlb_fqdn]
  validation_method         = "DNS"

  tags = {
    Name = "pq-tls-cert"
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "cert_validation" {
  for_each = {
    for dvo in aws_acm_certificate.lb.domain_validation_options :
    dvo.domain_name => {
      name   = dvo.resource_record_name
      type   = dvo.resource_record_type
      record = dvo.resource_record_value
    }
  }

  zone_id         = data.aws_route53_zone.zone.zone_id
  name            = each.value.name
  type            = each.value.type
  ttl             = 60
  records         = [each.value.record]
  allow_overwrite = true
}

# Waits until ACM reports the certificate ISSUED; the listeners need that.
resource "aws_acm_certificate_validation" "lb" {
  certificate_arn         = aws_acm_certificate.lb.arn
  validation_record_fqdns = [for r in aws_route53_record.cert_validation : r.fqdn]
}
