variable "name" {
  type = string
}

variable "upload_expiration_days" {
  description = "Raw PDFs are deleted after this many days"
  type        = number
  default     = 7
}

variable "cors_allowed_origins" {
  description = "Origins allowed to PUT to the uploads bucket via presigned URL (e.g. the CloudFront domain). Empty = no CORS rule."
  type        = list(string)
  default     = []
}

variable "force_destroy" {
  description = "Allow terraform destroy to delete non-empty buckets (dev only)"
  type        = bool
  default     = false
}
