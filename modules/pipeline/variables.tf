variable "name" {
  type = string
}

variable "uploads_bucket_name" {
  type = string
}

variable "uploads_bucket_arn" {
  type = string
}

variable "quizzes_bucket_name" {
  type = string
}

variable "quizzes_bucket_arn" {
  type = string
}

variable "upload_prefix" {
  description = "Only objects under this prefix trigger quiz generation"
  type        = string
  default     = "uploads/"
}

variable "trigger_source_dir" {
  description = "Path to the trigger Lambda source directory"
  type        = string
}

variable "worker_source_dir" {
  description = "Path to the worker Lambda source directory"
  type        = string
}

variable "worker_layer_zip" {
  description = "Path to the worker dependency layer zip (built by scripts/build_layer.sh)"
  type        = string
}

variable "runtime" {
  type    = string
  default = "python3.12"
}

variable "worker_timeout" {
  type    = number
  default = 90
}

variable "worker_max_concurrency" {
  description = "Reserved concurrency for the worker (protects Bedrock quota and cost)"
  type        = number
  default     = 2
}

variable "max_receive_count" {
  description = "Attempts before a job lands in the DLQ"
  type        = number
  default     = 3
}

variable "bedrock_model_id" {
  description = "Inference profile ID used by the worker"
  type        = string
  default     = "au.anthropic.claude-haiku-4-5-20251001-v1:0"
}

variable "bedrock_foundation_model" {
  description = "Underlying foundation model ID behind the inference profile"
  type        = string
  default     = "anthropic.claude-haiku-4-5-20251001-v1:0"
}

variable "bedrock_model_regions" {
  description = "Regions the inference profile may route to (IAM must allow each)"
  type        = list(string)
  default     = ["ap-southeast-2", "ap-southeast-4"]
}

variable "num_questions" {
  type    = number
  default = 5
}

variable "max_input_chars" {
  description = "PDF text is truncated to this many characters before calling the model"
  type        = number
  default     = 15000
}

variable "metrics_namespace" {
  type    = string
  default = "QuizLab"
}

variable "log_level" {
  type    = string
  default = "INFO"
}

variable "log_retention_days" {
  type    = number
  default = 14
}

variable "enable_xray" {
  type    = bool
  default = true
}
