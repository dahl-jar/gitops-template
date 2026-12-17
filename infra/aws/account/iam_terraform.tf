# change this: attach a read policy for the managed resources and the state bucket and grant the plan role s3:GetObject, s3:PutObject and s3:DeleteObject on the .tflock object for each of the 4 state keys
resource "aws_iam_role" "terraform_plan" {
  name = "${var.name_prefix}-terraform-plan"
  path = local.role_path
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [local.jenkins_trust.terraform_plan]
  })
}

# change this: attach the write policy for the managed resources and the state bucket
resource "aws_iam_role" "terraform_apply" {
  name = "${var.name_prefix}-terraform-apply"
  path = local.role_path
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [local.jenkins_trust.terraform_apply]
  })
}
