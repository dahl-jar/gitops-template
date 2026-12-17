locals {
  ecr_image_pattern = "^([0-9]+)\\.dkr\\.ecr\\.([a-z0-9-]+)\\.amazonaws\\.com/(.+)$"

  files = {
    for file in sort(fileset(var.images_path, "*.yaml")) :
    file => yamldecode(file("${var.images_path}/${file}"))
  }

  images = {
    for file, image in local.files : image.name => {
      file       = file
      account    = regex(local.ecr_image_pattern, image.image)[0]
      region     = regex(local.ecr_image_pattern, image.image)[1]
      repository = regex(local.ecr_image_pattern, image.image)[2]
      job        = image.job
    }
  }
}

variable "images_path" {
  type        = string
  description = "Folder with one <name>.yaml per image Jenkins builds."
}

output "images" {
  value = local.images
}

output "repositories" {
  value = sort([for image in values(local.images) : image.repository])
}

output "jobs" {
  value = sort([for image in values(local.images) : image.job])
}
