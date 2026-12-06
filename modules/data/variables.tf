variable "name" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "private_subnet_ids" {
  type = list(string)
}

variable "app_security_group_id" {
  description = "Security group of the app instances allowed to reach the DB/cache"
  type        = string
}

variable "db_name" {
  type    = string
  default = "quizlab"
}

variable "db_username" {
  type    = string
  default = "quizlab_admin"
}

variable "engine_version" {
  type    = string
  default = "8.0"
}

variable "instance_class" {
  type    = string
  default = "db.t4g.micro"
}

variable "allocated_storage" {
  type    = number
  default = 20
}

variable "multi_az" {
  type    = bool
  default = false
}

variable "backup_retention_days" {
  type    = number
  default = 7
}

variable "performance_insights" {
  type    = bool
  default = false
}

variable "deletion_protection" {
  description = "true for anything that holds real data; false lets dev be torn down"
  type        = bool
  default     = true
}

variable "enable_cache" {
  type    = bool
  default = false
}

variable "cache_node_type" {
  type    = string
  default = "cache.t4g.micro"
}
