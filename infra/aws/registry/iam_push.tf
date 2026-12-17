locals {
  push_actions = [
    "ecr:BatchCheckLayerAvailability",
    "ecr:InitiateLayerUpload",
    "ecr:UploadLayerPart",
    "ecr:CompleteLayerUpload",
    "ecr:PutImage",
    "ecr:BatchGetImage",
    "ecr:GetDownloadUrlForLayer",
    "ecr:DescribeImages",
  ]

  app_repository_arns = [for name in local.app_repositories : local.repository_arns[name]]
}

resource "aws_iam_role" "jenkins_push" {
  for_each = local.image_repositories

  name = "${var.name_prefix}-jenkins-${each.key}-push"
  path = local.role_path

  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [local.jenkins_trust["app_push_${each.key}"]]
  })
}

resource "aws_iam_policy" "jenkins_push" {
  for_each = local.image_repositories

  name = aws_iam_role.jenkins_push[each.key].name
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
        Sid      = "PushAppImages"
        Effect   = "Allow"
        Action   = local.push_actions
        Resource = [local.repository_arns[each.value]]
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "jenkins_push" {
  for_each = local.image_repositories

  role       = aws_iam_role.jenkins_push[each.key].name
  policy_arn = aws_iam_policy.jenkins_push[each.key].arn
}
