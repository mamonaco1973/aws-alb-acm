# ==============================================================================
# NETWORK LOAD BALANCER
# ==============================================================================
#
# Two TLS listeners with the same ACM certificate, told apart only by their
# security policy, exactly like the ALB:
#
#   TLS:443   classic policy       ->  TLS:443   backend
#   TLS:8443  post-quantum policy  ->  TLS:8443  backend
#
# Each listener ends the client's TLS and opens a new TLS connection to the
# backend. The NLB adds no HTTP headers, so the backend tells it apart from
# the ALB by the missing X-Forwarded-Proto.
#
# Access logs record the key exchange of every client handshake in
# tls_keyexchange.
#
# The security group has to be attached when the NLB is created; an NLB
# created without one can never have one added.
# ==============================================================================

resource "aws_lb" "nlb" {
  name               = "pq-tls-nlb"
  load_balancer_type = "network"
  internal           = false
  security_groups    = [aws_security_group.nlb.id]
  subnets            = [aws_subnet.public_a.id, aws_subnet.public_b.id]

  # The one target sits in one zone; without this, the NLB node in the
  # other zone would have no target to send to.
  enable_cross_zone_load_balancing = true

  access_logs {
    bucket  = aws_s3_bucket.logs.id
    prefix  = "nlb"
    enabled = true
  }

  tags = {
    Name = "pq-tls-nlb"
  }

  depends_on = [aws_s3_bucket_policy.logs]
}

resource "aws_lb_target_group" "nlb_classic" {
  name               = "pq-tls-nlb-classic"
  port               = 443
  protocol           = "TLS"
  target_type        = "instance"
  vpc_id             = aws_vpc.lb_vpc.id
  preserve_client_ip = "true"

  health_check {
    protocol            = "HTTPS"
    path                = "/health"
    matcher             = "200"
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_target_group" "nlb_pq" {
  name               = "pq-tls-nlb-pq"
  port               = 8443
  protocol           = "TLS"
  target_type        = "instance"
  vpc_id             = aws_vpc.lb_vpc.id
  preserve_client_ip = "true"

  health_check {
    protocol            = "HTTPS"
    path                = "/health"
    matcher             = "200"
    interval            = 10
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_target_group_attachment" "nlb_classic" {
  target_group_arn = aws_lb_target_group.nlb_classic.arn
  target_id        = aws_instance.backend.id
  port             = 443
}

resource "aws_lb_target_group_attachment" "nlb_pq" {
  target_group_arn = aws_lb_target_group.nlb_pq.arn
  target_id        = aws_instance.backend.id
  port             = 8443
}

resource "aws_lb_listener" "nlb_classic" {
  load_balancer_arn = aws_lb.nlb.arn
  port              = 443
  protocol          = "TLS"
  ssl_policy        = var.classic_policy
  certificate_arn   = aws_acm_certificate_validation.lb.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.nlb_classic.arn
  }
}

resource "aws_lb_listener" "nlb_pq" {
  load_balancer_arn = aws_lb.nlb.arn
  port              = 8443
  protocol          = "TLS"
  ssl_policy        = var.pq_policy
  certificate_arn   = aws_acm_certificate_validation.lb.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.nlb_pq.arn
  }
}

resource "aws_route53_record" "nlb" {
  zone_id = data.aws_route53_zone.zone.zone_id
  name    = local.nlb_fqdn
  type    = "A"

  alias {
    name                   = aws_lb.nlb.dns_name
    zone_id                = aws_lb.nlb.zone_id
    evaluate_target_health = false
  }
}
