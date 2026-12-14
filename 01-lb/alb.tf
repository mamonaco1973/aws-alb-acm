# ==============================================================================
# APPLICATION LOAD BALANCER
# ==============================================================================
#
# Two HTTPS listeners with the same ACM certificate, told apart only by
# their security policy:
#
#   HTTPS:443   classic policy       ->  HTTPS:443   backend
#   HTTPS:8443  post-quantum policy  ->  HTTPS:8443  backend
#
# Each listener has its own target group on its own backend port, so the
# backend can show which listener a request came through and what key
# exchange the ALB used on its connection to the target.
#
# Connection logs (not the access logs) are the ALB log that records the
# key exchange of every client handshake, in the tls_keyexchange field.
# ==============================================================================

resource "aws_lb" "alb" {
  name               = "pq-tls-alb"
  load_balancer_type = "application"
  internal           = false
  security_groups    = [aws_security_group.alb.id]
  subnets            = [aws_subnet.public_a.id, aws_subnet.public_b.id]

  connection_logs {
    bucket  = aws_s3_bucket.logs.id
    prefix  = "alb"
    enabled = true
  }

  tags = {
    Name = "pq-tls-alb"
  }

  # The ALB tests its write access to the bucket when logging is turned on.
  depends_on = [aws_s3_bucket_policy.logs]
}

resource "aws_lb_target_group" "alb_classic" {
  name     = "pq-tls-alb-classic"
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

resource "aws_lb_target_group" "alb_pq" {
  name     = "pq-tls-alb-pq"
  port     = 8443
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

resource "aws_lb_target_group_attachment" "alb_classic" {
  target_group_arn = aws_lb_target_group.alb_classic.arn
  target_id        = aws_instance.backend.id
  port             = 443
}

resource "aws_lb_target_group_attachment" "alb_pq" {
  target_group_arn = aws_lb_target_group.alb_pq.arn
  target_id        = aws_instance.backend.id
  port             = 8443
}

resource "aws_lb_listener" "alb_classic" {
  load_balancer_arn = aws_lb.alb.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = var.classic_policy
  certificate_arn   = aws_acm_certificate_validation.lb.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.alb_classic.arn
  }
}

resource "aws_lb_listener" "alb_pq" {
  load_balancer_arn = aws_lb.alb.arn
  port              = 8443
  protocol          = "HTTPS"
  ssl_policy        = var.pq_policy
  certificate_arn   = aws_acm_certificate_validation.lb.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.alb_pq.arn
  }
}

resource "aws_route53_record" "alb" {
  zone_id = data.aws_route53_zone.zone.zone_id
  name    = local.alb_fqdn
  type    = "A"

  alias {
    name                   = aws_lb.alb.dns_name
    zone_id                = aws_lb.alb.zone_id
    evaluate_target_health = false
  }
}
