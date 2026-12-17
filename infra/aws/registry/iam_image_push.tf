resource "aws_iam_role" "image_push" {
  for_each = module.images.images

  name = "${var.name_prefix}-jenkins-${each.key}-image-push"
  path = local.role_path

  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [local.jenkins_trust["image_push_${each.key}"]]
  })

  lifecycle {
    precondition {
      condition     = each.value.account == data.aws_caller_identity.current.account_id && each.value.region == var.region
      error_message = "${each.value.file} names a registry outside account ${data.aws_caller_identity.current.account_id} in ${var.region}"
    }
  }
}

resource "aws_iam_policy" "image_push" {
  for_each = module.images.images

  name = aws_iam_role.image_push[each.key].name
  path = local.role_path

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "EcrLogin"
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
      },
      {
        Sid      = "PushImage"
        Effect   = "Allow"
        Action   = local.push_actions
        Resource = [local.repository_arns[each.value.repository]]
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "image_push" {
  for_each = module.images.images

  role       = aws_iam_role.image_push[each.key].name
  policy_arn = aws_iam_policy.image_push[each.key].arn
}
