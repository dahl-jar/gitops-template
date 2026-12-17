locals {
  pin_update_attributes = ["request_id", "status", "status_at", "status_detail"]
  update_return_values  = ["NONE"]
  dev_request_name      = "${local.resource_stem}-dev-deploy-request"
  approval_read_name    = "${local.resource_stem}-approval-read"
}

resource "aws_iam_role" "approval_request" {
  name = "${local.deploy_prefix}-request"
  path = local.role_path
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [module.jenkins_trust.statements.request]
  })
}

resource "aws_iam_policy" "approval_request" {
  name = "${local.deploy_prefix}-request"
  path = local.role_path
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "PutRequests", Effect = "Allow", Action = ["dynamodb:PutItem"], Resource = aws_dynamodb_table.approvals.arn },
      {
        Sid       = "NoDevRequests"
        Effect    = "Deny"
        Action    = ["dynamodb:PutItem"]
        Resource  = aws_dynamodb_table.approvals.arn
        Condition = { "ForAllValues:StringLike" = { "dynamodb:LeadingKeys" = local.dev_request_keys } }
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "approval_request" {
  role       = aws_iam_role.approval_request.name
  policy_arn = aws_iam_policy.approval_request.arn
}

resource "aws_iam_role" "dev_approval_request" {
  name = local.dev_request_name
  path = local.role_path
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [module.jenkins_trust.statements.dev_request]
  })
}

resource "aws_iam_policy" "dev_approval_request" {
  name = local.dev_request_name
  path = local.role_path
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "PutDevRequests"
        Effect    = "Allow"
        Action    = ["dynamodb:PutItem"]
        Resource  = aws_dynamodb_table.approvals.arn
        Condition = local.dev_key_condition
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "dev_approval_request" {
  role       = aws_iam_role.dev_approval_request.name
  policy_arn = aws_iam_policy.dev_approval_request.arn
}

locals {
  dev_pin_name = "${local.resource_stem}-dev-deploy-pin"
  pin_statements = [
    { Sid = "ReadRequests", Effect = "Allow", Action = ["dynamodb:GetItem"], Resource = aws_dynamodb_table.approvals.arn },
    { Sid = "ReadDecisions", Effect = "Allow", Action = ["dynamodb:GetItem"], Resource = aws_dynamodb_table.decisions.arn },
    {
      Sid      = "RecordRunOutcome"
      Effect   = "Allow"
      Action   = ["dynamodb:UpdateItem"]
      Resource = aws_dynamodb_table.approvals.arn
      Condition = {
        "ForAllValues:StringEquals" = { "dynamodb:Attributes" = local.pin_update_attributes }
        StringEqualsIfExists        = { "dynamodb:ReturnValues" = local.update_return_values }
      }
    }
  ]
}

resource "aws_iam_role" "approval_pin" {
  name = "${local.deploy_prefix}-pin"
  path = local.role_path
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [module.jenkins_trust.statements.pin]
  })
}

resource "aws_iam_policy" "approval_pin" {
  name = "${local.deploy_prefix}-pin"
  path = local.role_path
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = local.pin_statements
  })
}

resource "aws_iam_role_policy_attachment" "approval_pin" {
  role       = aws_iam_role.approval_pin.name
  policy_arn = aws_iam_policy.approval_pin.arn
}

resource "aws_iam_role" "dev_approval_pin" {
  name = local.dev_pin_name
  path = local.role_path
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [module.jenkins_trust.statements.dev_pin]
  })
}

resource "aws_iam_policy" "dev_approval_pin" {
  name = local.dev_pin_name
  path = local.role_path
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      for statement in local.pin_statements : merge(statement, {
        Condition = merge(try(statement.Condition, {}), local.dev_key_condition)
      })
    ]
  })
}

resource "aws_iam_role_policy_attachment" "dev_approval_pin" {
  role       = aws_iam_role.dev_approval_pin.name
  policy_arn = aws_iam_policy.dev_approval_pin.arn
}

resource "aws_iam_role" "approval_read" {
  name = local.approval_read_name
  path = local.role_path
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [module.jenkins_trust.statements.approval_read]
  })
}

resource "aws_iam_policy" "approval_read" {
  name = local.approval_read_name
  path = local.role_path
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "ReadRequests", Effect = "Allow", Action = ["dynamodb:GetItem"], Resource = aws_dynamodb_table.approvals.arn },
      { Sid = "ReadDecisions", Effect = "Allow", Action = ["dynamodb:GetItem"], Resource = aws_dynamodb_table.decisions.arn }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "approval_read" {
  role       = aws_iam_role.approval_read.name
  policy_arn = aws_iam_policy.approval_read.arn
}
