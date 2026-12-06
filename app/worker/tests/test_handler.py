import importlib.util
import json
import sys
from pathlib import Path
from unittest.mock import MagicMock

import boto3
import pytest
from botocore.exceptions import ClientError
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


LONG_TEXT = "Amazon S3 is an object storage service. " * 20


def tool_response(quiz):
    return {
        "output": {"message": {"content": [{"toolUse": {"name": "submit_quiz", "input": quiz, "toolUseId": "1"}}]}},
        "usage": {"inputTokens": 10, "outputTokens": 10},
    }


def good_quiz():
    q = {
        "question": "What is S3?",
        "choices": ["Storage", "Compute", "DNS", "Queue"],
        "answer_index": 0,
        "explanation": "x",
    }
    return {"title": "t", "questions": [dict(q) for _ in range(5)]}


@pytest.fixture
def env(monkeypatch):
    monkeypatch.setenv("AWS_DEFAULT_REGION", "ap-southeast-2")
    monkeypatch.setenv("BEDROCK_MODEL_ID", "test-model")
    monkeypatch.setenv("RESULTS_BUCKET", "quizzes")
    with mock_aws():
        s3 = boto3.client("s3")
        for b in ("uploads", "quizzes"):
            s3.create_bucket(Bucket=b, CreateBucketConfiguration={"LocationConstraint": "ap-southeast-2"})
        s3.put_object(Bucket="uploads", Key="uploads/notes.pdf", Body=b"%PDF-fake")
        handler = load_handler()

        handler.bedrock = MagicMock()
        monkeypatch.setattr(handler, "extract_text", lambda _b: LONG_TEXT)
        yield handler, s3


def sqs_event(key="uploads/notes.pdf", body=None):
    body = body if body is not None else json.dumps({"job_id": "j1", "bucket": "uploads", "key": key})
    return {"Records": [{"messageId": "m1", "body": body}]}


def read_result(s3, key="quizzes/notes.json"):
    return json.loads(s3.get_object(Bucket="quizzes", Key=key)["Body"].read())


def test_success_writes_quiz(env):
    handler, s3 = env
    handler.bedrock.converse.return_value = tool_response(good_quiz())
    assert handler.handler(sqs_event(), None) == {"batchItemFailures": []}
    result = read_result(s3)
    assert result["status"] == "succeeded"
    assert len(result["quiz"]["questions"]) == 5


def test_redelivery_does_not_call_model_again(env):
    handler, _ = env
    handler.bedrock.converse.return_value = tool_response(good_quiz())
    handler.handler(sqs_event(), None)
    handler.handler(sqs_event(), None)
    assert handler.bedrock.converse.call_count == 1


def test_throttling_is_returned_to_queue(env):
    handler, _ = env
    handler.bedrock.converse.side_effect = ClientError(
        {"Error": {"Code": "ThrottlingException", "Message": "slow down"}}, "Converse"
    )
    assert handler.handler(sqs_event(), None) == {"batchItemFailures": [{"itemIdentifier": "m1"}]}


def test_invalid_output_twice_is_permanent_failure(env):
    handler, s3 = env
    bad = good_quiz()
    bad["questions"] = bad["questions"][:2]
    handler.bedrock.converse.return_value = tool_response(bad)
    assert handler.handler(sqs_event(), None) == {"batchItemFailures": []}
    assert handler.bedrock.converse.call_count == 2
    assert read_result(s3)["status"] == "failed"


def test_invalid_then_valid_output_succeeds(env):
    handler, s3 = env
    bad = good_quiz()
    bad["questions"][0]["answer_index"] = 9
    handler.bedrock.converse.side_effect = [tool_response(bad), tool_response(good_quiz())]
    handler.handler(sqs_event(), None)
    assert read_result(s3)["status"] == "succeeded"


def test_missing_upload_is_permanent_failure(env):
    handler, s3 = env
    assert handler.handler(sqs_event(key="uploads/gone.pdf"), None) == {"batchItemFailures": []}
    assert read_result(s3, "quizzes/gone.json")["status"] == "failed"
    handler.bedrock.converse.assert_not_called()


def test_scanned_pdf_without_text_is_permanent_failure(env, monkeypatch):
    handler, s3 = env
    monkeypatch.setattr(handler, "extract_text", lambda _b: "   ")
    handler.handler(sqs_event(), None)
    assert "too little" in read_result(s3)["error"]


def test_malformed_message_is_dropped(env):
    handler, _ = env
    assert handler.handler(sqs_event(body="not json"), None) == {"batchItemFailures": []}
