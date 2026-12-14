# ==============================================================================
# OUTPUTS
# ==============================================================================

output "listener_arn" {
  value = aws_lb_listener.https.arn
}

output "certificate_arn" {
  value = data.aws_acm_certificate.lab.arn
}
