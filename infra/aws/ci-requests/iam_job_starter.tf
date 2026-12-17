locals {
  job_starter_common_name = "job-starter"
}

resource "aws_iam_role" "job_starter" {
  name = "${var.name_prefix}-job-starter"
  path = local.role_path
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "JobStarterCertificate"
        Effect    = "Allow"
        Principal = { Service = "rolesanywhere.amazonaws.com" }
        Action    = ["sts:AssumeRole", "sts:TagSession", "sts:SetSourceIdentity"]
        Condition = {
          ArnEquals    = { "aws:SourceArn" = local.trust_anchor_arn }
          StringEquals = { "aws:PrincipalTag/x509Subject/CN" = local.job_starter_common_name }
        }
      }
    ]
  })
}

resource "aws_iam_policy" "job_starter" {
  name = "${var.name_prefix}-job-starter"
  path = local.role_path
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "ReceiveDeployRequests", Effect = "Allow", Action = ["sqs:ReceiveMessage", "sqs:DeleteMessage"], Resource = aws_sqs_queue.requests.arn },
      { Sid = "ReadQueueUrl", Effect = "Allow", Action = ["ssm:GetParameter"], Resource = aws_ssm_parameter.queue_url.arn },
      { Sid = "ReadApprovalSender", Effect = "Allow", Action = ["ssm:GetParameter"], Resource = aws_ssm_parameter.approval_sender_id.arn },
      { Sid = "ReadReceiverSender", Effect = "Allow", Action = ["ssm:GetParameter"], Resource = aws_ssm_parameter.receiver_sender_id.arn }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "job_starter" {
  role       = aws_iam_role.job_starter.name
  policy_arn = aws_iam_policy.job_starter.arn
}

resource "aws_rolesanywhere_profile" "job_starter" {
  name             = "${var.name_prefix}-job-starter"
  role_arns        = [aws_iam_role.job_starter.arn]
  duration_seconds = var.credential_duration_seconds
  enabled          = true
}
