# Data & AI Pipeline

This is the path a PDF actually takes once it's uploaded: S3 for storage, Lambda for orchestration and the Bedrock call, SQS to decouple the upload from the generation step, and RDS/ElastiCache underneath for application state and caching. Each piece here is small on its own, but the way they're wired together is the actual design.

## S3 Buckets

s3-buckets-list.png

Two buckets, quizlab-uploads and quizlab-quizzes, both in ap-southeast-2. Uploads and generated output are kept separate on purpose — the generator Lambda only needs write access to one and read access to the other, so splitting them keeps the IAM policy narrower than a single shared bucket would allow.

## Bucket Properties

s3-bucket-properties.png

quizlab-uploads has default encryption on (SSE-S3) and versioning off. Versioning was left disabled since uploaded PDFs are transient input, not something that needs a version history — once a quiz is generated the source file isn't referenced again, so keeping old versions around would just be extra storage for no benefit.

## Lifecycle Rule

s3-lifecycle-rules.png

expire-uploads applies to the entire bucket and deletes objects after a set number of days. Since uploads are only needed long enough for the Lambda pipeline to process them, there's no reason to keep them indefinitely — this rule is what keeps the uploads bucket from just growing forever.

## RDS

rds-configuration.png

quizlab-db is a db.t3.micro MySQL instance, single-AZ, storage encrypted with a KMS key. Multi-AZ was left off — it doubles the cost for a portfolio project that isn't serving real traffic, and that trade-off is consistent with the rest of the cost decisions in this build. Credentials are pulled from Secrets Manager rather than hardcoded anywhere in the app config.

## ElastiCache

elasticache-clusters.png

quizlab-cache is a single cache.t3.micro Redis node. Same reasoning as RDS — no replication group, no Multi-AZ, just enough to demonstrate a caching layer sitting between the app and the database without paying for capacity nothing is using yet.

## Lambda — Quiz Generator

lambda-trigger-config.png

quizlab-quiz-generator is triggered by S3 (object created events on the uploads bucket) and pushes a job onto SQS via the QUEUE_URL environment variable. This Lambda's only job is to pick up the upload event and hand it off — it doesn't call Bedrock itself, which is what makes the queue in the next step necessary.

## Lambda — Quiz Worker

lambda-worker-config.png

quizlab-quiz-worker is triggered by the SQS queue instead of directly by S3. It reads BEDROCK_MODEL_ID (the au.anthropic cross-region inference profile for Claude Haiku 4.5) and RESULTS_BUCKET from its environment variables, does the actual pypdf extraction plus Bedrock converse() call, and writes the resulting quiz JSON to quizlab-quizzes. Splitting generator and worker into two functions is what makes the queue meaningful — the upload event returns immediately, and the actual AI call can retry or back off independently without blocking S3.

## SQS Queues

sqs-queue-status.png

quizlab-quiz-jobs and its dead-letter queue quizlab-quiz-jobs-dlq, both standard queues. The DLQ catches jobs that fail processing repeatedly instead of letting them silently disappear or retry forever — this is also what the DLQ depth CloudWatch alarm is watching.

## Lambda Execution Log

e2e-cloudwatch-logs.png

A CloudWatch Logs entry for quizlab-quiz-generator showing a single invocation — init, start, and a completed REPORT line with duration and memory usage. This confirms the generator function runs and returns cleanly on an S3 trigger; it's not a full trace across both Lambdas, just the first hop in the pipeline.
