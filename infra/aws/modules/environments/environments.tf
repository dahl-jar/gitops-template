locals {
  production = {
    for name in fileset(var.environments_path, "*.yaml") :
    name => yamldecode(file("${var.environments_path}/${name}"))
  }
  apps = [
    for name, app in local.production : merge(app, {
      environments = {
        production = app.environments.production
        dev        = yamldecode(file("${var.environments_path}/dev/${name}"))
      }
    })
  ]

  # change this: the GitHub OIDC subject of each app repo
  github_subjects = {
    for app in local.apps : app.repo => (
      lookup(app, "repoId", null) == null
      ? "repo:${app.repo}"
      : "repo:${split("/", app.repo)[0]}@${var.github_owner_id}/${split("/", app.repo)[1]}@${app.repoId}"
    )
  }
}
