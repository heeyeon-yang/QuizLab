output "uploads_bucket_name" {
  value = aws_s3_bucket.this["uploads"].bucket
}

output "uploads_bucket_arn" {
  value = aws_s3_bucket.this["uploads"].arn
}

output "quizzes_bucket_name" {
  value = aws_s3_bucket.this["quizzes"].bucket
}

output "quizzes_bucket_arn" {
  value = aws_s3_bucket.this["quizzes"].arn
}
