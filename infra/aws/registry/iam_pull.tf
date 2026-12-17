locals {
  pull_actions = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
}

resource "aws_iam_role" "node_pull" {
  name = "${var.name_prefix}-node-pull"
  path = local.role_path

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "RolesAnywhereCertificate"
        Effect    = "Allow"
        Principal = { Service = "rolesanywhere.amazonaws.com" }
        Action    = ["sts:AssumeRole", "sts:TagSession", "sts:SetSourceIdentity"]
        Condition = {
          ArnEquals    = { "aws:SourceArn" = local.trust_anchor_arn }
          StringEquals = { "aws:PrincipalTag/x509Subject/CN" = var.node_pull_certificate_names }
        }
      },
    ]
  })
}

resource "aws_iam_policy" "node_pull" {
  name = aws_iam_role.node_pull.name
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
        Sid      = "PullImages"
        Effect   = "Allow"
        Action   = local.pull_actions
        Resource = values(local.repository_arns)
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "node_pull" {
  role       = aws_iam_role.node_pull.name
  policy_arn = aws_iam_policy.node_pull.arn
}

resource "aws_rolesanywhere_profile" "node_pull" {
  name             = "${var.name_prefix}-node-pull"
  role_arns        = [aws_iam_role.node_pull.arn]
  duration_seconds = var.credential_duration_seconds
  enabled          = true
}

resource "aws_iam_role" "jenkins_pull" {
  name = "${var.name_prefix}-jenkins-pull"
  path = local.role_path

  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [local.jenkins_trust.pull]
  })
}

resource "aws_iam_policy" "jenkins_pull" {
  name = aws_iam_role.jenkins_pull.name
  path = local.role_path

  policy = aws_iam_policy.node_pull.policy
}

resource "aws_iam_role_policy_attachment" "jenkins_pull" {
  role       = aws_iam_role.jenkins_pull.name
  policy_arn = aws_iam_policy.jenkins_pull.arn
}
