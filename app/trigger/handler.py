"""S3 upload trigger: turns ObjectCreated events into quiz-generation jobs.

Kept deliberately small and fast. Heavy work (PDF parsing, model calls)
happens in the worker so uploads never wait on Bedrock.
"""

import hashlib
import json
import logging
import os
import urllib.parse

import boto3

logger = logging.getLogger()
logger.setLevel(os.environ.get("LOG_LEVEL", "INFO"))

QUEUE_URL = os.environ["QUEUE_URL"]
MAX_UPLOAD_BYTES = int(os.environ.get("MAX_UPLOAD_BYTES", str(20 * 1024 * 1024)))

sqs = boto3.client("sqs")


def log(level, message, **fields):
    logger.log(level, json.dumps({"message": message, **fields}, default=str))


def job_id_for(bucket, key, etag):
    """Same object (bucket+key+content) -> same job id, so S3's at-least-once
    event delivery cannot produce two different jobs for one upload."""
    return hashlib.sha256(f"{bucket}/{key}/{etag}".encode()).hexdigest()[:32]


def parse_record(record):
    s3 = record["s3"]
    bucket = s3["bucket"]["name"]
    # Keys in S3 event notifications are URL-encoded ("my notes.pdf" arrives
    # as "my+notes.pdf"); using them raw makes GetObject fail with NoSuchKey.
    key = urllib.parse.unquote_plus(s3["object"]["key"])
    size = int(s3["object"].get("size", 0))
    etag = s3["object"].get("eTag", "")
    return bucket, key, size, etag


def handler(event, context):
    queued, skipped = 0, 0
    request_id = getattr(context, "aws_request_id", None)

    for record in event.get("Records", []):
        bucket, key, size, etag = parse_record(record)

        if not key.lower().endswith(".pdf"):
            log(logging.INFO, "skipped non-pdf object", key=key)
            skipped += 1
            continue
        if size > MAX_UPLOAD_BYTES:
            log(logging.WARNING, "skipped oversized upload", key=key, size=size, limit=MAX_UPLOAD_BYTES)
            skipped += 1
            continue

        job_id = job_id_for(bucket, key, etag)
        sqs.send_message(
            QueueUrl=QUEUE_URL,
            MessageBody=json.dumps({"job_id": job_id, "bucket": bucket, "key": key, "size": size}),
        )
        log(logging.INFO, "job queued", job_id=job_id, key=key, size=size, request_id=request_id)
        queued += 1

    return {"queued": queued, "skipped": skipped}
