# ==============================================================================
# OUTPUTS
# ==============================================================================
#
# apply.sh prints the validation record from these for the manual step,
# validate.sh checks it, and destroy.sh uses the name to delete a record
# that was added by hand.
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

output "auto_validate" {
  value = var.auto_validate
}
