variable "name" {
  type = string
}

variable "alb_dns_name" {
  type = string
}

variable "origin_verify_header_name" {
  type    = string
  default = "X-Origin-Verify"
}

variable "origin_verify_secret" {
  type      = string
  sensitive = true
}

variable "price_class" {
  type    = string
  default = "PriceClass_100"
}

variable "enable_waf" {
  type    = bool
  default = false
}

variable "waf_rate_limit" {
  description = "Requests per 5 minutes per IP before blocking"
  type        = number
  default     = 500
}
