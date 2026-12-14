# ==============================================================================
# PROVIDERS
# ==============================================================================
#
# One ALB and one NLB, each with two TLS listeners on the same ACM
# certificate. The only difference between them is the security policy:
#
#   443   classic policy        - ECDHE key exchange only (X25519, P-256 ...)
#   8443  post-quantum policy   - adds hybrid ML-KEM groups such as
#                                 X25519MLKEM768, on TLS 1.3
#
# Both forward to one NGINX backend on Ubuntu 26.04 (OpenSSL 3.5), which
# reports the key exchange of the load balancer's connection to it.
#
# A TLS policy belongs to a listener, so the policies have to be told apart
# by port: the ALB's path rules and host rules only run after the handshake
# that the policy controls.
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
  description = "Existing public Route 53 hosted zone. Set in lab.env (TF_VAR_zone_name)."
  type        = string
}

variable "alb_host_name" {
  description = "Host label for the ALB inside the zone"
  type        = string
  default     = "pq-alb"
}

variable "nlb_host_name" {
  description = "Host label for the NLB inside the zone"
  type        = string
  default     = "pq-nlb"
}

variable "classic_policy" {
  description = "Security policy for the classic listeners (443)"
  type        = string
  default     = "ELBSecurityPolicy-TLS13-1-2-2021-06"
}

variable "pq_policy" {
  description = "Security policy for the post-quantum listeners (8443)"
  type        = string
  default     = "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
}

variable "allowed_cidr" {
  description = "Who may reach the load balancers. Narrow it to your own /32 if you like."
  type        = string
  default     = "0.0.0.0/0"
}

variable "instance_type" {
  description = "Instance size for the backend"
  type        = string
  default     = "t3.micro"
}

locals {
  alb_fqdn = "${var.alb_host_name}.${var.zone_name}"
  nlb_fqdn = "${var.nlb_host_name}.${var.zone_name}"
}

data "aws_caller_identity" "current" {}

# The zone already exists. It is looked up, never managed, so destroy leaves
# it and its other records alone.
data "aws_route53_zone" "zone" {
  name         = var.zone_name
  private_zone = false
}
