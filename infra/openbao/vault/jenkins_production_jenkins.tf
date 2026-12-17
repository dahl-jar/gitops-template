locals {
  jenkins_secret_keys = [
    "CASC_RELOAD_TOKEN",
    "GITHUB_APP_ID",
    "GITHUB_APP_PRIVATE_KEY",
    "GITOPS_DEPLOY_PRIVATE_KEY",
    "CLOUDFLARE_PAGES_API_TOKEN",
    "CLOUDFLARE_PAGES_ACCOUNT_ID",
    "CHAT_WEBHOOK_URL",
    "GITHUB_HOOK_TOKEN",
    "CI_BOT_PASSWORD",
  ]
}

resource "vault_policy" "jenkins_production_jenkins" {
  name   = "jenkins-production-jenkins"
  policy = join("", [for key in local.jenkins_secret_keys : format(local.read_policy_format, "secret/data/jenkins/production/${key}")])
}

resource "vault_kubernetes_auth_backend_role" "jenkins_production_jenkins" {
  backend                          = vault_auth_backend.kubernetes.path
  role_name                        = "jenkins-production-jenkins"
  bound_service_account_names      = ["jenkins"]
  bound_service_account_namespaces = ["jenkins"]
  audience                         = local.kubernetes_audience
  token_policies                   = [vault_policy.jenkins_production_jenkins.name]
  token_ttl                        = var.role_token_ttl_seconds
  token_max_ttl                    = var.role_token_ttl_seconds
}
