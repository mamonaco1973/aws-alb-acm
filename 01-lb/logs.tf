# ==============================================================================
# LOG BUCKET
# ==============================================================================
#
# ALB connection logs (prefix alb/) and NLB access logs (prefix nlb/). Both
# record the key exchange of every client handshake in tls_keyexchange,
# which is AWS's own record of whether a connection was post-quantum.
# logs.sh reads them back. Entries arrive in files about every 5 minutes.
#
# Two different services write here:
#
#   ALB  - the Elastic Load Balancing account for us-east-1 (127311923021)
#          and the newer logdelivery.elasticloadbalancing.amazonaws.com
#          service principal.
#   NLB  - delivery.logs.amazonaws.com (log delivery), which also needs
#          GetBucketAcl.
#
# force_destroy lets destroy.sh remove the bucket with its logs in it.
# Log delivery only works with SSE-S3, the default encryption.
# ==============================================================================

resource "aws_s3_bucket" "logs" {
  bucket        = "pq-tls-logs-${data.aws_caller_identity.current.account_id}"
  force_destroy = true

  tags = {
    Name = "pq-tls-logs"
  }
}

resource "aws_s3_bucket_public_access_block" "logs" {
  bucket = aws_s3_bucket.logs.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id

  rule {
    id     = "expire"
    status = "Enabled"

    filter {}

    expiration {
      days = 7
    }
  }
}

locals {
  account_id = data.aws_caller_identity.current.account_id
  alb_logs   = "${aws_s3_bucket.logs.arn}/alb/AWSLogs/${local.account_id}/*"
  nlb_logs   = "${aws_s3_bucket.logs.arn}/nlb/AWSLogs/${local.account_id}/*"
}

resource "aws_s3_bucket_policy" "logs" {
  bucket = aws_s3_bucket.logs.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AlbElbAccount"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::127311923021:root" }
        Action    = "s3:PutObject"
        Resource  = local.alb_logs
      },
      {
        Sid       = "AlbLogDelivery"
        Effect    = "Allow"
        Principal = { Service = "logdelivery.elasticloadbalancing.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = local.alb_logs
      },
      {
        Sid       = "NlbLogDeliveryWrite"
        Effect    = "Allow"
        Principal = { Service = "delivery.logs.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = local.nlb_logs
        Condition = {
          StringEquals = {
            "s3:x-amz-acl"      = "bucket-owner-full-control"
            "aws:SourceAccount" = local.account_id
          }
        }
      },
      {
        Sid       = "NlbLogDeliveryAcl"
        Effect    = "Allow"
        Principal = { Service = "delivery.logs.amazonaws.com" }
        Action    = "s3:GetBucketAcl"
        Resource  = aws_s3_bucket.logs.arn
        Condition = {
          StringEquals = {
            "aws:SourceAccount" = local.account_id
          }
        }
      }
    ]
  })

  depends_on = [aws_s3_bucket_public_access_block.logs]
}
