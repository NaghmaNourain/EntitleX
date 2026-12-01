terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Remote state (S3 + DynamoDB lock). Partial config — supply the rest at init:
  #   terraform init -backend-config=backend.hcl            (see backend.hcl.example)
  # CI passes -backend-config flags from GitHub Environment variables.
  # For a throwaway local lab without a bucket: terraform init -backend=false is
  # enough for validate; or add a git-ignored backend_override.tf with backend "local" {}.
  backend "s3" {}
}
