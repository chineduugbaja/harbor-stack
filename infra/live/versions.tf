terraform {
  # 1.10: S3 native state locking (use_lockfile). 1.11: write-only arguments,
  # which keep generated secrets out of state and plan files.
  required_version = ">= 1.11, < 2.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
  }

  # Partial configuration: bucket/key/region come from
  # environments/<env>.backend.hcl so each environment has its own state.
  backend "s3" {}
}
