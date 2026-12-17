locals {
  signing_names       = { for kind in ["app", "ci"] : kind => "${var.name_prefix}-${kind}-image-signing" }
  signing_key_actions = ["kms:DescribeKey", "kms:GetPublicKey", "kms:Sign"]
}

resource "aws_kms_key" "image_signing" {
  for_each = local.signing_names

  description              = "cosign ${each.key} image signing key"
  customer_master_key_spec = "ECC_NIST_P256"
  key_usage                = "SIGN_VERIFY"
  deletion_window_in_days  = 30
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AccountAdministers"
        Effect    = "Allow"
        Principal = { AWS = "arn:aws:iam::${local.account_id}:root" }
        Action    = "kms:*"
        Resource  = "*"
      }
    ]
  })
}

resource "aws_kms_alias" "image_signing" {
  for_each = local.signing_names

  name          = "alias/${each.value}"
  target_key_id = aws_kms_key.image_signing[each.key].key_id
}

resource "aws_iam_role" "image_signing" {
  for_each = local.signing_names

  name = each.value
  path = local.role_path
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [local.jenkins_trust["${each.key}_image_signing"]]
  })
}

resource "aws_iam_policy" "image_signing" {
  for_each = local.signing_names

  name = aws_iam_role.image_signing[each.key].name
  path = local.role_path
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "SignImages"
        Effect   = "Allow"
        Action   = local.signing_key_actions
        Resource = [aws_kms_key.image_signing[each.key].arn]
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "image_signing" {
  for_each = local.signing_names

  role       = aws_iam_role.image_signing[each.key].name
  policy_arn = aws_iam_policy.image_signing[each.key].arn
}
