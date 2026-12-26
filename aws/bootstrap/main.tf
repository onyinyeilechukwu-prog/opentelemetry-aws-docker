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
    key          = "otel-demo/bootstrap.tfstate"
    region       = "us-east-1"
    use_lockfile = true
  }
}

provider "aws" {
  region = "us-east-1"
}

# 1. DNS for the domain
resource "aws_route53_zone" "otel_domain" {
  name = "onyinyeilechukwu.com"

  lifecycle {
    prevent_destroy = true
  }
}

# 2. Image registry
resource "aws_ecr_repository" "otel_demo" {
  name = "otel-demo"
}

# 3. Let AWS trust GitHub's login tokens
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

# 4. Role for Terraform and Ansible (pull requests and the infra environment)
resource "aws_iam_role" "terraform_ci" {
  name = "otel-terraform-ci"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Federated = aws_iam_openid_connect_provider.github.arn }
        Action    = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
            "token.actions.githubusercontent.com:sub" = [
              "repo:onyinyeilechukwu-prog@272174174/opentelemetry-aws-docker@1508344001:pull_request",
              "repo:onyinyeilechukwu-prog@272174174/opentelemetry-aws-docker@1508344001:environment:infra",
              "repo:onyinyeilechukwu-prog@272174174/opentelemetry-aws-kubernetes@1512415740:pull_request",
              "repo:onyinyeilechukwu-prog@272174174/opentelemetry-aws-kubernetes@1512415740:environment:infra"
            ]
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "terraform_ci" {
  role       = aws_iam_role.terraform_ci.name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}

# 5. Role for pushing images (main branch only)
resource "aws_iam_role" "image_push" {
  name = "otel-image-push"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Federated = aws_iam_openid_connect_provider.github.arn }
        Action    = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
            "token.actions.githubusercontent.com:sub" = [
              "repo:onyinyeilechukwu-prog@272174174/opentelemetry-aws-docker@1508344001:ref:refs/heads/main",
              "repo:onyinyeilechukwu-prog@272174174/opentelemetry-aws-kubernetes@1512415740:ref:refs/heads/main"
            ]
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "image_push" {
  name = "otel-image-push"
  role = aws_iam_role.image_push.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:InitiateLayerUpload",
          "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload",
          "ecr:PutImage",
          "ecr:BatchGetImage"
        ]
        Resource = aws_ecr_repository.otel_demo.arn
      },
      {
        Effect   = "Allow"
        Action   = "ssm:GetParameter"
        Resource = "arn:aws:ssm:us-east-1:376541704366:parameter/otel-demo/last-good-tag"
      }
    ]
  })
}

# 6. Role for deploying (production environment only)
resource "aws_iam_role" "app_deploy" {
  name = "otel-app-deploy"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Federated = aws_iam_openid_connect_provider.github.arn }
        Action    = "sts:AssumeRoleWithWebIdentity"
        Condition = {
          StringEquals = {
            "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
            "token.actions.githubusercontent.com:sub" = "repo:onyinyeilechukwu-prog@272174174/opentelemetry-aws-docker@1508344001:environment:production"
          }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy" "app_deploy" {
  name = "otel-app-deploy"
  role = aws_iam_role.app_deploy.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = "ec2:DescribeInstances"
        Resource = "*"
      },
      {
        Effect    = "Allow"
        Action    = "ssm:StartSession"
        Resource  = "arn:aws:ec2:us-east-1:376541704366:instance/*"
        Condition = { StringEquals = { "ssm:resourceTag/Project" = "otel-demo" } }
      },
      {
        Effect   = "Allow"
        Action   = "ssm:StartSession"
        Resource = "arn:aws:ssm:us-east-1:376541704366:document/SSM-SessionManagerRunShell"
      },
      {
        Effect   = "Allow"
        Action   = "ssm:TerminateSession"
        Resource = "arn:aws:ssm:us-east-1:376541704366:session/*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:GetObject", "s3:DeleteObject"]
        Resource = "arn:aws:s3:::otel-demo-ansible-376541704366/*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetBucketLocation", "s3:ListBucket"]
        Resource = "arn:aws:s3:::otel-demo-ansible-376541704366"
      },
      {
        Effect   = "Allow"
        Action   = ["ssm:GetParameter", "ssm:PutParameter"]
        Resource = "arn:aws:ssm:us-east-1:376541704366:parameter/otel-demo/last-good-tag"
      },
      {
        Effect = "Allow"
        Action = "ssm:GetParameter"
        Resource = [
          "arn:aws:ssm:us-east-1:376541704366:parameter/otel-demo/postgres-password",
          "arn:aws:ssm:us-east-1:376541704366:parameter/otel-demo/postgres-astronomy-password"
        ]
      }
    ]
  })
}

# 7. Values you need afterwards
output "name_servers" {
  value = aws_route53_zone.otel_domain.name_servers
}

output "terraform_ci_role_arn" {
  value = aws_iam_role.terraform_ci.arn
}

output "image_push_role_arn" {
  value = aws_iam_role.image_push.arn
}

output "app_deploy_role_arn" {
  value = aws_iam_role.app_deploy.arn
}