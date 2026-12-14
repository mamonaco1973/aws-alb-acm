# ==============================================================================
# PHASE 2: THE HTTPS LISTENER
# ==============================================================================
#
# The last piece of the lab, added once ACM has issued the certificate:
#
#   ALB :443  HTTPS with the ACM certificate  ->  backend :80 (HTTP)
#
# Everything it attaches to already exists from 01-alb and is found by
# name, so this phase holds nothing but the listener.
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

locals {
  fqdn = "${var.host_name}.${var.zone_name}"
}

# ==============================================================================
# WHAT 01-alb BUILT
# ==============================================================================

data "aws_lb" "alb" {
  name = "alb-acm"
}

data "aws_lb_target_group" "web" {
  name = "alb-acm-web"
}

# ------------------------------------------------------------------------------
# The certificate, ISSUED only
# ------------------------------------------------------------------------------
# Asking only for ISSUED certificates makes this phase fail with a clear
# "no certificate found" while validation is still pending, instead of an
# error from the listener: an ALB will not take a certificate that is not
# issued.
# ------------------------------------------------------------------------------

data "aws_acm_certificate" "lab" {
  domain      = local.fqdn
  statuses    = ["ISSUED"]
  most_recent = true
}

# ==============================================================================
# HTTPS LISTENER
# ==============================================================================
#
# TLS13-1-2-2021-06 is the policy AWS recommends for new listeners: TLS 1.3
# and 1.2 with modern ciphers only.
# ==============================================================================

resource "aws_lb_listener" "https" {
  load_balancer_arn = data.aws_lb.alb.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = data.aws_acm_certificate.lab.arn

  default_action {
    type             = "forward"
    target_group_arn = data.aws_lb_target_group.web.arn
  }
}
