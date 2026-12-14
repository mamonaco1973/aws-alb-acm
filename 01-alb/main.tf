# ==============================================================================
# THE WHOLE LAB, IN ONE APPLY
# ==============================================================================
#
#   ACM: a requested certificate, left PENDING_VALIDATION,
#        and an imported self-signed one for day one         (cert.tf)
#   VPC, public and private subnets, NAT gateway             (network.tf)
#   one NGINX backend on HTTPS, private subnet               (backend.tf)
#   ALB, :443 (self-signed) and :80 (redirect) listeners     (alb.tf)
#
# Nothing waits. The apply ends with a working ALB that serves HTTPS with
# a self-signed certificate and no DNS name. The rest is done by hand, on
# camera:
#
#   1  point <host>.<zone> at the ALB       -> browser says "Not secure"
#   2  publish the validation CNAME         -> ACM issues the certificate
#   3  swap the :443 listener's certificate -> browser shows the padlock
#
# With auto_validate (AUTO_VALIDATE=1) Terraform does all three itself.
#
# TLS ends at the ALB, which opens a second TLS connection to the backend.
# The backend's certificate is self-signed and lasts ten years: the ALB
# does not validate it and no browser sees it, so only the front
# certificate has to come from a CA (ACM).
# ==============================================================================

terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
    tls = {
      source = "hashicorp/tls"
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
  description = "Let Terraform do the manual steps (AUTO_VALIDATE=1)."
  type        = bool
  default     = false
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

# Looked up, never managed: destroy leaves the zone and its other records
# alone. Only AUTO_VALIDATE=1 needs it (Terraform writes the records
# there); the manual steps work at any DNS host, so manual mode never
# looks for a Route 53 zone.
data "aws_route53_zone" "zone" {
  count = var.auto_validate ? 1 : 0

  name         = var.zone_name
  private_zone = false
}
