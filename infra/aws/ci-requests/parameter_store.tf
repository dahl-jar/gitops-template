locals {
  parameter_path = "/${var.name_prefix}/deploy"
}

resource "aws_ssm_parameter" "queue_url" {
  name  = "${local.parameter_path}/queue-url"
  type  = "String"
  tier  = "Standard"
  value = aws_sqs_queue.requests.url
}

resource "aws_ssm_parameter" "approval_sender_id" {
  name  = "${local.parameter_path}/approval-sender-id"
  type  = "String"
  tier  = "Standard"
  value = aws_iam_role.approval_forwarder.unique_id
}

resource "aws_ssm_parameter" "receiver_sender_id" {
  name  = "${local.parameter_path}/receiver-sender-id"
  type  = "String"
  tier  = "Standard"
  value = "${aws_iam_role.webhook_receiver.unique_id}:${aws_lambda_function.webhook_receiver.function_name}"
}
