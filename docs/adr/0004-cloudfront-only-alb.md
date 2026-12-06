# 0004. ALB only reachable through CloudFront

**Status:** accepted

## Context
The ALB was open to 0.0.0.0/0, so anyone could skip CloudFront (and any WAF on it) by hitting the ALB DNS name directly.

## Decision
Two layers:
1. The ALB security group allows only the AWS-managed prefix list `com.amazonaws.global.cloudfront.origin-facing`.
2. CloudFront adds a secret `X-Origin-Verify` header; the listener's default action is a fixed 403 and only requests carrying the header are forwarded. (1) alone is not enough because every CloudFront distribution, including someone else's, uses those IPs.

## Consequences
- The header secret travels over HTTP between CloudFront and the ALB, because there is no custom domain/ACM certificate on the ALB yet. Adding a domain and switching the origin to HTTPS closes this.
- Rotation: `terraform apply -replace=random_password.origin_verify` updates both sides in one apply.
