"""SQS worker: PDF in S3 -> text -> Bedrock -> validated quiz JSON in S3.

Failure handling:
- Retryable errors (throttling, timeouts, 5xx) are reported back to SQS as a
  batch item failure. SQS redelivers; after max_receive_count the job goes
  to the DLQ and an alarm fires.
- Permanent errors (unreadable PDF, no text, model output that fails
  validation twice) are written to the results bucket as a failed result so
  the user sees why, and the message is NOT retried.
"""

import json
import logging
import os
import time
from io import BytesIO

import boto3
from botocore.config import Config
from botocore.exceptions import ClientError

from quiz import (
    QUIZ_TOOL_NAME,
    SYSTEM_PROMPT,
    QuizValidationError,
    build_user_prompt,
    quiz_tool_spec,
    result_key_for,
    validate_quiz,
)

logger = logging.getLogger()
logger.setLevel(os.environ.get("LOG_LEVEL", "INFO"))

MODEL_ID = os.environ["BEDROCK_MODEL_ID"]
RESULTS_BUCKET = os.environ["RESULTS_BUCKET"]
NUM_QUESTIONS = int(os.environ.get("NUM_QUESTIONS", "5"))
MAX_INPUT_CHARS = int(os.environ.get("MAX_INPUT_CHARS", "15000"))
METRICS_NAMESPACE = os.environ.get("METRICS_NAMESPACE", "QuizLab")
MIN_TEXT_CHARS = 200

s3 = boto3.client("s3")
bedrock = boto3.client(
    "bedrock-runtime",
    config=Config(retries={"mode": "adaptive", "max_attempts": 4}, read_timeout=60),
)

RETRYABLE_CODES = {
    "ThrottlingException",
    "ServiceUnavailableException",
    "InternalServerException",
    "ModelTimeoutException",
    "ModelNotReadyException",
    "SlowDown",
    "RequestTimeout",
}


class PermanentJobError(Exception):
    """The job can never succeed; retrying would only burn money."""


def log(level, message, **fields):
    logger.log(level, json.dumps({"message": message, **fields}, default=str))


def emit_metric(name, value=1, unit="Count", **dims):
    """CloudWatch Embedded Metric Format: a structured log line that CloudWatch
    turns into a metric. No PutMetricData call, no extra latency or IAM."""
    print(
        json.dumps(
            {
                "_aws": {
                    "Timestamp": int(time.time() * 1000),
                    "CloudWatchMetrics": [
                        {
                            "Namespace": METRICS_NAMESPACE,
                            "Dimensions": [list(dims.keys())] if dims else [[]],
                            "Metrics": [{"Name": name, "Unit": unit}],
                        }
                    ],
                },
                name: value,
                **dims,
            }
        )
    )


def extract_text(pdf_bytes):
    from pypdf import PdfReader
    from pypdf.errors import PdfReadError

    try:
        reader = PdfReader(BytesIO(pdf_bytes))
        if reader.is_encrypted:
            raise PermanentJobError("PDF is password protected")
        return "\n".join(page.extract_text() or "" for page in reader.pages)
    except PdfReadError as e:
        raise PermanentJobError(f"PDF could not be read: {e}") from e


def generate_quiz(text):
    response = bedrock.converse(
        modelId=MODEL_ID,
        system=[{"text": SYSTEM_PROMPT}],
        messages=[{"role": "user", "content": [{"text": build_user_prompt(text, NUM_QUESTIONS)}]}],
        toolConfig={
            "tools": [quiz_tool_spec(NUM_QUESTIONS)],
            "toolChoice": {"tool": {"name": QUIZ_TOOL_NAME}},
        },
        inferenceConfig={"maxTokens": 4096, "temperature": 0.3},
    )
    usage = response.get("usage", {})
    emit_metric("InputTokens", usage.get("inputTokens", 0))
    emit_metric("OutputTokens", usage.get("outputTokens", 0))

    for block in response["output"]["message"]["content"]:
        if "toolUse" in block and block["toolUse"]["name"] == QUIZ_TOOL_NAME:
            return block["toolUse"]["input"]
    raise QuizValidationError("model did not call the quiz tool")


def already_done(result_key):
    try:
        s3.head_object(Bucket=RESULTS_BUCKET, Key=result_key)
        return True
    except ClientError as e:
        if e.response["Error"]["Code"] in ("404", "NoSuchKey", "NotFound"):
            return False
        raise


def write_result(result_key, payload):
    s3.put_object(
        Bucket=RESULTS_BUCKET,
        Key=result_key,
        Body=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
        ContentType="application/json",
    )


def process_job(job):
    job_id, bucket, key = job["job_id"], job["bucket"], job["key"]
    result_key = result_key_for(key)

    # SQS is at-least-once: a redelivered message must not pay for a second
    # model call.
    if already_done(result_key):
        log(logging.INFO, "result already exists, skipping", job_id=job_id, result_key=result_key)
        return

    started = time.monotonic()
    try:
        obj = s3.get_object(Bucket=bucket, Key=key)
    except ClientError as e:
        if e.response["Error"]["Code"] == "NoSuchKey":
            raise PermanentJobError("upload no longer exists (expired or deleted)") from e
        raise

    text = extract_text(obj["Body"].read()).strip()
    if len(text) < MIN_TEXT_CHARS:
        raise PermanentJobError("PDF has too little extractable text (scanned image?)")
    truncated = len(text) > MAX_INPUT_CHARS
    text = text[:MAX_INPUT_CHARS]

    quiz = None
    for attempt in (1, 2):
        try:
            quiz = validate_quiz(generate_quiz(text), NUM_QUESTIONS)
            break
        except QuizValidationError as e:
            emit_metric("QuizValidationFailed")
            log(logging.WARNING, "model output failed validation", job_id=job_id, attempt=attempt, error=str(e))
    if quiz is None:
        raise PermanentJobError("model output failed validation twice")

    write_result(
        result_key,
        {
            "status": "succeeded",
            "job_id": job_id,
            "source_key": key,
            "model_id": MODEL_ID,
            "input_truncated": truncated,
            "quiz": quiz,
        },
    )
    elapsed_ms = int((time.monotonic() - started) * 1000)
    emit_metric("QuizGenerated")
    emit_metric("QuizLatency", elapsed_ms, unit="Milliseconds")
    log(logging.INFO, "quiz generated", job_id=job_id, result_key=result_key, elapsed_ms=elapsed_ms)


def handler(event, context):
    failures = []
    for record in event.get("Records", []):
        message_id = record["messageId"]
        try:
            job = json.loads(record["body"])
        except (json.JSONDecodeError, TypeError):
            log(logging.ERROR, "malformed message dropped", message_id=message_id)
            emit_metric("QuizFailed")
            continue

        try:
            process_job(job)
        except PermanentJobError as e:
            log(logging.ERROR, "job failed permanently", job_id=job.get("job_id"), error=str(e))
            emit_metric("QuizFailed")
            write_result(
                result_key_for(job["key"]),
                {
                    "status": "failed",
                    "job_id": job.get("job_id"),
                    "source_key": job["key"],
                    "error": str(e),
                },
            )
        except Exception as e:
            # Throttling, timeouts, and also config bugs (AccessDenied, wrong
            # model id) all go back to SQS. Transient ones succeed on retry;
            # persistent ones land in the DLQ, fire an alarm, and can be
            # redriven once fixed instead of being silently lost.
            code = e.response["Error"]["Code"] if isinstance(e, ClientError) else type(e).__name__
            log(
                logging.WARNING,
                "job failed, returning to queue",
                job_id=job.get("job_id"),
                error_code=code,
                retryable_hint=code in RETRYABLE_CODES,
                error=repr(e),
            )
            failures.append({"itemIdentifier": message_id})

    # Partial batch response: only failed messages go back to the queue.
    return {"batchItemFailures": failures}
