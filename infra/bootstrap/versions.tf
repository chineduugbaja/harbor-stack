terraform {
  required_version = ">= 1.11, < 2.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # First run uses local state (the bucket does not exist yet). Afterwards,
  # uncomment, fill in, and `terraform init -migrate-state`.
  # backend "s3" {
  #   bucket       = "orders-platform-tfstate-<account-id>"
  #   key          = "bootstrap.tfstate"
  #   region       = "eu-west-2"
  #   encrypt      = true
  #   use_lockfile = true
  # }
}

provider "aws" {
  region              = var.aws_region
  allowed_account_ids = [var.aws_account_id]
  default_tags {
    tags = {
      Project   = var.project
      ManagedBy = "terraform"
      Stack     = "bootstrap"
    }
  }
}
