provider "aws" {
  region = var.aws_region

  # Guard rail: refuse to run the staging config against the production
  # account (or vice versa) even if someone has the wrong credentials loaded.
  allowed_account_ids = [var.aws_account_id]

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      ManagedBy   = "terraform"
      Repository  = "orders-platform"
    }
  }
}
