import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from quiz import QuizValidationError, result_key_for, validate_quiz


def make_quiz(n=5, **overrides):
    q = {
        "question": "What is S3?",
        "choices": ["Storage", "Compute", "DNS", "Queue"],
        "answer_index": 0,
        "explanation": "S3 is object storage.",
    }
    q.update(overrides)
    return {"title": "t", "questions": [dict(q) for _ in range(n)]}


def test_valid_quiz_passes():
    assert validate_quiz(make_quiz(), 5)


@pytest.mark.parametrize(
    "quiz",
    [
        make_quiz(n=4),
        make_quiz(choices=["a", "b", "c"]),
        make_quiz(choices=["a", "a", "b", "c"]),
        make_quiz(answer_index=4),
        make_quiz(answer_index=True),
        make_quiz(question="  "),
        {"questions": "nope"},
        "not a dict",
    ],
)
def test_invalid_quiz_rejected(quiz):
    with pytest.raises(QuizValidationError):
        validate_quiz(quiz, 5)


@pytest.mark.parametrize(
    "upload,result",
    [
        ("uploads/u1/lecture 1.pdf", "quizzes/u1/lecture 1.json"),
        ("uploads/notes.PDF", "quizzes/notes.json"),
        ("other/x.pdf", "quizzes/other/x.json"),
        ("uploads/a.pdf.backup.pdf", "quizzes/a.pdf.backup.json"),
    ],
)
def test_result_key(upload, result):
    assert result_key_for(upload) == result
