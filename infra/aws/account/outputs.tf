output "github_oidc_provider_arn" {
  value = aws_iam_openid_connect_provider.github.arn
}

output "jenkins_oidc_provider_arn" {
  value = aws_iam_openid_connect_provider.jenkins.arn
}

output "jenkins_oidc_issuer" {
  value = local.jenkins_oidc_issuer
}

output "jenkins_image_jobs" {
  value = local.jenkins_image_jobs
}

output "trust_anchor_arn" {
  value = aws_rolesanywhere_trust_anchor.ca.arn
}

output "jenkins_role_arns" {
  value = {
    AWS_ROLE_TERRAFORM_PLAN   = aws_iam_role.terraform_plan.arn
    AWS_ROLE_TERRAFORM_APPLY  = aws_iam_role.terraform_apply.arn
    AWS_ROLE_CONFIG_READ      = aws_iam_role.config_read.arn
    AWS_ROLE_IMAGE_SIGNING    = aws_iam_role.image_signing["app"].arn
    AWS_ROLE_CI_IMAGE_SIGNING = aws_iam_role.image_signing["ci"].arn
    START_SECRETS_ROLE_ARN    = aws_iam_role.start_secrets_read.arn
  }
}
