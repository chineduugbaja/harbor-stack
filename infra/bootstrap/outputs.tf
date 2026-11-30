output "state_bucket" {
  value = aws_s3_bucket.tfstate.bucket
}

output "ecr_repository_urls" {
  value = { for k, r in aws_ecr_repository.this : k => r.repository_url }
}

output "ci_role_arns" {
  description = "Paste into GitHub repository/environment variables (or Bitbucket) — see README."
  value = {
    plan    = aws_iam_role.plan.arn
    publish = var.create_ecr_repositories ? aws_iam_role.publish[0].arn : null
    deploy  = { for k, r in aws_iam_role.deploy : k => r.arn }
  }
}
