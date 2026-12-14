# ==============================================================================
# APPLICATION LOAD BALANCER
# ==============================================================================
#
#   HTTPS:443  certificate, TLS ends here  ->  HTTPS:443 backend
#              (self-signed at first; you swap in the ACM certificate)
#   HTTP:80    301 to https://, same host, path and query
#
# Once swapped, the ALB presents the ACM certificate to browsers. ACM keeps
# its private key: it never leaves AWS, and nothing here (or on the
# backend) ever sees it. That is also why an ACM public certificate cannot
# be installed on an EC2 instance directly.
# ==============================================================================

resource "aws_lb" "alb" {
  name               = "alb-acm"
  load_balancer_type = "application"
  internal           = false
  security_groups    = [aws_security_group.alb.id]
  subnets            = [aws_subnet.public_a.id, aws_subnet.public_b.id]

  tags = {
    Name = "alb-acm"
  }
}

# ------------------------------------------------------------------------------
# Target group: HTTPS to the backend
# ------------------------------------------------------------------------------
# The ALB opens a new TLS connection to the backend, which presents its own
# long-lived self-signed certificate. The ALB encrypts to it but does not
# validate it, so nothing has to be trusted or renewed on this hop.
# ------------------------------------------------------------------------------

resource "aws_lb_target_group" "web" {
  name     = "alb-acm-web"
  port     = 443
  protocol = "HTTPS"
  vpc_id   = aws_vpc.lb_vpc.id

  health_check {
    protocol            = "HTTPS"
    path                = "/health"
    matcher             = "200"
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_target_group_attachment" "web" {
  target_group_arn = aws_lb_target_group.web.arn
  target_id        = aws_instance.backend.id
  port             = 443
}

# ------------------------------------------------------------------------------
# HTTPS listener
# ------------------------------------------------------------------------------
# Starts on the self-signed certificate. Manual step 3 swaps it for the ACM
# certificate in the console, and ignore_changes keeps a later apply from
# swapping it back. With auto_validate the ACM certificate goes on from
# the start, once it is ISSUED.
#
# depends_on the requested certificate even though, in manual mode, nothing
# here refers to it: after the swap the listener uses it, and ACM refuses
# to delete a certificate that is in use, so destroy has to remove the
# listener first.
#
# TLS13-1-2-Res-PQ-2025-09 is the post-quantum version of AWS's
# recommended policy: TLS 1.3 and 1.2 with modern ciphers, plus hybrid
# ML-KEM key exchange (X25519MLKEM768 and friends) for clients that offer
# it, such as current Chrome, Edge and Firefox. Clients that don't still
# connect with a classical exchange. It costs nothing extra.
# ------------------------------------------------------------------------------

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.alb.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
  certificate_arn = (var.auto_validate
    ? aws_acm_certificate_validation.lab[0].certificate_arn
    : aws_acm_certificate.self_signed.arn
  )

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }

  lifecycle {
    ignore_changes = [certificate_arn]
  }

  depends_on = [aws_acm_certificate.lab]
}

# ------------------------------------------------------------------------------
# HTTP listener: redirect only
# ------------------------------------------------------------------------------
# Port 80 stays open so that someone who types the bare name still lands on
# the HTTPS site. Nothing is ever served over plain HTTP.
# ------------------------------------------------------------------------------

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.alb.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"

    redirect {
      protocol    = "HTTPS"
      port        = "443"
      status_code = "HTTP_301"
    }
  }
}

# ------------------------------------------------------------------------------
# The name browsers use (AUTO_VALIDATE=1 only)
# ------------------------------------------------------------------------------
# By default this is manual step 1. Terraform's version is an alias A
# record: Route 53 answers with the ALB's current addresses directly, and
# alias queries to AWS resources are free. A CNAME to the ALB's DNS name,
# as you might add by hand, works the same for a host name like this one.
# ------------------------------------------------------------------------------

resource "aws_route53_record" "alb" {
  count = var.auto_validate ? 1 : 0

  zone_id = data.aws_route53_zone.zone[0].zone_id
  name    = local.fqdn
  type    = "A"

  alias {
    name                   = aws_lb.alb.dns_name
    zone_id                = aws_lb.alb.zone_id
    evaluate_target_health = false
  }
}
