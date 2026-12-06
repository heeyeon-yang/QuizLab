# 0002. SQS between upload and model call

**Status:** accepted

## Context
Quiz generation takes 10 to 60 seconds and depends on Bedrock, which throttles under bursts. Calling it from the S3 trigger would tie upload success to model availability.

## Decision
S3 event -> small trigger Lambda -> SQS -> worker Lambda (reserved concurrency 2) -> Bedrock.

- Visibility timeout is derived as 6x the worker timeout (AWS guidance), so it cannot drift out of sync.
- `ReportBatchItemFailures`: only failed messages return to the queue.
- After 3 receives a job moves to the DLQ, which alarms and can be redriven.
- The worker separates **permanent** failures (bad PDF, invalid output twice), which are written as a failed result and not retried, from everything else, which is retried and eventually lands in the DLQ.

## Consequences
- Bursts queue up instead of failing; the `queue-oldest-message-age` alarm shows when the backlog is too long.
- Reserved concurrency caps both Bedrock quota usage and cost.
