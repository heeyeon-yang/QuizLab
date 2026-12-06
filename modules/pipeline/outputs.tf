output "queue_url" {
  value = aws_sqs_queue.jobs.id
}

output "queue_name" {
  value = aws_sqs_queue.jobs.name
}

output "queue_arn" {
  value = aws_sqs_queue.jobs.arn
}

output "dlq_name" {
  value = aws_sqs_queue.dlq.name
}

output "dlq_url" {
  value = aws_sqs_queue.dlq.id
}

output "trigger_function_name" {
  value = aws_lambda_function.trigger.function_name
}

output "worker_function_name" {
  value = aws_lambda_function.worker.function_name
}

output "metrics_namespace" {
  value = var.metrics_namespace
}
