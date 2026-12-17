locals {
  approval_forwarder_digest = trimspace(file("${path.module}/.build/approval_forwarder.sha256"))
  approval_forwarder_zip    = "${path.module}/.build/approval_forwarder-${local.approval_forwarder_digest}.zip"
  approval_forwarder_name   = "${local.deploy_prefix}-approval-forwarder"
  approved_decision_pattern = jsonencode(jsondecode(file("${path.module}/lambda/approved_decision_filter.json")))
}


resource "aws_cloudwatch_log_group" "approval_forwarder" {
  name              = "/aws/lambda/${local.approval_forwarder_name}"
  retention_in_days = var.approval_forwarder_log_days
}

resource "aws_iam_role" "approval_forwarder" {
  name               = local.approval_forwarder_name
  path               = local.role_path
  assume_role_policy = data.aws_iam_policy_document.lambda_assume_role.json
}

resource "aws_iam_policy" "approval_forwarder" {
  name = local.approval_forwarder_name
  path = local.role_path
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ReadDecisionStream"
        Effect   = "Allow"
        Action   = ["dynamodb:DescribeStream", "dynamodb:GetRecords", "dynamodb:GetShardIterator"]
        Resource = aws_dynamodb_table.decisions.stream_arn
      },
      { Sid = "ListStreams", Effect = "Allow", Action = ["dynamodb:ListStreams"], Resource = "*" },
      { Sid = "ReadRequests", Effect = "Allow", Action = ["dynamodb:GetItem"], Resource = aws_dynamodb_table.approvals.arn },
      { Sid = "ReadDecisions", Effect = "Allow", Action = ["dynamodb:GetItem"], Resource = aws_dynamodb_table.decisions.arn },
      {
        Sid      = "SendApprovedRequests"
        Effect   = "Allow"
        Action   = ["sqs:SendMessage"]
        Resource = [aws_sqs_queue.requests.arn, aws_sqs_queue.approval_failures.arn]
      },
      {
        Sid      = "WriteLogs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.approval_forwarder.arn}:*"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "approval_forwarder" {
  role       = aws_iam_role.approval_forwarder.name
  policy_arn = aws_iam_policy.approval_forwarder.arn
}

resource "aws_lambda_function" "approval_forwarder" {
  function_name    = local.approval_forwarder_name
  role             = aws_iam_role.approval_forwarder.arn
  runtime          = var.approval_forwarder_runtime
  architectures    = ["arm64"]
  handler          = "bootstrap"
  filename         = local.approval_forwarder_zip
  source_code_hash = filebase64sha256(local.approval_forwarder_zip)
  lifecycle {
    precondition {
      condition     = filesha256(local.approval_forwarder_zip) == local.approval_forwarder_digest
      error_message = "The Lambda ZIP does not match its package digest."
    }
  }
  memory_size = var.approval_forwarder_memory_mb
  timeout     = var.approval_forwarder_timeout

  environment {
    variables = {
      QUEUE_URL         = aws_sqs_queue.requests.url
      APPROVALS_TABLE   = aws_dynamodb_table.approvals.name
      DECISIONS_TABLE   = aws_dynamodb_table.decisions.name
      IMAGE_JOBS        = join(",", module.images.jobs)
      PASSTHROUGH_KINDS = "terraform,release"
      SITE_JOBS         = join(",", local.pages_jobs)
    }
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.approval_forwarder.name
  }

  depends_on = [aws_iam_role_policy_attachment.approval_forwarder]
}

resource "aws_lambda_event_source_mapping" "approval_forwarder" {
  event_source_arn              = aws_dynamodb_table.decisions.stream_arn
  function_name                 = aws_lambda_function.approval_forwarder.arn
  starting_position             = "TRIM_HORIZON"
  enabled                       = var.approval_forwarder_stream_enabled
  batch_size                    = var.approval_forwarder_stream_batch_size
  maximum_retry_attempts        = var.approval_forwarder_stream_retries
  maximum_record_age_in_seconds = var.approval_forwarder_stream_max_age

  destination_config {
    on_failure {
      destination_arn = aws_sqs_queue.approval_failures.arn
    }
  }

  filter_criteria {
    filter {
      pattern = local.approved_decision_pattern
    }
  }

  depends_on = [aws_iam_role_policy_attachment.approval_forwarder]
}
