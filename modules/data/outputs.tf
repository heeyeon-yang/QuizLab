output "db_endpoint" {
  value = aws_db_instance.this.address
}

output "db_name" {
  value = aws_db_instance.this.db_name
}

output "db_instance_id" {
  value = aws_db_instance.this.identifier
}

output "db_secret_arn" {
  description = "Secrets Manager secret holding the master credentials (managed by RDS)"
  value       = aws_db_instance.this.master_user_secret[0].secret_arn
}

output "cache_endpoint" {
  value = var.enable_cache ? aws_elasticache_replication_group.this[0].primary_endpoint_address : null
}

output "cache_id" {
  value = var.enable_cache ? aws_elasticache_replication_group.this[0].id : null
}
