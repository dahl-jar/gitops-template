output "node_pull_profile_arn" {
  value = aws_rolesanywhere_profile.node_pull.arn
}

output "jenkins_role_arns" {
  value = merge(
    {
      AWS_ROLE_ECR_PULL          = aws_iam_role.jenkins_pull.arn
      AWS_ROLE_IMAGE_DIGEST_READ = aws_iam_role.image_digest_read.arn
      AWS_ROLE_DEPENDENCY_FETCH  = aws_iam_role.dependency_fetch.arn
    },
    { for name, role in aws_iam_role.jenkins_push : "AWS_ROLE_ECR_PUSH_${replace(upper(name), "-", "_")}" => role.arn },
    { for name, role in aws_iam_role.image_push : "AWS_ROLE_IMAGE_PUSH_${replace(upper(name), "-", "_")}" => role.arn },
  )
}
