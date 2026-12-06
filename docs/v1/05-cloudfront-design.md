# 05. CloudFront

## Overview

CloudFront sits in front of the ALB for edge distribution and HTTPS termination. WAF is deliberately not attached most of the time — the plan is to connect it briefly at the end of this project to capture screenshots, then tear it down.

```
Client (HTTPS)
  -> CloudFront (Edge, PriceClass_100)
    -> ALB (HTTP, custom origin)
      -> EC2 ASG
```

## ALB as a custom origin, not S3

The frontend isn't a set of static assets — it's a dynamic app served from the EC2 ASG — so the origin is the ALB rather than an S3 bucket. CloudFront in front of S3 is the more familiar pattern; this project needed CloudFront in front of something that runs application logic per request instead. There's room to split the frontend out to S3+CloudFront later if it ever becomes a separate static build.

## HTTP between CloudFront and the origin

The ALB doesn't have an ACM certificate, so the CloudFront-to-ALB hop stays HTTP. Only the client-to-edge hop (viewer_protocol_policy = redirect-to-https) is encrypted, using CloudFront's default certificate. That origin hop is AWS backbone traffic, which is a common enough tradeoff in practice, but it's the first thing that would change before production — issue an ACM cert and switch to https-only.

## Caching disabled

The quiz-generation API is dynamic content, so caching is off at the distribution level, using the managed CachingDisabled policy. If static assets get added later, they'd get their own cache behavior (/static/*) with CachingOptimized instead.

## Price Class 100

Only North America and Europe edge locations are used, which cuts cost. Actual users are in Australia, so this isn't latency-optimal, but it follows the same cost-discipline logic as skipping the NAT Gateway — there's no real user base to optimize for yet. Production would mean moving to at least PriceClass_200.

## WAF isn't attached

WAF isn't Free Tier eligible, so it's a fixed cost (~$9/month: WebACL $5 + 3 managed rule groups at $1 each + 1 rate-based rule) regardless of account status. The design — 3 managed rule groups plus a rate-based rule — is done; it just isn't deployed most of the time. The plan is to apply it briefly, verify it, capture screenshots, and destroy it again.

## Why the WAF resource lives in us-east-1

A CLOUDFRONT-scope WAF WebACL has to have its resource metadata in us-east-1 — that's an AWS platform constraint, not something this design chose. Actual traffic handling and inference (ALB, EC2, Bedrock) all stay in ap-southeast-2 and the Australian cross-region profile. Only the WAF configuration metadata sits in us-east-1, so this isn't really an exception to the data residency approach elsewhere in the project — just a structural quirk of how CloudFront-scoped WAF works globally.

## Cost

| Item | Estimated cost | Note |
|---|---|---|
| CloudFront (PriceClass_100) | Free Tier covers 1TB/month | Effectively free at this traffic level |
| WAF (not attached) | $0 | Applied briefly at the end only |
| ALB (existing) | No change | |

## Future improvements

- Issue an ACM certificate and switch the origin hop to HTTPS
- Add a cache behavior once static assets exist
- Connect WAF and wire it into the CloudWatch dashboard
- Revisit price class once there's a real user base
