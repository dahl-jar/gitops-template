locals {
  dev_environments = yamldecode(file("${var.environments_path}/aws/dev-environments.yaml"))
  files = [
    for name in fileset(var.environments_path, "*.yaml") :
    yamldecode(file("${var.environments_path}/${name}"))
  ]
  apps = [
    for app in local.files : merge(app, {
      environments = {
        production = app.environments.production
        dev        = try(local.dev_environments[app.service], {})
      }
    })
  ]
}

output "apps" {
  value = local.apps
}

variable "environments_path" {
  type        = string
  description = "Folder with one <service>.yaml per app and aws/dev-environments.yaml."
}
