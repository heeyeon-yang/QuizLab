# 03. AI Pipeline — S3, Lambda, Bedrock

## Overview

This is the part that turns an uploaded PDF into a quiz: two S3 buckets, two Lambda functions, and a Bedrock call in between. It went through one significant refactor after the first version turned out to be fragile — the decoupling into two Lambdas below is a result of that.

## Model selection

Claude Haiku 4.5, accessed through the au.* geographic cross-region inference profile, is the only model currently available on-demand in ap-southeast-2 without routing inference traffic outside Australia. This replaced an earlier choice of Claude 3 Haiku, which Bedrock later retired. No Bedrock model supports pure single-region on-demand inference in Sydney right now — the au.* profile keeps traffic within Sydney and Melbourne, which was close enough to the original goal to still be reasonable. Newer or more capable models weren't an option, since they'd route requests outside Australia entirely.

## Two S3 buckets instead of one

quizlab-uploads holds the raw PDFs students submit; quizlab-quizzes holds the generated question sets. They're separate on purpose:

- Different lifecycle rules — uploads expire after a set number of days, generated quizzes don't
- Different access patterns — uploads are write-once-read-once, quizzes get read repeatedly
- Different IAM scope — each Lambda only ever needs to write to one bucket and read from the other, never both directions on either one

A single bucket with prefixes would have worked too, but splitting them made the IAM policies and lifecycle rules simpler to reason about on their own.

## Presigned URLs instead of proxying uploads

Students upload directly to S3 with a presigned URL rather than sending the file through Lambda or the ALB. This keeps large PDF uploads off the application tier entirely and avoids Lambda's payload size limits.

## Splitting into a trigger Lambda and a worker Lambda

The original version ran PDF parsing, the Bedrock call, and the S3 write all inside a single Lambda triggered directly by the S3 upload event. A timeout anywhere in that chain silently dropped the request, with nothing left to show it had failed.

It's now split in two: quizlab-quiz-generator only reacts to the S3 event and publishes a single message to SQS — that's it. quizlab-quiz-worker consumes that queue and does the actual work: pypdf extraction, the Bedrock converse() call, and the write to quizlab-quizzes. Splitting it this way means the fast, user-facing part (upload acknowledgment) is separate from the slow, less predictable part (inference), and each stage can retry independently instead of one timeout taking down the whole request.

As part of this split, the trigger Lambda's memory and timeout were reduced from 512MB/60s to 128MB/10s, since it no longer does any PDF processing — just a single SQS publish.

## Encryption

Both buckets are fully private, SSE-S3 encrypted, with no public access.
