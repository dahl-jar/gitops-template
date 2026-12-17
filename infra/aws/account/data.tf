data "aws_caller_identity" "current" {}

data "aws_kms_key" "ssm" {
  key_id = "alias/aws/ssm"
}

locals {
  account_id            = data.aws_caller_identity.current.account_id
  role_path             = "/${var.name_prefix}/"
  ssm_service_host      = "ssm.${var.region}.amazonaws.com"
  resource_stem         = "${var.name_prefix}-${var.region}-${var.stage}"
  config_parameters_arn = "arn:aws:ssm:${var.region}:${local.account_id}:parameter/${var.name_prefix}"
}
