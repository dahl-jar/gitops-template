locals {
  kubernetes_audience = "openbao"
  read_policy_format  = "path \"%s\" {\n  capabilities = [\"read\"]\n}\n"
}
