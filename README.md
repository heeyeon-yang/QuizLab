# QuizLab

QuizLab is an AI quiz generator — upload a PDF of your lecture notes and get back auto-generated practice questions. It's built on AWS (ap-southeast-2) with everything provisioned through Terraform.

## Why I built this

Back in school I worked on a generative AI learning platform that won an award. That project was mostly about the UX side — designing how students could actually use generative AI to study. QuizLab is the same idea rebuilt on real cloud infrastructure this time.

## Architecture

```
[User] -> [CloudFront] -> [ALB] -> [EC2 ASG]

[S3 uploads] --(presigned URL)--
     |
     v (S3 event)
[Lambda: generator] -> [SQS: quiz-jobs] -> [Lambda: worker] -> [Bedrock: Claude Haiku 4.5, au.* profile]
                                                  |
                                        [RDS MySQL]   [ElastiCache Redis]
                                                  |
                                            [S3 quizzes]
```

Region is ap-southeast-2 (Sydney).

Everything is built with Terraform, one layer at a time: networking, then compute, then the AI pipeline, then data/messaging, then CDN, then observability.

## How it works

The web app runs on EC2 behind an ALB, fronted by CloudFront, and handles the file upload to S3. The S3 upload triggers a Lambda function, which drops a job onto an SQS queue instead of calling Bedrock directly — this keeps the upload request fast and gives retry/backoff for free if generation fails. A second Lambda picks jobs off the queue, pulls text out of the PDF with pypdf, and calls Bedrock to generate the quiz. Failed jobs go to a DLQ after 3 tries instead of getting lost silently.

Bedrock model is Claude Haiku 4.5, called through the au geographic cross-region inference profile (model ID: au.anthropic.claude-haiku-4-5-20251001-v1:0). There's no way to run Claude on Bedrock in Sydney as pure single-region on-demand right now, so this keeps inference traffic within Australia (Sydney/Melbourne) instead of routing overseas.

Generated quizzes land in a separate S3 bucket from the uploads — different lifecycle rules and access patterns, so splitting them keeps IAM scope narrower than one shared bucket would. RDS (MySQL) and ElastiCache (Redis) sit at the app layer, though see the note on Redis below.

## Infrastructure

Each part of the stack is its own Terraform directory with its own state — networking, then compute, then S3/Lambda for the AI pipeline, then messaging/database/cache, then CloudFront, then observability. Design docs and console screenshots for each layer are in docs/.

## Why some things are built the way they are

No NAT Gateway. This is the decision most of the rest of the architecture follows from — private subnets can't reach the internet, so both Lambda functions run outside the VPC rather than next to RDS/ElastiCache, and hit Bedrock, SQS, and Secrets Manager over their public endpoints instead. I looked at adding VPC interface endpoints for those and started wiring a security group for it, but backed out — nothing in the current design actually needs it, since Lambda can't sit in a private subnet without a NAT path anyway, so the endpoints would've gone unused.

ElastiCache is up and configured but nothing currently talks to it — it was meant to cache generated quizzes but that isn't wired in yet. Its security group has zero inbound rules right now for that reason, not by mistake.

CloudFront is on the cheapest price class, RDS is single-AZ with minimal backups, and ElastiCache is a single node — all fine for a project like this, not something I'd ship to real users as-is.

WAF isn't attached most of the time. It costs a flat ~$9/month with no free tier, so the plan is to enable it briefly near the end of this project to capture screenshots for the docs, then tear it down.

CloudWatch logs are kept for 14 days instead of forever, and there's no budget alert configured yet.

Credentials — the DB password is generated with Terraform's random provider and stored in Secrets Manager, never hardcoded or committed.

## Monitoring

13 CloudWatch alarms total — 11 custom alarms covering ALB errors/unhealthy hosts, ASG CPU, RDS CPU/storage, ElastiCache CPU, Lambda errors/throttles, and DLQ depth, plus 2 target-tracking alarms the ASG scaling policy generates automatically. All route to one SNS topic with an email subscription.

## Screenshots

docs/screenshots has console screenshots organized by layer if you want to see it running without spinning it up yourself.

## Stack

Terraform, AWS VPC/EC2/ASG/ALB, S3, Lambda, Amazon Bedrock, RDS (MySQL), ElastiCache (Redis), SQS, CloudFront, CloudWatch/SNS.

## Running this locally

You'll need Bedrock access to the Haiku 4.5 au inference profile enabled on your account, plus Terraform installed.

```
cd infrastructure/vpc && terraform init && terraform apply
cd ../vpc-endpoints && terraform init && terraform apply
cd ../ec2 && terraform init && terraform apply
cd ../s3 && terraform init && terraform apply
cd ../messaging && terraform init && terraform apply
cd ../worker && terraform init && terraform apply
cd ../database && terraform init && terraform apply
cd ../cache && terraform init && terraform apply
cd ../cloudfront && terraform init && terraform apply
cd ../observability && terraform init && terraform apply
```

messaging and database/cache don't depend on each other, but worker depends on messaging existing first.
