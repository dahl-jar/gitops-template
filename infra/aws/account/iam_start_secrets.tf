locals {
  start_secrets_read_name      = "${local.resource_stem}-jenkins-start-secrets-read"
  start_secrets_app            = "jenkins"
  start_secrets_parameters_arn = "${local.config_parameters_arn}/${local.start_secrets_app}/prod/*"
  start_secrets_subject        = "jenkins-controller:start-secrets"
}

resource "aws_iam_role" "start_secrets_read" {
  name = local.start_secrets_read_name
  path = local.role_path
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [local.jenkins_trust.start_secrets_read]
  })
}

resource "aws_iam_policy" "start_secrets_read" {
  name = aws_iam_role.start_secrets_read.name
  path = local.role_path
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadStartSecrets"
        Effect   = "Allow"
        Action   = ["ssm:GetParameters"]
        Resource = [local.start_secrets_parameters_arn]
      },
      {
        Sid      = "DecryptThroughSsm"
        Effect   = "Allow"
        Action   = ["kms:Decrypt"]
        Resource = data.aws_kms_key.ssm.arn
        Condition = {
          StringEquals = { "kms:ViaService" = local.ssm_service_host }
          StringLike   = { "kms:EncryptionContext:PARAMETER_ARN" = [local.start_secrets_parameters_arn] }
        }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "start_secrets_read" {
  role       = aws_iam_role.start_secrets_read.name
  policy_arn = aws_iam_policy.start_secrets_read.arn
}
