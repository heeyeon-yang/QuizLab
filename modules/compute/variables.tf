variable "name" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "vpc_cidr" {
  type = string
}

variable "public_subnet_ids" {
  type = list(string)
}

variable "private_subnet_ids" {
  type = list(string)
}

variable "app_port" {
  type    = number
  default = 80
}

variable "app_egress_ports_in_vpc" {
  description = "Ports the app may open to inside the VPC (e.g. 3306 MySQL, 6379 Redis)"
  type        = list(number)
  default     = []
}

variable "health_check_path" {
  type    = string
  default = "/healthz"
}

variable "origin_verify_header_name" {
  type    = string
  default = "X-Origin-Verify"
}

variable "origin_verify_secret" {
  description = "Shared secret CloudFront sends to the ALB"
  type        = string
  sensitive   = true
}

variable "instance_type" {
  type    = string
  default = "t4g.micro"
}

variable "architecture" {
  description = "arm64 or x86_64 (must match instance_type)"
  type        = string
  default     = "arm64"
}

variable "user_data" {
  type = string
}

variable "app_policy_json" {
  description = "Extra IAM policy for the app role (null = none)"
  type        = string
  default     = null
}

variable "min_size" {
  type    = number
  default = 2
}

variable "max_size" {
  type    = number
  default = 4
}

variable "desired_capacity" {
  type    = number
  default = 2
}

variable "cpu_target" {
  type    = number
  default = 60
}

variable "access_logs_bucket" {
  type    = string
  default = null
}

variable "deletion_protection" {
  type    = bool
  default = false
}
