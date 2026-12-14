# ==============================================================================
# OUTPUTS
# ==============================================================================

output "fqdn" {
  value = local.fqdn
}

output "alb_dns_name" {
  value = aws_lb.alb.dns_name
}

output "certificate_arn" {
  value = data.aws_acm_certificate.lab.arn
}

output "backend_instance_id" {
  value = aws_instance.backend.id
}

output "target_group_arn" {
  value = aws_lb_target_group.web.arn
}
