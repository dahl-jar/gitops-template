output "webhook_receiver_url" {
  value = one(aws_lambda_function_url.webhook_receiver[*].function_url)
}

output "webhook_repositories" {
  value = sort(keys(local.webhook_repositories))

  precondition {
    condition     = length(local.webhook_repository_id_conflicts) == 0
    error_message = "These webhook repositories have 2 different GitHub IDs across gitops_repo_id and environments: ${join(", ", local.webhook_repository_id_conflicts)}"
  }
}

output "jenkins_role_arns" {
  value = {
    AWS_ROLE_DEPLOY_REQUEST      = aws_iam_role.approval_request.arn
    AWS_ROLE_DEPLOY_PIN          = aws_iam_role.approval_pin.arn
    AWS_ROLE_DEV_DEPLOY_PIN      = aws_iam_role.dev_approval_pin.arn
    AWS_ROLE_DEV_DEPLOY_REQUEST  = aws_iam_role.dev_approval_request.arn
    AWS_ROLE_DEV_DEPLOY_DECISION = aws_iam_role.dev_deploy_decision.arn
    AWS_ROLE_APPROVAL_READ       = aws_iam_role.approval_read.arn
  }
}
