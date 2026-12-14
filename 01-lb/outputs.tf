# ==============================================================================
# OUTPUTS
# ==============================================================================

output "backend_instance_id" {
  value = aws_instance.backend.id
}

output "alb_fqdn" {
  value = local.alb_fqdn
}

output "nlb_fqdn" {
  value = local.nlb_fqdn
}

output "alb_dns_name" {
  value = aws_lb.alb.dns_name
}

output "nlb_dns_name" {
  value = aws_lb.nlb.dns_name
}

output "classic_policy" {
  value = var.classic_policy
}

output "pq_policy" {
  value = var.pq_policy
}

output "log_bucket" {
  value = aws_s3_bucket.logs.id
}

output "target_group_arns" {
  value = [
    aws_lb_target_group.alb_classic.arn,
    aws_lb_target_group.alb_pq.arn,
    aws_lb_target_group.nlb_classic.arn,
    aws_lb_target_group.nlb_pq.arn,
  ]
}
