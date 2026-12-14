# ==============================================================================
# PHASE 1: REQUEST THE CERTIFICATE
# ==============================================================================
#
# Asks ACM for a free public certificate for <host>.<zone>, validated
# through DNS. ACM answers with a CNAME record that someone has to publish
# in the domain's DNS; until it can see that record the certificate stays
# in PENDING_VALIDATION.
#
# By default this phase stops there and prints the record, so it can be
# added by hand (the point of the lab). With auto_validate (AUTO_VALIDATE=1
# in apply.sh) Terraform publishes the record itself and waits for ISSUED,
# which is how you would normally do it when the zone is in Route 53.
# ==============================================================================

terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}

# ==============================================================================
# INPUTS
# ==============================================================================

variable "zone_name" {
  description = "Existing public Route 53 hosted zone. Set in lab.env."
  type        = string
}

variable "host_name" {
  description = "Host label in front of the zone. Set in lab.env."
  type        = string
}

variable "auto_validate" {
  description = "Let Terraform create the validation record (AUTO_VALIDATE=1)."
  type        = bool
  default     = false
}

locals {
  fqdn = "${var.host_name}.${var.zone_name}"
}

# Looked up, never managed: destroy leaves the zone and its other records
# alone.
data "aws_route53_zone" "zone" {
  name         = var.zone_name
  private_zone = false
}

# ==============================================================================
# ACM CERTIFICATE
# ==============================================================================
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
# then wait until ACM reports the certificate ISSUED. With auto_validate
# off, both resources have no instances and the record is left to you.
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

resource "aws_acm_certificate_validation" "lab" {
  count = var.auto_validate ? 1 : 0

  certificate_arn = aws_acm_certificate.lab.arn
  validation_record_fqdns = [
    for r in aws_route53_record.cert_validation : r.fqdn
  ]
}
