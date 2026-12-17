locals {
  config_read_name = "${var.name_prefix}-deploy-config-read"

  config_paths = sort(distinct(flatten([
    for app in module.environments.apps : [
      for environment in app.environments : ["${app.service}/shared", "${app.service}/${environment.config}"]
      if lookup(environment, "config", "") != ""
    ]
  ])))

  config_parameter_arns = flatten([
    for path in local.config_paths : ["${local.config_parameters_arn}/${path}", "${local.config_parameters_arn}/${path}/*"]
  ])
}

resource "aws_iam_role" "config_read" {
  name = local.config_read_name
  path = local.role_path
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [local.jenkins_trust.config_read]
  })
}

resource "aws_iam_policy" "config_read" {
  name = aws_iam_role.config_read.name
  path = local.role_path
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadAppConfig"
        Effect   = "Allow"
        Action   = ["ssm:GetParametersByPath", "ssm:GetParameter"]
        Resource = local.config_parameter_arns
      },
      {
        Sid      = "DecryptThroughSsm"
        Effect   = "Allow"
        Action   = ["kms:Decrypt"]
        Resource = data.aws_kms_key.ssm.arn
        Condition = {
          StringEquals = { "kms:ViaService" = local.ssm_service_host }
          StringLike   = { "kms:EncryptionContext:PARAMETER_ARN" = local.config_parameter_arns }
        }
      }
    ]
  })

  lifecycle {
    precondition {
      condition     = !contains([for path in local.config_paths : split("/", path)[0]], local.start_secrets_app)
      error_message = "An app named ${local.start_secrets_app} would give ${local.config_read_name} parameters under ${local.config_parameters_arn}/${local.start_secrets_app}/, the path reserved for the Jenkins start-up secrets. Rename the app."
    }
  }
}

resource "aws_iam_role_policy_attachment" "config_read" {
  role       = aws_iam_role.config_read.name
  policy_arn = aws_iam_policy.config_read.arn
}
