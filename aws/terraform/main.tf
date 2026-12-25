terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  backend "s3" {
    bucket       = "otel-demo-tfstate-376541704366"
    key          = "otel-demo/infra.tfstate"
    region       = "us-east-1"
    use_lockfile = true
  }
}

provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = {
      Project = "otel-demo"
    }
  }
}

variable "admin_cidr" {
  type      = string
  sensitive = true
}

data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
}

data "aws_route53_zone" "otel_domain" {
  name = "onyinyeilechukwu.com"
}

resource "aws_vpc" "otel_vpc" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
}

resource "aws_subnet" "otel_public_subnet_a" {
  vpc_id            = aws_vpc.otel_vpc.id
  cidr_block        = "10.0.1.0/24"
  availability_zone = "us-east-1a"
}

resource "aws_subnet" "otel_public_subnet_b" {
  vpc_id            = aws_vpc.otel_vpc.id
  cidr_block        = "10.0.3.0/24"
  availability_zone = "us-east-1b"
}

resource "aws_subnet" "otel_private_subnet_a" {
  vpc_id            = aws_vpc.otel_vpc.id
  cidr_block        = "10.0.2.0/24"
  availability_zone = "us-east-1a"
}

resource "aws_subnet" "otel_private_subnet_b" {
  vpc_id            = aws_vpc.otel_vpc.id
  cidr_block        = "10.0.4.0/24"
  availability_zone = "us-east-1b"
}

resource "aws_default_security_group" "otel_default" {
  vpc_id = aws_vpc.otel_vpc.id
}

resource "aws_internet_gateway" "otel_internet_gateway" {
  vpc_id = aws_vpc.otel_vpc.id
}

resource "aws_eip" "otel_nat_eip" {
  domain = "vpc"
}

resource "aws_nat_gateway" "otel_nat_gateway" {
  allocation_id = aws_eip.otel_nat_eip.id
  subnet_id     = aws_subnet.otel_public_subnet_a.id

  depends_on = [aws_internet_gateway.otel_internet_gateway]
}

resource "aws_route_table" "otel_public_rt" {
  vpc_id = aws_vpc.otel_vpc.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.otel_internet_gateway.id
  }
}

resource "aws_route_table_association" "otel_public_a" {
  subnet_id      = aws_subnet.otel_public_subnet_a.id
  route_table_id = aws_route_table.otel_public_rt.id
}

resource "aws_route_table_association" "otel_public_b" {
  subnet_id      = aws_subnet.otel_public_subnet_b.id
  route_table_id = aws_route_table.otel_public_rt.id
}

resource "aws_route_table" "otel_private_rt" {
  vpc_id = aws_vpc.otel_vpc.id

  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.otel_nat_gateway.id
  }
}

resource "aws_route_table_association" "otel_private_a" {
  subnet_id      = aws_subnet.otel_private_subnet_a.id
  route_table_id = aws_route_table.otel_private_rt.id
}

resource "aws_route_table_association" "otel_private_b" {
  subnet_id      = aws_subnet.otel_private_subnet_b.id
  route_table_id = aws_route_table.otel_private_rt.id
}

resource "aws_vpc_endpoint" "otel_s3" {
  vpc_id            = aws_vpc.otel_vpc.id
  service_name      = "com.amazonaws.us-east-1.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.otel_private_rt.id]
}

resource "aws_security_group" "otel_alb_sg" {
  name   = "otel-alb-sg"
  vpc_id = aws_vpc.otel_vpc.id
}

resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  security_group_id = aws_security_group.otel_alb_sg.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

resource "aws_vpc_security_group_ingress_rule" "alb_https" {
  security_group_id = aws_security_group.otel_alb_sg.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "alb_all" {
  security_group_id = aws_security_group.otel_alb_sg.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_security_group" "otel_ec2_sg" {
  name   = "otel-ec2-sg"
  vpc_id = aws_vpc.otel_vpc.id
}

resource "aws_vpc_security_group_ingress_rule" "ec2_from_alb" {
  security_group_id            = aws_security_group.otel_ec2_sg.id
  referenced_security_group_id = aws_security_group.otel_alb_sg.id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
}

resource "aws_vpc_security_group_egress_rule" "ec2_all" {
  security_group_id = aws_security_group.otel_ec2_sg.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

resource "aws_iam_role" "otel_ssm_role" {
  name = "otel-ssm-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Service = "ec2.amazonaws.com" }
        Action    = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "otel_ssm_core" {
  role       = aws_iam_role.otel_ssm_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "otel_ecr_read" {
  role       = aws_iam_role.otel_ssm_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

resource "aws_iam_instance_profile" "otel_ssm_profile" {
  name = "otel-ssm-profile"
  role = aws_iam_role.otel_ssm_role.name
}

resource "aws_s3_bucket" "otel_ansible" {
  bucket        = "otel-demo-ansible-376541704366"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "otel_ansible" {
  bucket                  = aws_s3_bucket.otel_ansible.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_instance" "otel_ec2" {
  ami                    = data.aws_ssm_parameter.ubuntu.value
  instance_type          = "m7i-flex.large"
  subnet_id              = aws_subnet.otel_private_subnet_a.id
  vpc_security_group_ids = [aws_security_group.otel_ec2_sg.id]
  iam_instance_profile   = aws_iam_instance_profile.otel_ssm_profile.name

  metadata_options {
    http_tokens = "required"
  }

  root_block_device {
    volume_size = 30
    volume_type = "gp3"
    encrypted   = true
  }

  tags = {
    Name = "otel-demo"
  }

  lifecycle {
    ignore_changes = [ami]
  }
}

resource "aws_acm_certificate" "otel_cert" {
  domain_name               = "onyinyeilechukwu.com"
  subject_alternative_names = ["www.onyinyeilechukwu.com"]
  validation_method         = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "otel_cert_validation" {
  for_each = {
    for o in aws_acm_certificate.otel_cert.domain_validation_options : o.domain_name => o
  }

  zone_id = data.aws_route53_zone.otel_domain.zone_id
  name    = each.value.resource_record_name
  type    = each.value.resource_record_type
  records = [each.value.resource_record_value]
  ttl     = 60
}

resource "aws_acm_certificate_validation" "otel_cert" {
  certificate_arn         = aws_acm_certificate.otel_cert.arn
  validation_record_fqdns = [for r in aws_route53_record.otel_cert_validation : r.fqdn]
}

resource "aws_lb" "otel_alb" {
  name               = "otel-alb"
  load_balancer_type = "application"
  security_groups    = [aws_security_group.otel_alb_sg.id]
  subnets            = [aws_subnet.otel_public_subnet_a.id, aws_subnet.otel_public_subnet_b.id]

  drop_invalid_header_fields = true
}

resource "aws_lb_target_group" "otel_tg" {
  name     = "otel-tg"
  port     = 8080
  protocol = "HTTP"
  vpc_id   = aws_vpc.otel_vpc.id
}

resource "aws_lb_target_group_attachment" "otel_ec2" {
  target_group_arn = aws_lb_target_group.otel_tg.arn
  target_id        = aws_instance.otel_ec2.id
  port             = 8080
}

resource "aws_lb_listener" "otel_http" {
  load_balancer_arn = aws_lb.otel_alb.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"
    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

resource "aws_lb_listener" "otel_https" {
  load_balancer_arn = aws_lb.otel_alb.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate_validation.otel_cert.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.otel_tg.arn
  }
}

resource "aws_lb_listener_rule" "otel_admin_allow" {
  listener_arn = aws_lb_listener.otel_https.arn
  priority     = 10

  condition {
    path_pattern {
      values = ["/feature*", "/loadgen*", "/grafana*", "/jaeger*"]
    }
  }
  condition {
    source_ip {
      values = [var.admin_cidr]
    }
  }

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.otel_tg.arn
  }
}

resource "aws_lb_listener_rule" "otel_admin_block" {
  listener_arn = aws_lb_listener.otel_https.arn
  priority     = 20

  condition {
    path_pattern {
      values = ["/feature*", "/loadgen*", "/grafana*", "/jaeger*"]
    }
  }

  action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      status_code  = "403"
    }
  }
}

resource "aws_route53_record" "otel_apex" {
  zone_id = data.aws_route53_zone.otel_domain.zone_id
  name    = "onyinyeilechukwu.com"
  type    = "A"

  alias {
    name                   = aws_lb.otel_alb.dns_name
    zone_id                = aws_lb.otel_alb.zone_id
    evaluate_target_health = true
  }
}

resource "aws_route53_record" "otel_www" {
  zone_id = data.aws_route53_zone.otel_domain.zone_id
  name    = "www.onyinyeilechukwu.com"
  type    = "A"

  alias {
    name                   = aws_lb.otel_alb.dns_name
    zone_id                = aws_lb.otel_alb.zone_id
    evaluate_target_health = true
  }
}