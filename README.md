# QuizLab

QuizLab is an AI quiz generator - upload a PDF of your lecture notes and get back auto-generated practice questions. It's built on AWS (ap-southeast-2) with everything provisioned through Terraform.

## Why I built this

In university, I worked on a generative AI learning platform that won a startup award. At the time, my role was focused on UX research and product design. To build on that experience, I wanted to build the platform myself on real cloud infrastructure. QuizLab is my first cloud project, built to learn hands-on AWS deployment and infrastructure automation using IaC.

## Architecture
<p align="center">
  <img src="docs/quizlab_diagram.png" alt="QuizLab Architecture" width="80%">
</p>



Region is ap-southeast-2 (Sydney).

Everything is built with Terraform, one layer at a time: networking, then compute, then the AI pipeline, then data/messaging, then CDN, then observability.

## How it works

The web app runs on EC2 behind an ALB, fronted by CloudFront, and handles the file upload to S3. The S3 upload triggers a Lambda function, which drops a job onto an SQS queue instead of calling Bedrock directly — this keeps the upload request fast and gives retry/backoff for free if generation fails. A second Lambda picks jobs off the queue, pulls text out of the PDF with pypdf, and calls Bedrock to generate the quiz. Failed jobs go to a DLQ after 3 tries instead of getting lost silently.

Bedrock model is Claude Haiku 4.5, called through the au geographic cross-region inference profile (model ID: au.anthropic.claude-haiku-4-5-20251001-v1:0). There's no way to run Claude on Bedrock in Sydney as pure single-region on-demand right now, so this keeps inference traffic within Australia (Sydney/Melbourne) instead of routing overseas.

Generated quizzes land in a separate S3 bucket from the uploads — different lifecycle rules and access patterns, so splitting them keeps IAM scope narrower than one shared bucket would. RDS (MySQL) and ElastiCache (Redis) sit at the app layer, though see the note on Redis below.

## Infrastructure

Each part of the stack is its own Terraform directory with its own state — networking, then compute, then S3/Lambda for the AI pipeline, then messaging/database/cache, then CloudFront, then observability. Design docs and console screenshots for each layer are in docs/, organized the same way.

## Why some things are built the way they are

No NAT Gateway. This is the decision most of the rest of the architecture follows from — private subnets can't reach the internet, so both Lambda functions run outside the VPC rather than next to RDS/ElastiCache, and hit Bedrock, SQS, and Secrets Manager over their public endpoints instead. I looked at adding VPC interface endpoints for those and started wiring a security group for it, but backed out — nothing in the current design actually needs it, since Lambda can't sit in a private subnet without a NAT path anyway, so the endpoints would've gone unused. EC2, on the other hand, does still need to reach S3 for the upload path, so it goes through an S3 gateway endpoint attached to the private route table instead of a NAT Gateway — same effect, no hourly cost.

ElastiCache is up and configured but nothing currently talks to it — it was meant to cache generated quizzes but that isn't wired in yet. Its security group has zero inbound rules right now for that reason, not by mistake.

CloudFront is on the cheapest price class, RDS is single-AZ with minimal backups, and ElastiCache is a single node — all fine for a project like this, not something I'd ship to real users as-is.

WAF isn't attached most of the time. It costs a flat ~$9/month with no free tier, so the plan is to enable it briefly near the end of this project to capture screenshots for the docs, then tear it down.

CloudWatch logs are kept for 14 days instead of forever, and there's no budget alert configured yet.

Credentials — the DB password is generated with Terraform's random provider and stored in Secrets Manager, never hardcoded or committed.

## Stack

Terraform, AWS VPC/EC2/ASG/ALB, S3, Lambda, Amazon Bedrock, RDS (MySQL), ElastiCache (Redis), SQS, CloudFront, CloudWatch/SNS.
