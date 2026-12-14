# ==============================================================================
# BACKEND ROLE
# ==============================================================================
#
# SSM Session Manager and Run Command only: apply.sh uses Run Command to
# wait for the bootstrap to finish. The backend needs nothing else from AWS.
# ==============================================================================

resource "aws_iam_role" "backend" {
  name = "pq-tls-backend-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.backend.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "backend" {
  name = "pq-tls-backend-profile"
  role = aws_iam_role.backend.name
}

# ==============================================================================
# BACKEND
# ==============================================================================
#
# One Ubuntu 26.04 instance running NGINX in a private subnet with no public
# IP. Ubuntu 26.04 ships OpenSSL 3.5, which offers X25519MLKEM768 by
# default, so NGINX speaks post-quantum TLS with no extra setup.
#
# NGINX serves the demo page with TLS on two ports:
#
#   443   from the classic listeners       (ALB 443, NLB 443), classical
#         groups only
#   8443  from the post-quantum listeners  (ALB 8443, NLB 8443), hybrid
#         ML-KEM first
#
# Limiting 443 matters for the ALB: it offers its targets ML-KEM from every
# listener, so the backend is what keeps the classic listener classical on
# both hops.
#
# The page draws both hops of the request. Hop 1, browser to load
# balancer, comes from the listener's policy: the backend never sees that
# handshake. Hop 2, load balancer to backend, is measured: it is the key
# exchange of the connection NGINX is on. The policy names come from
# Terraform so the page can show them.
#
# The target groups hold this one instance, so a request that lands in the
# other Availability Zone has to cross zones; nlb.tf turns that on for the
# NLB (an ALB always does it).
# ==============================================================================

data "aws_ssm_parameter" "ubuntu_26_04" {
  name = "/aws/service/canonical/ubuntu/server/26.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

resource "aws_instance" "backend" {
  ami                    = data.aws_ssm_parameter.ubuntu_26_04.value
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.private_a.id
  vpc_security_group_ids = [aws_security_group.backend.id]
  iam_instance_profile   = aws_iam_instance_profile.backend.name

  root_block_device {
    volume_type = "gp3"
    volume_size = 8
  }

  metadata_options {
    http_tokens = "required"
  }

  # cloud-init only runs user data on first boot, so a change rebuilds the
  # instance.
  user_data_replace_on_change = true

  # Gzipped: the script carries the whole demo page, which takes it past
  # EC2's 16 KB user data limit. cloud-init unpacks it.
  user_data_base64 = base64gzip(templatefile("${path.module}/scripts/backend.sh.tpl", {
    classic_policy = var.classic_policy
    pq_policy      = var.pq_policy
  }))

  tags = {
    Name = "pq-tls-backend"
  }

  # User data needs the NAT route for apt as soon as the instance boots.
  depends_on = [aws_route_table_association.private_a]

  # A newer AMI later on should not rebuild a running lab.
  lifecycle {
    ignore_changes = [ami]
  }
}
