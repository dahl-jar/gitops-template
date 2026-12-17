locals {
  repository_arns = {
    for name, repo in aws_ecr_repository.image : name => repo.arn
  }

  fixed_lifecycle_rules = [
    {
      rulePriority = 1
      description  = "Keep release images"
      selection = {
        tagStatus     = "tagged"
        tagPrefixList = ["v"]
        countType     = "imageCountMoreThan"
        countNumber   = var.release_images_kept
      }
      action = { type = "expire" }
    },
    {
      rulePriority = 2
      description  = "Keep the newest main images"
      selection = {
        tagStatus      = "tagged"
        tagPatternList = ["*.*.*-*"]
        countType      = "imageCountMoreThan"
        countNumber    = var.main_images_kept
      }
      action = { type = "expire" }
    },
    {
      rulePriority = 3
      description  = "Expire untagged images"
      selection = {
        tagStatus   = "untagged"
        countType   = "sinceImagePushed"
        countUnit   = "days"
        countNumber = var.untagged_expiry_days
      }
      action = { type = "expire" }
    },
  ]

  tag_kind_prefixes = concat(["sha-"], [for name in sort(keys(module.images.images)) : "${name}-v"])

  tag_kind_lifecycle_rules = [
    for index, prefix in local.tag_kind_prefixes : {
      rulePriority = length(local.fixed_lifecycle_rules) + index + 1
      description  = "Keep the newest ${prefix} images"
      selection = {
        tagStatus     = "tagged"
        tagPrefixList = [prefix]
        countType     = "imageCountMoreThan"
        countNumber   = var.tag_kind_images_kept
      }
      action = { type = "expire" }
    }
  ]

  lifecycle_policy = {
    rules = concat(local.fixed_lifecycle_rules, local.tag_kind_lifecycle_rules)
  }
}

resource "aws_ecr_repository" "image" {
  for_each = toset(local.repositories)

  name                 = each.value
  image_tag_mutability = "IMMUTABLE_WITH_EXCLUSION"

  image_tag_mutability_exclusion_filter {
    filter      = var.mutable_tag_filter
    filter_type = "WILDCARD"
  }

  encryption_configuration {
    encryption_type = "AES256"
  }
}

resource "aws_ecr_lifecycle_policy" "image" {
  for_each = aws_ecr_repository.image

  repository = each.value.name
  policy     = jsonencode(local.lifecycle_policy)
}
