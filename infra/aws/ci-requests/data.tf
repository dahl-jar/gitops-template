data "aws_caller_identity" "current" {}

data "terraform_remote_state" "account" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "aws-account/terraform.tfstate"
    region = var.region
  }
}

locals {
  resource_stem    = "${var.name_prefix}-${var.region}-${var.stage}"
  deploy_prefix    = "${var.name_prefix}-deploy"
  role_path        = "/${var.name_prefix}/"
  trust_anchor_arn = data.terraform_remote_state.account.outputs.trust_anchor_arn
}

data "aws_kms_key" "ssm" {
  key_id = "alias/aws/ssm"
}

data "aws_iam_policy_document" "lambda_assume_role" {
  statement {
    sid     = "LambdaService"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}
