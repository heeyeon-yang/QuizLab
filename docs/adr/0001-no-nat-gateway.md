# 0001. No NAT Gateway

**Status:** accepted

## Context
A NAT Gateway in ap-southeast-2 costs about USD 0.059/hour plus data processing, roughly USD 45/month per AZ before any traffic. For a two-AZ setup that is more than the rest of the stack combined.

## Decision
No NAT. Private subnets get:
- an S3 **gateway** endpoint (free), which also serves the Amazon Linux package repos, so `dnf install` works;
- optional **interface** endpoints (`interface_endpoints` variable) for SSM when shell access is needed.

Both Lambdas run outside the VPC because they only call public AWS APIs (S3, SQS, Bedrock).

## Consequences
- Instances cannot reach arbitrary internet hosts (e.g. PyPI). App dependencies have to be baked into the artifact, not installed at boot.
- If a future feature needs a Lambda to talk to RDS, it has to go into the VPC and needs interface endpoints for every AWS API it uses, or a NAT.
