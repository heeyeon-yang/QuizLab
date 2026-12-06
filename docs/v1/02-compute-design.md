# 02. Compute

## Overview

The request path from the edge down to the application: ALB in front of an Auto Scaling Group of EC2 instances, all built from a single launch template.

## Launch template

quizlab-lt defines the config every instance in the ASG launches from — t3.micro, a fixed AMI, and a single security group that only allows traffic from the ALB. Using a launch template instead of hand-configuring instances means every instance in the fleet is identical, which matters once the ASG starts replacing unhealthy ones automatically. t3.micro is a Free Tier constraint, not a performance ceiling — the point here is to demonstrate correct infrastructure design, not to size for production load.

## Why the instances are in public subnets

There's no NAT Gateway in this VPC (see 01-networking-design.md), so private subnets have no outbound internet route. Running these instances in private subnets without a NAT path would have blocked outbound health checks and package updates — a real failure that showed up early while building this out. Traffic in is still tightly controlled through security group chaining rather than network isolation, so public subnet placement doesn't mean public exposure — only the ALB's security group can reach the instance's security group.

## Auto Scaling Group

quizlab-asg runs a desired capacity of 2, scaling between 2 and 4, spread across both AZs. This is what makes the ALB health checks below meaningful — if an instance fails a health check, the ASG terminates it and launches a replacement from the launch template without anyone stepping in. The two-AZ spread also covers a single-AZ outage.

## ALB and target group health

The ALB (quizlab-tg as its target group) is the only thing allowed to reach the EC2 security group directly — the second link in the chain from 01-networking-design.md. Its health checks are the signal the ASG acts on: ALB checks instance health, reports it back, and the ASG replaces anything that goes unhealthy. That loop — check, report, replace — is the actual self-healing story for this layer.
