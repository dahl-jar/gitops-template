locals {
  webhook_receiver_digest       = trimspace(file("${path.module}/.build/webhook_receiver.sha256"))
  webhook_receiver_zip          = "${path.module}/.build/webhook_receiver-${local.webhook_receiver_digest}.zip"
  webhook_receiver_name         = "${local.deploy_prefix}-webhook-receiver"
  webhook_flood_invocations     = 100
  webhook_error_threshold       = 0
  webhook_refusal_threshold     = 0
  webhook_metric_namespace      = "${local.deploy_prefix}/webhook-receiver"
  webhook_secret_parameter_name = "${local.parameter_path}/github-webhook-secret"
  webhook_secret_parameter_arn  = "arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter${local.webhook_secret_parameter_name}"
  ssm_service_host              = "ssm.${var.region}.amazonaws.com"
  webhook_url_count             = var.webhook_receiver_enabled ? 1 : 0
}


resource "aws_cloudwatch_log_group" "webhook_receiver" {
  name              = "/aws/lambda/${local.webhook_receiver_name}"
  retention_in_days = var.webhook_receiver_log_days
}

resource "aws_iam_role" "webhook_receiver" {
  name               = local.webhook_receiver_name
  path               = local.role_path
  assume_role_policy = data.aws_iam_policy_document.lambda_assume_role.json
}

resource "aws_iam_policy" "webhook_receiver" {
  name = local.webhook_receiver_name
  path = local.role_path
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Sid = "SendWebhookRequests", Effect = "Allow", Action = ["sqs:SendMessage"], Resource = aws_sqs_queue.requests.arn },
      { Sid = "ReadWebhookSecret", Effect = "Allow", Action = ["ssm:GetParameter"], Resource = local.webhook_secret_parameter_arn },
      {
        Sid      = "DecryptWebhookSecret"
        Effect   = "Allow"
        Action   = ["kms:Decrypt"]
        Resource = data.aws_kms_key.ssm.arn
        Condition = {
          StringEquals = {
            "kms:ViaService"                      = local.ssm_service_host
            "kms:EncryptionContext:PARAMETER_ARN" = local.webhook_secret_parameter_arn
          }
        }
      },
      {
        Sid      = "WriteLogs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "${aws_cloudwatch_log_group.webhook_receiver.arn}:*"
      }
    ]
  })
}

resource "aws_iam_role_policy_attachment" "webhook_receiver" {
  role       = aws_iam_role.webhook_receiver.name
  policy_arn = aws_iam_policy.webhook_receiver.arn
}

resource "aws_lambda_function" "webhook_receiver" {
  function_name    = local.webhook_receiver_name
  role             = aws_iam_role.webhook_receiver.arn
  runtime          = var.webhook_receiver_runtime
  architectures    = ["arm64"]
  handler          = "bootstrap"
  filename         = local.webhook_receiver_zip
  source_code_hash = filebase64sha256(local.webhook_receiver_zip)
  lifecycle {
    precondition {
      condition     = filesha256(local.webhook_receiver_zip) == local.webhook_receiver_digest
      error_message = "The Lambda ZIP does not match its package digest."
    }
  }
  memory_size                    = var.webhook_receiver_memory_mb
  timeout                        = var.webhook_receiver_timeout
  reserved_concurrent_executions = var.webhook_receiver_reserved_concurrent_executions

  environment {
    variables = {
      QUEUE_URL        = aws_sqs_queue.requests.url
      SECRET_PARAMETER = local.webhook_secret_parameter_name
      REPOSITORY_IDS   = join(",", sort(values(local.webhook_repositories)))
      METRIC_NAMESPACE = local.webhook_metric_namespace
    }
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.webhook_receiver.name
  }

  depends_on = [aws_iam_role_policy_attachment.webhook_receiver]
}

resource "aws_lambda_function_url" "webhook_receiver" {
  count              = local.webhook_url_count
  function_name      = aws_lambda_function.webhook_receiver.function_name
  authorization_type = "NONE"
  invoke_mode        = "BUFFERED"
}

resource "aws_lambda_permission" "webhook_receiver_url" {
  count                  = local.webhook_url_count
  function_name          = aws_lambda_function.webhook_receiver.function_name
  statement_id           = "FunctionUrlPublicInvoke"
  action                 = "lambda:InvokeFunctionUrl"
  principal              = "*"
  function_url_auth_type = "NONE"
}

resource "aws_lambda_permission" "webhook_receiver_invoke" {
  count                    = local.webhook_url_count
  function_name            = aws_lambda_function.webhook_receiver.function_name
  statement_id             = "FunctionUrlInvokeFunction"
  action                   = "lambda:InvokeFunction"
  principal                = "*"
  invoked_via_function_url = true
}

locals {
  webhook_alarms = {
    errors = {
      namespace  = "AWS/Lambda"
      metric     = "Errors"
      dimensions = { FunctionName = aws_lambda_function.webhook_receiver.function_name }
      threshold  = local.webhook_error_threshold
    }
    invocations = {
      namespace  = "AWS/Lambda"
      metric     = "Invocations"
      dimensions = { FunctionName = aws_lambda_function.webhook_receiver.function_name }
      threshold  = local.webhook_flood_invocations
    }
    throttles = {
      namespace  = "AWS/Lambda"
      metric     = "Throttles"
      dimensions = { FunctionName = aws_lambda_function.webhook_receiver.function_name }
      threshold  = local.webhook_error_threshold
    }
    bad-signatures = {
      namespace  = local.webhook_metric_namespace
      metric     = "Refusals"
      dimensions = { Status = "401" }
      threshold  = local.webhook_refusal_threshold
    }
    missing-secret = {
      namespace  = local.webhook_metric_namespace
      metric     = "Refusals"
      dimensions = { Status = "503" }
      threshold  = local.webhook_refusal_threshold
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "webhook_receiver" {
  for_each = local.webhook_alarms

  alarm_name          = "${local.webhook_receiver_name}-${each.key}"
  namespace           = each.value.namespace
  metric_name         = each.value.metric
  dimensions          = each.value.dimensions
  statistic           = "Sum"
  period              = local.alarm_period_seconds
  evaluation_periods  = local.alarm_evaluation_periods
  comparison_operator = "GreaterThanThreshold"
  threshold           = each.value.threshold
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_sns_topic.queue_alarms.arn]
}
