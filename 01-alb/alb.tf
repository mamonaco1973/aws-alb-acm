# ==============================================================================
# APPLICATION LOAD BALANCER
# ==============================================================================
#
#   HTTPS:443  ACM certificate, TLS ends here  ->  HTTP:80 backend
#              (created last, once the certificate is ISSUED)
#   HTTP:80    301 to https://, same host, path and query
#
# The ALB presents the ACM certificate to browsers. ACM keeps the private
# key: it never leaves AWS, and nothing here (or on the backend) ever sees
# it. That is also why an ACM public certificate cannot be installed on an
# EC2 instance directly.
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

resource "aws_lb_target_group" "web" {
  name     = "alb-acm-web"
  port     = 80
  protocol = "HTTP"
  vpc_id   = aws_vpc.lb_vpc.id

  health_check {
    protocol            = "HTTP"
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
  port             = 80
}

# ------------------------------------------------------------------------------
# HTTPS listener
# ------------------------------------------------------------------------------
# The certificate ARN comes from the validation resource, not from the
# certificate itself: that is what makes Terraform wait for ISSUED before
# creating this listener. TLS13-1-2-2021-06 is the policy AWS recommends
# for new listeners: TLS 1.3 and 1.2 with modern ciphers only.
# ------------------------------------------------------------------------------

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.alb.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate_validation.lab.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }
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
# The name browsers use
# ------------------------------------------------------------------------------
# An alias A record, not a CNAME: Route 53 answers with the ALB's current
# addresses directly, and alias queries to AWS resources are free.
# ------------------------------------------------------------------------------

resource "aws_route53_record" "alb" {
  zone_id = data.aws_route53_zone.zone.zone_id
  name    = local.fqdn
  type    = "A"

  alias {
    name                   = aws_lb.alb.dns_name
    zone_id                = aws_lb.alb.zone_id
    evaluate_target_health = false
  }
}
