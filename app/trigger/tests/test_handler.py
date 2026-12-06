import importlib.util
import json
import sys
from pathlib import Path

import boto3
import pytest
from moto import mock_aws

SRC = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SRC))


def load_handler():
    """Load this function's handler.py by path (both Lambdas use the same
    module name, so a plain import would pick up whichever ran first)."""
    sys.modules.pop("quiz", None)
    spec = importlib.util.spec_from_file_location(f"{SRC.name}_handler", SRC / "handler.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def s3_event(key, size=1000, etag="abc"):
    return {"Records": [{"s3": {"bucket": {"name": "uploads"}, "object": {"key": key, "size": size, "eTag": etag}}}]}


@pytest.fixture
def env(monkeypatch):
    monkeypatch.setenv("AWS_DEFAULT_REGION", "ap-southeast-2")
    with mock_aws():
        q = boto3.client("sqs").create_queue(QueueName="jobs")["QueueUrl"]
        monkeypatch.setenv("QUEUE_URL", q)
        handler = load_handler()

        yield handler, q


def received(q):
    msgs = boto3.client("sqs").receive_message(QueueUrl=q, MaxNumberOfMessages=10).get("Messages", [])
    return [json.loads(m["Body"]) for m in msgs]


def test_url_encoded_key_is_decoded(env):
    handler, q = env
    handler.handler(s3_event("uploads/%ED%95%9C%EA%B8%80+notes.pdf"), None)
    [job] = received(q)
    assert job["key"] == "uploads/한글 notes.pdf"


def test_every_record_is_processed(env):
    handler, q = env
    event = {"Records": s3_event("uploads/a.pdf")["Records"] + s3_event("uploads/b.pdf")["Records"]}
    assert handler.handler(event, None) == {"queued": 2, "skipped": 0}
    assert {j["key"] for j in received(q)} == {"uploads/a.pdf", "uploads/b.pdf"}


def test_non_pdf_and_oversized_are_skipped(env):
    handler, q = env
    event = {"Records": s3_event("uploads/a.txt")["Records"] + s3_event("uploads/big.pdf", size=10**9)["Records"]}
    assert handler.handler(event, None) == {"queued": 0, "skipped": 2}
    assert received(q) == []


def test_job_id_is_deterministic(env):
    handler, _ = env
    assert handler.job_id_for("b", "k", "e") == handler.job_id_for("b", "k", "e")
    assert handler.job_id_for("b", "k", "e") != handler.job_id_for("b", "k", "e2")
