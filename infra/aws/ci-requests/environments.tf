module "environments" {
  source = "../modules/environments"

  environments_path = "${path.module}/${var.environments_path}"
}

locals {
  app_repositories           = { for app in module.environments.apps : app.repo => tostring(app.repoId) if lookup(app, "repoId", null) != null }
  webhook_repository_sources = [{ (var.gitops_repo) = var.gitops_repo_id }, local.app_repositories]
  webhook_repositories       = merge(local.webhook_repository_sources...)
  webhook_repository_id_conflicts = sort(distinct(flatten([
    for source in local.webhook_repository_sources : [for repo, id in source : repo if local.webhook_repositories[repo] != id]
  ])))
}
