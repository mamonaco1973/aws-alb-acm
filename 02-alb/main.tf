# ==============================================================================
# PHASE 2: THE LOAD BALANCER
# ==============================================================================
#
# Runs only after the certificate from 01-cert is ISSUED. Builds:
#
#   ALB :443  HTTPS with the ACM certificate  ->  backend :80 (HTTP)
#   ALB :80   redirect to https://
#   an alias A record <host>.<zone> -> ALB
#   one NGINX backend in a private subnet
#
# TLS ends at the ALB. The hop from the ALB to the backend stays inside the
# VPC as plain HTTP: the certificate is the topic, not that hop.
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

variable "allowed_cidr" {
  description = "Who may reach the ALB. Narrow it to your own /32 if you like."
  type        = string
  default     = "0.0.0.0/0"
}

variable "instance_type" {
  description = "Instance size for the backend"
  type        = string
  default     = "t3.micro"
}

locals {
  fqdn = "${var.host_name}.${var.zone_name}"
}

data "aws_route53_zone" "zone" {
  name         = var.zone_name
  private_zone = false
}

# ==============================================================================
# THE CERTIFICATE FROM 01-cert
# ==============================================================================
#
# Found by name and status rather than read from 01-cert's state. Asking
# only for ISSUED certificates means this phase fails with a clear "no
# certificate found" while validation is still pending, instead of an ALB
# error later on: a listener will not take a certificate that is not
# issued.
# ==============================================================================

data "aws_acm_certificate" "lab" {
  domain      = local.fqdn
  statuses    = ["ISSUED"]
  most_recent = true
}
