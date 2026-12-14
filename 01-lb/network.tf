# ==============================================================================
# VPC
# ==============================================================================
#
# Two public and two private subnets across two Availability Zones (an ALB
# needs at least two):
#
#   public  - the ALB, the NLB and the NAT gateway; the only internet-facing
#             pieces.
#   private - the backend, with no public IP. The load balancers are the
#             only way in; the NAT gateway is its only way out (apt and
#             SSM).
#
# One NAT gateway, in us-east-1a, keeps the cost down. Production would run
# one per Availability Zone.
# ==============================================================================

resource "aws_vpc" "lb_vpc" {
  cidr_block           = "10.0.1.0/24"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "pq-tls-vpc"
  }
}

resource "aws_internet_gateway" "lb_igw" {
  vpc_id = aws_vpc.lb_vpc.id

  tags = {
    Name = "pq-tls-igw"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.lb_vpc.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.lb_igw.id
  }

  tags = {
    Name = "pq-tls-public-rt"
  }
}

resource "aws_subnet" "public_a" {
  vpc_id                  = aws_vpc.lb_vpc.id
  cidr_block              = "10.0.1.0/26"
  availability_zone       = "us-east-1a"
  map_public_ip_on_launch = false

  tags = {
    Name = "pq-tls-public-a"
  }
}

resource "aws_subnet" "public_b" {
  vpc_id                  = aws_vpc.lb_vpc.id
  cidr_block              = "10.0.1.64/26"
  availability_zone       = "us-east-1b"
  map_public_ip_on_launch = false

  tags = {
    Name = "pq-tls-public-b"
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
    Name = "pq-tls-nat-eip"
  }

  depends_on = [aws_internet_gateway.lb_igw]
}

resource "aws_nat_gateway" "nat" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public_a.id

  tags = {
    Name = "pq-tls-nat"
  }
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.lb_vpc.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.nat.id
  }

  tags = {
    Name = "pq-tls-private-rt"
  }
}

resource "aws_subnet" "private_a" {
  vpc_id            = aws_vpc.lb_vpc.id
  cidr_block        = "10.0.1.128/26"
  availability_zone = "us-east-1a"

  tags = {
    Name = "pq-tls-private-a"
  }
}

resource "aws_subnet" "private_b" {
  vpc_id            = aws_vpc.lb_vpc.id
  cidr_block        = "10.0.1.192/26"
  availability_zone = "us-east-1b"

  tags = {
    Name = "pq-tls-private-b"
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
#   ALB      443 classic, 8443 post-quantum
#   NLB      443 classic, 8443 post-quantum
#   backend  443 and 8443, only from the two load balancer groups
#
# The backend port matches the front listener port, so the backend's page
# can say which listener a request came through. The NLB keeps the client's
# own IP as the source address, but a backend rule that references the
# NLB's security group still matches the traffic the NLB forwards. There is
# no SSH; administration goes through SSM.
# ==============================================================================

resource "aws_security_group" "alb" {
  name        = "pq-tls-alb-sg"
  description = "HTTPS to the ALB"
  vpc_id      = aws_vpc.lb_vpc.id

  ingress {
    description = "HTTPS, classic policy"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.allowed_cidr]
  }

  ingress {
    description = "HTTPS, post-quantum policy"
    from_port   = 8443
    to_port     = 8443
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
    Name = "pq-tls-alb-sg"
  }
}

resource "aws_security_group" "nlb" {
  name        = "pq-tls-nlb-sg"
  description = "TLS to the NLB"
  vpc_id      = aws_vpc.lb_vpc.id

  ingress {
    description = "TLS, classic policy"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = [var.allowed_cidr]
  }

  ingress {
    description = "TLS, post-quantum policy"
    from_port   = 8443
    to_port     = 8443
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
    Name = "pq-tls-nlb-sg"
  }
}

resource "aws_security_group" "backend" {
  name        = "pq-tls-backend-sg"
  description = "TLS from the load balancers only"
  vpc_id      = aws_vpc.lb_vpc.id

  ingress {
    description     = "TLS from the classic listeners"
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id, aws_security_group.nlb.id]
  }

  ingress {
    description     = "TLS from the post-quantum listeners"
    from_port       = 8443
    to_port         = 8443
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id, aws_security_group.nlb.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "pq-tls-backend-sg"
  }
}
