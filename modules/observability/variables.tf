variable "name" {
  type = string
}

variable "project_tag" {
  description = "Value of the Project tag (must be activated as a cost allocation tag for the budget filter)"
  type        = string
}

variable "alert_emails" {
  type = list(string)
}

variable "monthly_budget_usd" {
  description = "0 disables the budget"
  type        = number
  default     = 70
}

variable "alb_arn_suffix" {
  type = string
}

variable "target_group_arn_suffix" {
  type = string
}

variable "asg_name" {
  type = string
}

variable "db_instance_id" {
  type = string
}

variable "trigger_function_name" {
  type = string
}

variable "worker_function_name" {
  type = string
}

variable "queue_name" {
  type = string
}

variable "dlq_name" {
  type = string
}

variable "metrics_namespace" {
  type = string
}
