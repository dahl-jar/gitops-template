locals {
  # change this: application secret declarations
  entries = {
    DB_APP_PASSWORD = { readers = { app = { environments = local.workload_environments } } }
    DB_PASSWORD = {
      readers = {
        app      = { environments = local.workload_environments }
        postgres = { environments = local.workload_environments }
      }
    }
    POSTGRES_DB   = { readers = { postgres = { environments = local.workload_environments } } }
    POSTGRES_USER = { readers = { postgres = { environments = local.workload_environments } } }
  }
  app_declarations = {
    # change this: production namespace
    dev = { example = local.entries }
    # change this: production namespace
    production = { example = local.entries }
  }

  shared_environment    = "shared"
  workload_environments = ["dev", "production"]
  known_environments    = concat([local.shared_environment], local.workload_environments)
  environment_namespace_suffixes = {
    dev        = "-dev"
    production = ""
  }
  entry_name_pattern = "^[A-Z][A-Z0-9_]*$"
  workload_pattern   = "^[a-z][a-z0-9-]*$"

  declarations_valid = length(local.app_workloads) > 0 && alltrue(flatten([
    for environment, apps in local.app_declarations : [
      for app, entries in apps : [
        for name, entry in entries : concat(
          [can(regex(local.entry_name_pattern, name))],
          [for workload, reader in entry.readers : can(regex(local.workload_pattern, workload)) && length(setsubtract(reader.environments, local.known_environments)) == 0]
        )
      ]
    ]
  ]))

  workload_reads = flatten([
    for environment, apps in local.app_declarations : [
      for app, entries in apps : [
        for name, entry in entries : [
          for workload, reader in entry.readers : {
            key       = "${app}-${environment}-${workload}"
            workload  = workload
            namespace = "${app}${local.environment_namespace_suffixes[environment]}"
            path      = "secret/data/${app}/${contains(reader.environments, local.shared_environment) ? local.shared_environment : environment}/${name}"
          } if contains(reader.environments, environment) || contains(reader.environments, local.shared_environment)
        ]
      ]
    ]
  ])

  app_workloads = { for read in local.workload_reads : read.key => read... }
}

resource "terraform_data" "declarations" {
  lifecycle {
    precondition {
      condition     = local.declarations_valid
      error_message = "no workload reads or an app declaration has an entry name outside ${local.entry_name_pattern}, a reader name outside ${local.workload_pattern} or an environment other than ${join(", ", local.known_environments)}"
    }
  }
}

resource "vault_policy" "app_workload" {
  for_each = local.app_workloads
  name     = each.key
  policy   = join("", [for path in sort(distinct(each.value[*].path)) : format(local.read_policy_format, path)])
}

resource "vault_kubernetes_auth_backend_role" "app_workload" {
  for_each                         = local.app_workloads
  backend                          = vault_auth_backend.kubernetes.path
  role_name                        = each.key
  bound_service_account_names      = [each.value[0].workload]
  bound_service_account_namespaces = [each.value[0].namespace]
  audience                         = local.kubernetes_audience
  token_policies                   = [vault_policy.app_workload[each.key].name]
  token_ttl                        = var.role_token_ttl_seconds
  token_max_ttl                    = var.role_token_ttl_seconds
}
