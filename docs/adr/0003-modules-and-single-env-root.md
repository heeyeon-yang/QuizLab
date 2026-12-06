# 0003. Reusable modules composed by one root per environment

**Status:** accepted (replaces the original layer-per-folder layout)

## Context
The first version had one Terraform folder per layer, each with its own local state. Layers were glued together by copying IDs (VPC, subnets, ALB ARN suffix) into variable defaults. That made the stack impossible to rebuild in another account and broke silently whenever a resource was recreated.

## Decision
- `modules/<concern>` contain resources with inputs/outputs and no hard-coded IDs.
- `envs/<env>/main.tf` composes them and passes outputs to inputs.
- State lives in S3 with native lock files (Terraform 1.10+), created by `bootstrap/`.

## Consequences
- One `terraform apply` builds the whole environment from an empty account.
- A larger plan per change. At this size that is fine; if it grows, the natural split is network/data (rarely changes) vs. app/pipeline (changes often), connected by `terraform_remote_state` or SSM parameters.
