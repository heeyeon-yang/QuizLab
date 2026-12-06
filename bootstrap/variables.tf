variable "region" {
  type    = string
  default = "ap-southeast-2"
}

variable "github_owner" {
  type    = string
  default = "heeyeon-yang"
}

variable "github_repo" {
  type    = string
  default = "QuizLab"
}

variable "apply_environment" {
  description = "GitHub environment (with required reviewers) allowed to assume the apply role"
  type        = string
  default     = "production"
}
