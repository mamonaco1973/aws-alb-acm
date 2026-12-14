# ==============================================================================
# OUTPUTS
# ==============================================================================
#
# apply.sh prints the manual steps from these, validate.sh checks the
# result, and destroy.sh uses the validation record's name to delete the
# record if it was added by hand.
# ==============================================================================

output "fqdn" {
  value = local.fqdn
}

output "certificate_arn" {
  value = aws_acm_certificate.lab.arn
}

output "zone_id" {
  value = data.aws_route53_zone.zone.zone_id
}

output "validation_record_name" {
  value = local.dvo.resource_record_name
}

output "validation_record_type" {
  value = local.dvo.resource_record_type
}

output "validation_record_value" {
  value = local.dvo.resource_record_value
}

output "self_signed_certificate_arn" {
  value = aws_acm_certificate.self_signed.arn
}

output "auto_validate" {
  value = var.auto_validate
}

output "alb_dns_name" {
  value = aws_lb.alb.dns_name
}

output "backend_instance_id" {
  value = aws_instance.backend.id
}

output "target_group_arn" {
  value = aws_lb_target_group.web.arn
}

output "https_listener_arn" {
  value = aws_lb_listener.https.arn
}
