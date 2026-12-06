# 01. Networking

## Overview

quizlab-vpc is 10.0.0.0/16, split into 2 public and 2 private subnets across ap-southeast-2a and ap-southeast-2b. Everything internet-facing sits in the public subnets; RDS and ElastiCache sit in the private ones with no route out.

## Two AZs, not one

Splitting subnets across two AZs is what makes the ASG's resilience story actually mean something — if one AZ goes down, the app still has a healthy instance in the other. Two AZs is also the minimum RDS needs if Multi-AZ is turned on later, so the subnet layout doesn't need to change if that decision gets revisited.

## No NAT Gateway

There's no NAT Gateway anywhere in this VPC. The private subnets have no outbound internet route as a result — that's expected, not a gap. This is the decision the rest of the compute and pipeline layers had to work around: EC2 ended up in the public subnets (see 02-compute-design.md), and Lambda ended up running outside the VPC entirely rather than inside the private subnets (see 04-data-messaging-design.md).

## Security group chaining

Instead of relying on subnet placement for isolation, access is controlled by chaining security groups: internet → ALB → EC2 → RDS/ElastiCache. Each security group only accepts traffic from the previous one in the chain, not from a CIDR range.

- ALB security group — open on 80 and 443 to 0.0.0.0/0. This is the only security group in the whole setup that's open to the public internet.
- EC2 security group — only accepts port 80 from the ALB security group. Not reachable directly.
- RDS security group — only accepts port 3306 from the EC2 security group.
- ElastiCache security group — no inbound rules at all right now. There used to be a rule letting a Lambda security group reach Redis on port 6379, from an earlier plan to run Lambda inside the VPC. That plan didn't happen, so the rule and the security group it pointed to were both removed.

## S3 gateway endpoint

The only VPC endpoint in this setup is the S3 gateway endpoint, attached to both private route tables. It's a free endpoint, so there was no reason not to have it available for anything in the private subnets that needs S3 access without a NAT path — though as of now nothing in the private subnets actually calls it, since Lambda ended up running outside the VPC. It's kept in place rather than removed since it costs nothing and the private subnets would need it if that decision ever changes.
