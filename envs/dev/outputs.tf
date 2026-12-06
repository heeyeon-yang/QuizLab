output "app_url" {
  value = "https://${module.cdn.domain_name}"
}

output "uploads_bucket" {
  value = module.storage.uploads_bucket_name
}

output "quizzes_bucket" {
  value = module.storage.quizzes_bucket_name
}

output "queue_url" {
  value = module.pipeline.queue_url
}

output "dlq_url" {
  value = module.pipeline.dlq_url
}

output "dashboard_url" {
  value = module.observability.dashboard_url
}
