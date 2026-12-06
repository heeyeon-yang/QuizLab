variable "project" {
  type    = string
  default = "quizlab"
}

variable "environment" {
  type    = string
  default = "dev"

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be dev, staging or prod."
  }
}

variable "region" {
  type    = string
  default = "ap-southeast-2"
}

variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "interface_endpoints" {
  description = "e.g. [\"ssm\", \"ssmmessages\", \"ec2messages\"] to allow Session Manager into private instances (adds hourly cost)"
  type        = list(string)
  default     = []
}

variable "instance_type" {
  type    = string
  default = "t4g.micro"
}

variable "asg_min_size" {
  type    = number
  default = 2
}

variable "asg_max_size" {
  type    = number
  default = 4
}

variable "asg_desired_capacity" {
  type    = number
  default = 2
}

variable "db_instance_class" {
  type    = string
  default = "db.t4g.micro"
}

variable "db_multi_az" {
  type    = bool
  default = false
}

variable "enable_cache" {
  type    = bool
  default = false
}

variable "enable_waf" {
  type    = bool
  default = false
}

variable "bedrock_model_id" {
  type    = string
  default = "au.anthropic.claude-haiku-4-5-20251001-v1:0"
}

variable "alert_emails" {
  description = "Who gets alarm and budget emails"
  type        = list(string)
}

variable "monthly_budget_usd" {
  type    = number
  default = 30
}
