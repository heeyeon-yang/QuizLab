# Alarm reference

Every alarm emails the `quizlab-dev-alerts` SNS topic on ALARM and again on OK. Dashboard: `terraform -chdir=envs/dev output dashboard_url`.

| Alarm | What it means | First thing to check | Usual fix |
|---|---|---|---|
| `alb-5xx` | App returned >5 server errors in 5 min | Dashboard "ALB requests / 5xx"; app logs on the instances | Roll back the last deploy, or `aws autoscaling start-instance-refresh` if instances are wedged |
| `alb-p95-latency` | p95 response time >2 s for 10 min | ASG CPU and RDS CPU on the dashboard | Scale out (raise `asg_min_size`) or find the slow query in the RDS slow query log |
| `alb-unhealthy-hosts` | A target fails `/healthz` for 3 min | `aws elbv2 describe-target-health`; instance console output | ASG replaces it automatically. If it keeps happening, the launch template / user data is broken |
| `asg-cpu-high` | CPU >80% for 15 min despite target tracking at 60% | Is the ASG already at `max_size`? | Raise `asg_max_size` or the instance size |
| `rds-cpu-high` | DB CPU >80% for 15 min | Slow query log (CloudWatch Logs `/aws/rds/instance/quizlab-dev-db/slowquery`) | Add an index, or move up an instance class |
| `rds-free-storage-low` | <2 GB free | Storage autoscaling should already be growing it | Check `max_allocated_storage` |
| `trigger-errors` | Uploads are not becoming jobs | Trigger Lambda logs | Usually IAM or a bad deploy. Failed S3 events are in the DLQ, redrive after fixing |
| `worker-errors` | Worker crashed (not the same as a failed quiz) | Worker logs, filter `level = ERROR` | Fix and redeploy; jobs retry automatically |
| `queue-oldest-message-age` | A job has waited >10 min | Worker throttles / errors on the dashboard | See [dlq-redrive.md](dlq-redrive.md) table |
| `dlq-not-empty` | Jobs failed all retries | [dlq-redrive.md](dlq-redrive.md) | |
| `quiz-invalid-output` | Model output failed schema validation >2 times in 15 min | Worker logs `model output failed validation` | Prompt or model change regressed; pin the previous model ID |
