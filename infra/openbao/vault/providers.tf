provider "vault" {
  address          = var.vault_address
  skip_child_token = true

  dynamic "auth_login_jwt" {
    for_each = var.vault_login_role == null ? [] : [var.vault_login_role]
    content {
      mount = "jenkins"
      role  = auth_login_jwt.value
    }
  }
}
