# QuizLab

QuizLab is an AI quiz generator: upload a PDF of your lecture notes and get back auto-generated multiple-choice practice questions. It runs on AWS (ap-southeast-2) and every resource is provisioned with Terraform and deployed through GitHub Actions.

[![CI](https://github.com/heeyeon-yang/QuizLab/actions/workflows/ci.yml/badge.svg)](https://github.com/heeyeon-yang/QuizLab/actions/workflows/ci.yml)

## Why I built this

In university, I worked on a generative AI learning platform that won a startup award. My role there was UX research and product design. To build on that experience, I wanted to build the platform myself on real cloud infrastructure. QuizLab started as my first cloud project and v2 is where I rebuilt it the way I would want to operate it: reproducible, observable, and safe to change.

## Architecture

```mermaid
flowchart LR
  user([User]) -->|HTTPS| cf[CloudFront<br/>+ optional WAF]
  cf -->|X-Origin-Verify header| alb[ALB<br/>CloudFront-only]
  subgraph VPC [VPC 10.0.0.0/16, 2 AZs, no NAT]
    alb --> asg[EC2 ASG<br/>private subnets, IMDSv2]
    asg --> rds[(RDS MySQL<br/>private)]
    asg -.optional.-> redis[(ElastiCache<br/>Redis)]
    asg --> s3gw[S3 gateway endpoint]
  end
  user -->|presigned PUT| up[(S3 uploads<br/>7-day expiry)]
  up -->|ObjectCreated *.pdf| trig[Trigger Lambda]
  trig --> q[[SQS quiz-jobs]]
  q -->|batch, partial failures| worker[Worker Lambda<br/>reserved concurrency 2]
  q -.after 3 tries.-> dlq[[DLQ]]
  worker -->|Converse + tool schema| br[Bedrock<br/>Claude Haiku 4.5]
  worker --> qz[(S3 quizzes<br/>versioned)]
  cw[CloudWatch alarms<br/>+ dashboard + EMF metrics] --> sns[SNS email]
  budget[AWS Budget] --> sns
```

1. The PDF is uploaded to `s3://<uploads-bucket>/uploads/`. The web tier is designed to hand the browser a presigned URL so large files never pass through it; until that app lands, the EC2 tier serves a placeholder page and uploads are done with `aws s3 cp`.
2. The S3 event invokes a small trigger Lambda that turns it into a job on SQS. The upload path never waits on the model.
3. The worker Lambda extracts the text with pypdf and calls Bedrock (Claude Haiku 4.5 through the `au.` cross-region inference profile, so inference stays in Sydney/Melbourne). The model is forced to answer through a tool with a JSON schema, and the result is validated before it is saved.
4. The quiz lands in a separate, versioned bucket.

## Results

Measured on the deployed v1 stack (end-to-end test, one lecture PDF):

| Metric | Value |
|---|---|
| Trigger Lambda (S3 event -> job on SQS) | 267 ms |
| Worker Lambda (PDF -> Bedrock -> quiz in S3) | 9.7 s |
| Output | 5 questions |
| Main queue / DLQ after the run | 0 / 0 |

Console evidence (VPC, security groups, ALB health, Lambda config, CloudWatch logs, alarms, dashboard, cost) is in [docs/v1/screenshots](docs/v1/screenshots).

**v2 status:** the v2 changes below are validated in CI (`terraform validate`, tflint, checkov with 0 failed checks, 25 unit tests) but have not been redeployed yet. The numbers above are from v1.

## What makes it production-like

| Area | What is in place |
|---|---|
| **IaC** | 7 reusable Terraform modules composed by `envs/dev`; VPC in code; zero hard-coded IDs; S3 remote state with native locking; one `apply` rebuilds the stack in an empty account |
| **CI/CD** | PRs run ruff + pytest, `terraform fmt/validate`, tflint, and a checkov scan, then post a `terraform plan` on the PR. Merges to `main` plan again and apply that exact plan only after a manual approval on the `production` environment. AWS access is GitHub OIDC with short-lived credentials, no stored keys |
| **Reliability** | SQS decoupling with DLQ + redrive policy, partial batch responses, idempotent worker (redelivery does not pay for a second model call), permanent vs. retryable failure handling, ASG across 2 AZs with ELB health checks and rolling instance refresh |
| **Security** | ALB reachable only through CloudFront (prefix list + secret header), IMDSv2 only, encrypted EBS/RDS/S3/SQS, TLS-only bucket policies, RDS-managed rotating secret, default SG stripped, per-function IAM scoped to its own queue, bucket prefix, log group and model ARN, CORS limited to the app origin, optional WAF with managed rules and rate limiting |
| **Observability** | 10 CloudWatch alarms (the free-tier limit), chosen by "are users affected or is work being lost?", with OK notifications, a dashboard driven by module outputs, custom business metrics via Embedded Metric Format (quizzes generated, validation failures, tokens, latency), structured JSON logs, X-Ray tracing, VPC flow logs for rejected traffic |
| **Operations** | [Alarm reference](docs/runbooks/alarms.md), [DLQ runbook](docs/runbooks/dlq-redrive.md), [architecture decision records](docs/adr/) |
| **Cost** | Monthly AWS Budget with actual and forecast alerts, no NAT Gateway, Graviton (t4g / arm64 Lambda), every paid extra (Redis, WAF, interface endpoints, Multi-AZ) behind a variable that defaults to off |

## Repository layout

```
app/
  trigger/        S3 event -> SQS job (Python, tested with moto)
  worker/         SQS job -> Bedrock -> validated quiz JSON
bootstrap/        one-time: state bucket + GitHub OIDC roles
modules/          network, compute, data, storage, pipeline, cdn, observability
envs/dev/         composes the modules for the dev environment
docs/
  deploy.md       how to deploy, cost toggles, teardown
  runbooks/       what to do when an alarm fires
  adr/            why things are built the way they are
.github/workflows CI and gated deploy
```

## Running it

See [docs/deploy.md](docs/deploy.md). Short version:

```bash
(cd bootstrap && terraform init && terraform apply)     # once per account
./scripts/build_layer.sh
cd envs/dev && terraform init -backend-config=backend.hcl && terraform apply
```

Local checks, the same ones CI runs:

```bash
pip install -r requirements-dev.txt
ruff check app && pytest app
terraform fmt -recursive -check
checkov -d . --config-file .checkov.yaml
```

## Cost

Approximate, always-on dev environment in ap-southeast-2 with the defaults. Check the AWS Pricing Calculator before relying on it.

| Item | ~USD/month |
|---|---|
| ALB | 20 |
| 2x EC2 t4g.micro | 15 |
| RDS db.t4g.micro single-AZ + 20 GB gp3 | 20 |
| CloudFront, S3, SQS, Lambda, CloudWatch at portfolio traffic | < 5 |
| Bedrock Claude Haiku 4.5 | about 1 to 2 cents per quiz |
| **Total** | **about 60**, covered by the default USD 70 budget alert |

`terraform destroy` removes everything in dev, including non-empty buckets.

## Troubleshooting log

Problems hit while building and operating it, and what changed because of them.

| Problem | Cause | Fix |
|---|---|---|
| Quiz requests disappeared with no trace | One Lambda parsed the PDF, called Bedrock and saved the result; a timeout lost the request | Split into a trigger Lambda (enqueue only, 512 MB/60 s -> 128 MB/10 s) and a worker behind SQS with a DLQ after 3 attempts |
| `InvalidGroup.Duplicate` on apply | The RDS security group had already been created from the compute layer | Imported it into state instead of renaming; `ignore_changes` on the immutable description |
| Subnet mapping error | Public and private subnet IDs were mapped the wrong way round | Fixed the mapping; v2 removes hand-copied IDs entirely (VPC is in code) |
| EC2 role had `AmazonS3FullAccess` | Leftover from early testing | Removed; S3 and Bedrock access moved to the worker Lambda's scoped role |
| Bedrock calls started failing | Claude 3 Haiku was deprecated | Moved to Claude Haiku 4.5 via the `au.` inference profile (keeps inference in Australia) |
| PDFs with spaces or Korean in the name never produced a quiz (v2 review) | S3 event keys are URL-encoded and were used raw | `unquote_plus` on the key, covered by a unit test |
| Only one of several uploads processed (v2 review) | Trigger read `Records[0]` only | Loop over every record |
| Model output was never checked (v2 review) | The prompt asked for "JSON only" and the raw text was saved as-is | Forced tool-schema output + validation, one retry, then a failed result |
| Alarms and dashboard would point at nothing after a rebuild (v2 review) | ALB/target group ARN suffixes were hard-coded | Dimensions now come from module outputs |

## Known gaps

These are deliberate for a single-developer sandbox, and each one is the next step if this went to real users:

- **No custom domain.** CloudFront uses its default certificate and talks HTTP to the ALB. A Route 53 domain with ACM certificates on both would make origin traffic HTTPS end to end ([ADR 0004](docs/adr/0004-cloudfront-only-alb.md)).
- **Single-AZ data tier.** RDS Multi-AZ and a Redis replica are one variable each, off for cost.
- **One environment.** `envs/prod` would be a copy of `envs/dev` with different variables and a separate state key, ideally in a separate AWS account.
- **AWS-managed encryption keys** rather than customer-managed KMS keys.
- Accepted checkov findings are listed with reasons in [.checkov.yaml](.checkov.yaml).

## History

v1 (the original version of this repo) built each layer in its own Terraform folder with local state and IDs copied between folders, and the Lambdas had no tests. v2 restructured it into modules with remote state, added CI/CD, fixed pipeline bugs (URL-encoded S3 keys, only the first event record processed, unvalidated model output), and added the security, monitoring and runbook work above. The original diagram is kept at [docs/v1/quizlab_diagram.png](docs/v1/quizlab_diagram.png).

## Stack

Terraform, GitHub Actions (OIDC), AWS VPC / EC2 / ASG / ALB / CloudFront / WAF, S3, Lambda (Python 3.12, arm64), SQS, Amazon Bedrock, RDS MySQL, ElastiCache Redis, CloudWatch / SNS / X-Ray, AWS Budgets, pytest + moto, ruff, tflint, checkov.
