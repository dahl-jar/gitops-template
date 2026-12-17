locals {
  dev_deploy_decision_name = "${local.resource_stem}-dev-deploy-decision"
}

resource "aws_iam_role" "dev_deploy_decision" {
  name = local.dev_deploy_decision_name
  path = local.role_path
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [module.jenkins_trust.statements.dev_deploy_decision]
  })
}

resource "aws_iam_policy" "dev_deploy_decision" {
  name = local.dev_deploy_decision_name
  path = local.role_path
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "ReadDevRequests", Effect = "Allow", Action = ["dynamodb:GetItem"], Resource = [aws_dynamodb_table.approvals.arn], Condition = local.dev_key_condition },
      { Sid = "WriteDevDecisions", Effect = "Allow", Action = ["dynamodb:PutItem"], Resource = [aws_dynamodb_table.decisions.arn], Condition = local.dev_key_condition },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "dev_deploy_decision" {
  role       = aws_iam_role.dev_deploy_decision.name
  policy_arn = aws_iam_policy.dev_deploy_decision.arn
}
