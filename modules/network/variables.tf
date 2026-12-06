variable "name" {
  description = "Name prefix for all resources"
  type        = string
}

variable "region" {
  description = "AWS region (used for endpoint service names)"
  type        = string
}

variable "vpc_cidr" {
  description = "VPC CIDR block"
  type        = string
  default     = "10.0.0.0/16"
}

variable "az_count" {
  description = "Number of AZs to spread subnets over"
  type        = number
  default     = 2

  validation {
    condition     = var.az_count >= 2
    error_message = "At least two AZs are required for ALB and RDS subnet groups."
  }
}

variable "interface_endpoints" {
  description = "Interface endpoint services to create, e.g. [\"ssm\", \"ssmmessages\", \"ec2messages\"]. Empty = none (no hourly cost)."
  type        = list(string)
  default     = []
}

variable "enable_flow_logs" {
  description = "Send rejected-traffic VPC flow logs to CloudWatch"
  type        = bool
  default     = true
}

variable "log_retention_days" {
  type    = number
  default = 14
}
