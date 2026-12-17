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
