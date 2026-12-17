resource "aws_iam_role" "image_digest_read" {
  name = "${local.resource_stem}-image-digest-read"
  path = local.role_path

  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [local.jenkins_trust.image_digest_read]
  })
}

resource "aws_iam_policy" "image_digest_read" {
  name = aws_iam_role.image_digest_read.name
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
        Sid      = "ReadAppManifests"
        Effect   = "Allow"
        Action   = ["ecr:BatchGetImage"]
        Resource = local.app_repository_arns
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "image_digest_read" {
  role       = aws_iam_role.image_digest_read.name
  policy_arn = aws_iam_policy.image_digest_read.arn
}
