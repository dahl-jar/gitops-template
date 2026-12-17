variable "vault_address" {
  type = string
  # change this: OpenBao address
  default = "http://openbao.vault.svc:8200"
}

variable "vault_login_role" {
  description = "Jenkins passes its login role. Leave this null for manual applies."
  type        = string
  ephemeral   = true
  default     = null
}

variable "role_token_ttl_seconds" {
  description = "Lifetime and maximum lifetime of Kubernetes role tokens in seconds."
  type        = number
  default     = 3600
}
