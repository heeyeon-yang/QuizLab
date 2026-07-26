# 04. Data & Messaging — RDS, ElastiCache, SQS

## Overview

RDS and ElastiCache hold application state; SQS sits between the two Lambda functions from 03-ai-pipeline-design.md as a buffer. Both RDS and ElastiCache are private with no public access.

## Lambda ended up outside the VPC

The original plan had Lambda joining the VPC's private subnets to reach RDS and ElastiCache directly, with VPC interface endpoints (Bedrock Runtime, SQS, Secrets Manager) restoring the access a NAT Gateway would normally provide. That plan changed: neither Lambda function actually needs to reach RDS or ElastiCache directly, and putting Lambda in the VPC without a NAT Gateway would have cut off its access to everything else. So Lambda stayed outside the VPC, calling Bedrock, SQS, and Secrets Manager over their public endpoints instead.

Once that was settled, the interface endpoints that had been provisioned for Lambda's benefit were just sitting unused, so they were removed. The S3 gateway endpoint was kept, since it's a free endpoint and still useful for anything in the private subnets going forward (see 01-networking-design.md). Moving Lambda into the VPC instead would have reintroduced the NAT Gateway cost this whole design was built to avoid, so the endpoints were the thing that got removed, not the architecture.

## Reusing an existing security group instead of duplicating one

Applying this layer initially failed with InvalidGroup.Duplicate — quizlab-rds-sg already existed from the compute layer, created in anticipation of EC2 needing direct RDS access, with the description "Allow MySQL access from EC2 only."

Rather than renaming the new resource, the existing security group was imported into Terraform state and extended: the description in the Terraform resource had to match the existing AWS value exactly (with lifecycle.ignore_changes on description, since descriptions are immutable after creation and any mismatch forces a destroy-and-recreate), and the existing EC2-to-RDS rule was left unmanaged so a separate rule resource could add the new path without disturbing it. End result — RDS is reachable from EC2 (an admin path, e.g. via SSM Session Manager) and from whatever needs the application runtime path, and nothing else.

## RDS sizing

db.t3.micro, single-AZ, gp3 storage, encrypted at rest. db.t3.micro is Free Tier eligible for the first 12 months. Multi-AZ isn't enabled — it roughly doubles the cost for automatic failover, which isn't justified without real production traffic. This is a deliberate scope-down, not an oversight, and it's the first thing that would change before this handled real users. skip_final_snapshot and deletion_protection are both off so the resource can be torn down cleanly between iterations during development.

## ElastiCache sizing

cache.t3.micro, single node, no replication group. Same reasoning as the RDS Multi-AZ decision — no failover, an explicit and known gap rather than something missed. It's also not currently wired into the application (see the root README), so this is infrastructure ahead of the code that uses it.

## Credentials

The DB password is generated with Terraform's random provider and stored in Secrets Manager rather than hardcoded into a .tf file or passed as a plain variable. Terraform state still holds it in plaintext, which is why state files are never committed — ideally this moves to an encrypted remote backend at some point.

## SQS as a buffer between upload and generation

A standard queue (quizlab-quiz-jobs) sits between the two Lambdas from 03-ai-pipeline-design.md, with a dead-letter queue after 3 failed receives. This keeps the fast, user-facing part of the flow separate from the slower, less predictable part (Bedrock inference), and gives failed jobs somewhere to land instead of retrying forever or silently disappearing. The visibility timeout is set to comfortably exceed the expected worker execution time, to avoid duplicate processing from premature redelivery.

## Cost summary (approximate, ap-southeast-2, monthly)

| Resource | Estimated cost |
|---|---|
| RDS db.t3.micro, single-AZ, 20GB gp3 | Free tier for 12 months, ~$15-20/mo after |
| ElastiCache cache.t3.micro | ~$12-15/mo |
| SQS, standard queue, low volume | Effectively free |
| Secrets Manager, 1 secret | ~$0.40/mo |
| S3 gateway endpoint | Free |
| NAT Gateway avoided | ~$45+/mo saved |

## Future improvements

- Move Terraform state to a remote backend (S3 + DynamoDB lock table) with encryption — local state currently holds the DB password in plaintext
- Multi-AZ RDS and a Redis replication group, gated behind an environment variable rather than a hard no
- IAM database authentication for RDS, to remove the long-lived password entirely
- Wire ElastiCache into the application so it's actually doing something
