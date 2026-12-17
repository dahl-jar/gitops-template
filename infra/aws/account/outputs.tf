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
