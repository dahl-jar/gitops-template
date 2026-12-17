resource "vault_policy" "job_starter" {
  name   = "job-starter"
  policy = <<-EOT
    path "secret/data/job-starter" {
      capabilities = ["read"]
    }
  EOT
}

resource "vault_kubernetes_auth_backend_role" "job_starter" {
  backend                          = vault_auth_backend.kubernetes.path
  role_name                        = "job-starter"
  bound_service_account_names      = ["job-starter"]
  bound_service_account_namespaces = ["job-starter"]
  audience                         = local.kubernetes_audience
  token_policies                   = [vault_policy.job_starter.name]
  token_ttl                        = var.role_token_ttl_seconds
  token_max_ttl                    = var.role_token_ttl_seconds
}
