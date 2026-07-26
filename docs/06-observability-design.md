# 06. Observability

## Overview

CloudWatch alarms, an SNS topic, and a dashboard give alerting and at-a-glance visibility into the pipeline. The alarm set is scoped to signals that mean the quiz-generation pipeline is actually broken, not every metric CloudWatch happens to expose.

```
Resources (ALB / ASG / RDS / ElastiCache / Lambda / SQS)
  -> CloudWatch metrics
  -> CloudWatch alarms (threshold breach)
  -> SNS topic -> email subscription
  -> CloudWatch dashboard (manual inspection)
```

## What made the cut, and what didn't

Alarms cover the layers where a failure directly breaks a user-facing path: ALB 5xx rate and unhealthy host count, ASG CPU as a scaling signal, RDS CPU and free storage (the stateful layer with the highest blast radius), Lambda errors and throttles tracked separately for the trigger and worker functions (see 03-ai-pipeline-design.md for why they're split), and SQS DLQ message count as the final signal that a job got dropped.

ElastiCache CPU was considered and left out. A cache outage degrades performance but the app still functions; a Lambda error or a DLQ message means a quiz was never generated at all. Given a fixed alarm budget, degradation-tolerant metrics lost out to failure-indicating ones.

## IAM re-scoping

Done alongside the alarm work, since both were about tightening what's actually in use. The EC2 IAM role had AmazonS3FullAccess attached with no application code using it — removed. The trigger Lambda's role was scoped down to sqs:SendMessage only, with S3 read/write and Bedrock invoke permissions living on the worker Lambda's role instead, matching what each function actually does after the split.

## Dashboard

Alarms only fire on threshold breach — the dashboard is for reading the shape of normal operation. It shows ALB request count and 5xx, healthy vs unhealthy host count, ASG CPU, RDS CPU/free storage, ElastiCache CPU, Lambda errors/throttles (trigger vs worker side by side), and SQS queue depth alongside DLQ depth.

## Verification

Ran a full PDF upload through the pipeline to confirm the decoupled path behaves as designed: the upload triggers the trigger Lambda (a single SQS publish, sub-second), the worker Lambda picks the message up and does the actual work (PDF parse, Bedrock call, S3 write), and a quiz JSON lands in the output bucket. Queue depth returned to zero after processing and the DLQ stayed empty throughout — no retries, nothing dropped.

## Future improvements

- Revisit the ElastiCache CPU alarm once there's real traffic data to justify it
- Add Bedrock invocation latency/error rate to the dashboard (currently inferred indirectly from Lambda duration/errors)
- Automate the end-to-end check instead of running it manually
