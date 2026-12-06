# Upload -> S3 event -> trigger Lambda -> SQS -> worker Lambda -> Bedrock -> S3.
# SQS decouples the upload path from slow/flaky model calls and gives
# retries + a DLQ for free.

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  region     = data.aws_region.current.region
  # AWS guidance: queue visibility timeout >= 6x the consumer's timeout.
  visibility_timeout = var.worker_timeout * 6
}

# ---------------------------------------------------------------- SQS
resource "aws_sqs_queue" "dlq" {
  name                      = "${var.name}-quiz-jobs-dlq"
  message_retention_seconds = 1209600 # 14 days (max) to investigate failures
  sqs_managed_sse_enabled   = true
}

resource "aws_sqs_queue" "jobs" {
  name                       = "${var.name}-quiz-jobs"
  visibility_timeout_seconds = local.visibility_timeout
  message_retention_seconds  = 345600 # 4 days
  sqs_managed_sse_enabled    = true

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dlq.arn
    maxReceiveCount     = var.max_receive_count
  })
}

# Allow redriving DLQ messages back to the main queue from the console/CLI.
resource "aws_sqs_queue_redrive_allow_policy" "dlq" {
  queue_url = aws_sqs_queue.dlq.id
  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.jobs.arn]
  })
}

# ---------------------------------------------------------------- Packaging
data "archive_file" "trigger" {
  type        = "zip"
  source_dir  = var.trigger_source_dir
  output_path = "${path.root}/.build/trigger.zip"
  excludes    = ["tests", "__pycache__"]
}

data "archive_file" "worker" {
  type        = "zip"
  source_dir  = var.worker_source_dir
  output_path = "${path.root}/.build/worker.zip"
  excludes    = ["tests", "__pycache__", "requirements.txt"]
}

resource "aws_lambda_layer_version" "deps" {
  layer_name          = "${var.name}-worker-deps"
  filename            = var.worker_layer_zip
  source_code_hash    = filebase64sha256(var.worker_layer_zip)
  compatible_runtimes = [var.runtime]
}

# ---------------------------------------------------------------- Trigger Lambda
resource "aws_cloudwatch_log_group" "trigger" {
  name              = "/aws/lambda/${var.name}-quiz-trigger"
  retention_in_days = var.log_retention_days
}

resource "aws_iam_role" "trigger" {
  name               = "${var.name}-quiz-trigger"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "trigger" {
  statement {
    sid       = "EnqueueJobs"
    actions   = ["sqs:SendMessage"]
    resources = [aws_sqs_queue.jobs.arn, aws_sqs_queue.dlq.arn]
  }
  statement {
    sid       = "WriteOwnLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.trigger.arn}:*"]
  }
}

resource "aws_iam_role_policy" "trigger" {
  name   = "least-privilege"
  role   = aws_iam_role.trigger.id
  policy = data.aws_iam_policy_document.trigger.json
}

resource "aws_lambda_function" "trigger" {
  function_name    = "${var.name}-quiz-trigger"
  role             = aws_iam_role.trigger.arn
  handler          = "handler.handler"
  runtime          = var.runtime
  architectures    = ["arm64"]
  timeout          = 10
  memory_size      = 128
  filename         = data.archive_file.trigger.output_path
  source_code_hash = data.archive_file.trigger.output_base64sha256

  reserved_concurrent_executions = 10

  # S3 invokes this function asynchronously. If it still fails after Lambda's
  # built-in retries, the event goes to the DLQ instead of disappearing.
  dead_letter_config {
    target_arn = aws_sqs_queue.dlq.arn
  }

  environment {
    variables = {
      QUEUE_URL = aws_sqs_queue.jobs.id
      LOG_LEVEL = var.log_level
    }
  }

  tracing_config {
    mode = var.enable_xray ? "Active" : "PassThrough"
  }

  depends_on = [aws_cloudwatch_log_group.trigger]
}

resource "aws_lambda_permission" "s3_invoke_trigger" {
  statement_id   = "AllowS3Invoke"
  action         = "lambda:InvokeFunction"
  function_name  = aws_lambda_function.trigger.function_name
  principal      = "s3.amazonaws.com"
  source_arn     = var.uploads_bucket_arn
  source_account = local.account_id
}

resource "aws_s3_bucket_notification" "uploads" {
  bucket = var.uploads_bucket_name

  lambda_function {
    lambda_function_arn = aws_lambda_function.trigger.arn
    events              = ["s3:ObjectCreated:*"]
    filter_prefix       = var.upload_prefix
    filter_suffix       = ".pdf"
  }

  depends_on = [aws_lambda_permission.s3_invoke_trigger]
}

# ---------------------------------------------------------------- Worker Lambda
resource "aws_cloudwatch_log_group" "worker" {
  name              = "/aws/lambda/${var.name}-quiz-worker"
  retention_in_days = var.log_retention_days
}

resource "aws_iam_role" "worker" {
  name               = "${var.name}-quiz-worker"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

data "aws_iam_policy_document" "worker" {
  statement {
    sid       = "ReadUploads"
    actions   = ["s3:GetObject"]
    resources = ["${var.uploads_bucket_arn}/${var.upload_prefix}*"]
  }
  statement {
    sid       = "WriteQuizzes"
    actions   = ["s3:PutObject"]
    resources = ["${var.quizzes_bucket_arn}/*"]
  }
  statement {
    sid     = "InvokeModelViaInferenceProfile"
    actions = ["bedrock:InvokeModel"]
    resources = concat(
      ["arn:aws:bedrock:${local.region}:${local.account_id}:inference-profile/${var.bedrock_model_id}"],
      [for r in var.bedrock_model_regions : "arn:aws:bedrock:${r}::foundation-model/${var.bedrock_foundation_model}"]
    )
  }
  statement {
    sid       = "ConsumeJobs"
    actions   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"]
    resources = [aws_sqs_queue.jobs.arn]
  }
  statement {
    sid       = "WriteOwnLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.worker.arn}:*"]
  }
  statement {
    sid       = "PublishCustomMetrics"
    actions   = ["cloudwatch:PutMetricData"]
    resources = ["*"] # PutMetricData does not support resource-level permissions
    condition {
      test     = "StringEquals"
      variable = "cloudwatch:namespace"
      values   = [var.metrics_namespace]
    }
  }
}

resource "aws_iam_role_policy" "worker" {
  name   = "least-privilege"
  role   = aws_iam_role.worker.id
  policy = data.aws_iam_policy_document.worker.json
}

resource "aws_iam_role_policy_attachment" "worker_xray" {
  count      = var.enable_xray ? 1 : 0
  role       = aws_iam_role.worker.name
  policy_arn = "arn:aws:iam::aws:policy/AWSXRayDaemonWriteAccess"
}

resource "aws_iam_role_policy_attachment" "trigger_xray" {
  count      = var.enable_xray ? 1 : 0
  role       = aws_iam_role.trigger.name
  policy_arn = "arn:aws:iam::aws:policy/AWSXRayDaemonWriteAccess"
}

resource "aws_lambda_function" "worker" {
  function_name    = "${var.name}-quiz-worker"
  role             = aws_iam_role.worker.arn
  handler          = "handler.handler"
  runtime          = var.runtime
  architectures    = ["arm64"]
  timeout          = var.worker_timeout
  memory_size      = 512
  filename         = data.archive_file.worker.output_path
  source_code_hash = data.archive_file.worker.output_base64sha256
  layers           = [aws_lambda_layer_version.deps.arn]

  # Caps parallel Bedrock calls so a burst of uploads cannot exhaust the
  # account's model quota (and the bill). Excess work waits in SQS.
  reserved_concurrent_executions = var.worker_max_concurrency

  environment {
    variables = {
      RESULTS_BUCKET    = var.quizzes_bucket_name
      BEDROCK_MODEL_ID  = var.bedrock_model_id
      NUM_QUESTIONS     = tostring(var.num_questions)
      MAX_INPUT_CHARS   = tostring(var.max_input_chars)
      METRICS_NAMESPACE = var.metrics_namespace
      LOG_LEVEL         = var.log_level
    }
  }

  tracing_config {
    mode = var.enable_xray ? "Active" : "PassThrough"
  }

  depends_on = [aws_cloudwatch_log_group.worker]
}

resource "aws_lambda_event_source_mapping" "jobs" {
  event_source_arn        = aws_sqs_queue.jobs.arn
  function_name           = aws_lambda_function.worker.arn
  batch_size              = 1
  function_response_types = ["ReportBatchItemFailures"]

  scaling_config {
    maximum_concurrency = max(2, var.worker_max_concurrency)
  }
}
