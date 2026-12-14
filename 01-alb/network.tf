# ==============================================================================
# VPC
# ==============================================================================
#
# Two public and two private subnets across two Availability Zones (an ALB
# needs at least two):
#
#   public  - the ALB and the NAT gateway; the only internet-facing pieces.
#   private - the backend, with no public IP. The ALB is the only way in;
#             the NAT gateway is its only way out (apt and SSM).
#
# One NAT gateway, in us-east-1a, keeps the cost down. Production would run
# one per Availability Zone.
# ==============================================================================

resource "aws_vpc" "lb_vpc" {
  cidr_block           = "10.0.1.0/24"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "alb-acm-vpc"
  }
}

resource "aws_internet_gateway" "lb_igw" {
  vpc_id = aws_vpc.lb_vpc.id

  tags = {
    Name = "alb-acm-igw"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.lb_vpc.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.lb_igw.id
  }

  tags = {
    Name = "alb-acm-public-rt"
  }
}

resource "aws_subnet" "public_a" {
  vpc_id                  = aws_vpc.lb_vpc.id
  cidr_block              = "10.0.1.0/26"
  availability_zone       = "us-east-1a"
  map_public_ip_on_launch = false

  tags = {
    Name = "alb-acm-public-a"
  }
}

resource "aws_subnet" "public_b" {
  vpc_id                  = aws_vpc.lb_vpc.id
  cidr_block              = "10.0.1.64/26"
  availability_zone       = "us-east-1b"
  map_public_ip_on_launch = false

  tags = {
    Name = "alb-acm-public-b"
  }
}

resource "aws_route_table_association" "public_a" {
  subnet_id      = aws_subnet.public_a.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "public_b" {
  subnet_id      = aws_subnet.public_b.id
  route_table_id = aws_route_table.public.id
}

resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name = "alb-acm-nat-eip"
  }

  depends_on = [aws_internet_gateway.lb_igw]
}

resource "aws_nat_gateway" "nat" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public_a.id

  tags = {
    Name = "alb-acm-nat"
  }
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.lb_vpc.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.nat.id
  }

  tags = {
    Name = "alb-acm-private-rt"
  }
}

resource "aws_subnet" "private_a" {
  vpc_id            = aws_vpc.lb_vpc.id
  cidr_block        = "10.0.1.128/26"
  availability_zone = "us-east-1a"

  tags = {
    Name = "alb-acm-private-a"
  }
}

resource "aws_subnet" "private_b" {
  vpc_id            = aws_vpc.lb_vpc.id
  cidr_block        = "10.0.1.192/26"
  availability_zone = "us-east-1b"

  tags = {
    Name = "alb-acm-private-b"
  }
}

resource "aws_route_table_association" "private_a" {
  subnet_id      = aws_subnet.private_a.id
  route_table_id = aws_route_table.private.id
}

resource "aws_route_table_association" "private_b" {
  subnet_id      = aws_subnet.private_b.id
  route_table_id = aws_route_table.private.id
}

# ==============================================================================
# SECURITY GROUPS
# ==============================================================================
#
#   ALB      80 (only to redirect) and 443 from allowed_cidr
#   backend  443, only from the ALB's security group
#
# There is no SSH; administration goes through SSM Session Manager.
# ==============================================================================

resource "aws_security_group" "alb" {
  name        = "alb-acm-alb-sg"
  description = "HTTP and HTTPS to the ALB"
  vpc_id      = aws_vpc.lb_vpc.id

  ingress {
    description = "HTTP, redirected to HTTPS"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.allowed_cidr]
  }

  ingress {
    description = "HTTPS with the ACM certificate"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.allowed_cidr]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "alb-acm-alb-sg"
  }
}

resource "aws_security_group" "backend" {
  name        = "alb-acm-backend-sg"
  description = "HTTPS from the ALB only"
  vpc_id      = aws_vpc.lb_vpc.id

  ingress {
    description     = "HTTPS from the ALB"
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "alb-acm-backend-sg"
  }
}
