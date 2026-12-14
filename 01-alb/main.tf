# ==============================================================================
# PHASE 1: EVERYTHING BUT THE HTTPS LISTENER
# ==============================================================================
#
# One apply requests the ACM certificate and builds the whole lab around
# it:
#
#   ACM certificate for <host>.<zone>, DNS validation   (cert.tf)
#   VPC, public and private subnets, NAT gateway        (network.tf)
#   one NGINX backend on plain HTTP, private subnet     (backend.tf)
#   ALB, target group, :80 redirect, alias A record     (alb.tf)
#
# The only piece left for 02-https is the :443 listener, because an ALB
# will not take a certificate that is still PENDING_VALIDATION. So the
# manual step (publishing the validation CNAME) comes after the whole
# build, and the listener goes on once ACM has issued the certificate.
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

variable "auto_validate" {
  description = "Let Terraform create the validation record (AUTO_VALIDATE=1)."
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
# alone.
data "aws_route53_zone" "zone" {
  name         = var.zone_name
  private_zone = false
}
