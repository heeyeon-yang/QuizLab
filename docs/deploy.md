# Deploying QuizLab

Everything is Terraform. There are two roots:

| Root | State | Applied by | Purpose |
|---|---|---|---|
| `bootstrap/` | local (one-time) | an admin, once per account | Remote-state bucket, GitHub OIDC provider, CI plan/apply roles |
| `envs/dev/` | S3 (`quizlab/dev/terraform.tfstate`) | GitHub Actions (or locally) | The whole application stack, composed from `modules/` |

```
modules/
  network/        VPC, 2 public + 2 private subnets, S3 gateway endpoint, flow logs
  compute/        ALB (CloudFront-only), ASG + launch template (IMDSv2), app IAM role
  data/           RDS MySQL (RDS-managed secret), optional ElastiCache Redis
  storage/        uploads + quizzes buckets (TLS-only, encrypted, lifecycle)
  pipeline/       SQS + DLQ, trigger Lambda, worker Lambda, dependency layer
  cdn/            CloudFront + optional WAF
  observability/  SNS alerts, CloudWatch alarms + dashboard, AWS Budget
envs/dev/         wires the modules together for one environment
```

Adding `envs/prod/` is a copy of `envs/dev/` with different variables and a different state key; the modules do not change.

## First-time setup

```bash
# 0. Prereqs: Terraform >= 1.10, AWS CLI logged in as an admin, Python 3.12
# 1. Bootstrap (once per account)
cd bootstrap
terraform init && terraform apply
terraform output            # note state_bucket, plan_role_arn, apply_role_arn

# 2. Build the worker dependency layer
cd .. && ./scripts/build_layer.sh

# 3. Deploy the stack
cd envs/dev
cp backend.hcl.example backend.hcl            # fill in state_bucket
cp terraform.tfvars.example terraform.tfvars  # fill in alert_emails
terraform init -backend-config=backend.hcl
terraform plan -out=tfplan
terraform apply tfplan
```

After the first apply:

- Confirm the SNS subscription email, or alarms go nowhere.
- Activate `Project` as a cost allocation tag in Billing so the budget filter works (it can take 24 h to appear).
- In GitHub, create an environment named `production` with yourself as a required reviewer, and add repository variables `AWS_PLAN_ROLE_ARN`, `AWS_APPLY_ROLE_ARN`, `TF_STATE_BUCKET`, and `ALERT_EMAIL`.

## Cost toggles

All default to off. Set them in `terraform.tfvars`.

| Variable | Adds | Approx. cost (ap-southeast-2) |
|---|---|---|
| `enable_cache` | ElastiCache Redis t4g.micro | ~USD 15/month |
| `enable_waf` | WAF web ACL with 3 rules | ~USD 8/month + requests |
| `interface_endpoints = ["ssm","ssmmessages","ec2messages"]` | Session Manager into private instances | ~USD 0.01/h per endpoint per AZ |
| `db_multi_az` | RDS standby in a second AZ | doubles RDS cost |

## Tearing down

```bash
cd envs/dev && terraform destroy
```

`dev` sets `force_destroy` on buckets and turns off RDS deletion protection, so destroy is clean. `prod` would keep both on.

## Migrating from the old layer-per-folder layout

The old `infrastructure/<layer>/` folders each had their own local state and hard-coded IDs. The new stack creates its own VPC, so the simplest path is:

1. `terraform destroy` in each old folder, in reverse order (observability, cloudfront, worker, s3, messaging, cache, database, vpc-endpoints, ec2), then delete the hand-made VPC.
2. Apply the new stack as above.

Nothing in the old stack holds data worth keeping (uploads expire after 7 days, the DB was unused).
