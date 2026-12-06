# Runbook: quiz jobs in the DLQ

**Alarm:** `quizlab-dev-dlq-not-empty`
**Meaning:** a quiz job failed 3 times in a row and was moved to `quizlab-dev-quiz-jobs-dlq`. The user is still waiting for a quiz that will not arrive on its own.

Permanent problems (unreadable PDF, scanned PDF, bad model output) do **not** go to the DLQ: the worker writes a `"status": "failed"` result for those. So a DLQ message almost always means something on our side is broken or throttled.

## 1. Find out why (5 min)

```bash
DLQ_URL=$(terraform -chdir=envs/dev output -raw dlq_url)

# Look at the stuck messages without removing them
aws sqs receive-message --queue-url "$DLQ_URL" --max-number-of-messages 10 \
  --visibility-timeout 0 --attribute-names All --query 'Messages[].Body'
```

Take a `job_id` from the output and search the worker logs:

```bash
aws logs start-query --log-group-name /aws/lambda/quizlab-dev-quiz-worker \
  --start-time $(date -d '-3 hours' +%s) --end-time $(date +%s) \
  --query-string 'fields @timestamp, message, error_code, error | filter job_id = "<JOB_ID>" | sort @timestamp'
```

Or open CloudWatch Logs Insights and run the same query.

## 2. Match the error

| `error_code` in logs | Likely cause | Fix |
|---|---|---|
| `ThrottlingException` | Bedrock quota hit by a burst of uploads | Lower `worker_max_concurrency`, or request a quota increase. Then redrive. |
| `AccessDeniedException` | IAM / model access changed, or model ID wrong | Check Bedrock model access in the console and the worker role policy. Fix via Terraform, then redrive. |
| `ValidationException` | Request rejected by Bedrock (e.g. input too long) | Lower `max_input_chars`, deploy, then redrive. |
| `ResourceNotFoundException` | Inference profile ID retired | Update `bedrock_model_id`, deploy, then redrive. |
| `Task timed out` (no error_code) | PDF too large / model slow | Raise `worker_timeout` (queue visibility follows automatically). |

## 3. Redrive once fixed

```bash
DLQ_ARN=$(aws sqs get-queue-attributes --queue-url "$DLQ_URL" --attribute-names QueueArn --query Attributes.QueueArn --output text)
aws sqs start-message-move-task --source-arn "$DLQ_ARN"
aws sqs list-message-move-tasks --source-arn "$DLQ_ARN"   # watch progress
```

Messages go back to the main queue. The worker is idempotent, so a job that already succeeded is skipped instead of paying for a second model call.

## 4. Close out

- Alarm returns to OK on its own once the DLQ is empty (you get an OK email).
- If the cause was new, add it to the table above.
