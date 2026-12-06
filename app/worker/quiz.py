"""Pure helpers for building the prompt and validating model output.

No AWS calls here, so everything is unit-testable without mocks.
"""

QUIZ_TOOL_NAME = "submit_quiz"


def quiz_tool_spec(num_questions):
    """Bedrock Converse tool definition. Forcing the model to call this tool
    gives us structured JSON instead of hoping free text parses."""
    return {
        "toolSpec": {
            "name": QUIZ_TOOL_NAME,
            "description": f"Submit exactly {num_questions} multiple-choice questions.",
            "inputSchema": {
                "json": {
                    "type": "object",
                    "properties": {
                        "title": {"type": "string"},
                        "questions": {
                            "type": "array",
                            "minItems": num_questions,
                            "maxItems": num_questions,
                            "items": {
                                "type": "object",
                                "properties": {
                                    "question": {"type": "string"},
                                    "choices": {
                                        "type": "array",
                                        "items": {"type": "string"},
                                        "minItems": 4,
                                        "maxItems": 4,
                                    },
                                    "answer_index": {"type": "integer", "minimum": 0, "maximum": 3},
                                    "explanation": {"type": "string"},
                                },
                                "required": ["question", "choices", "answer_index", "explanation"],
                            },
                        },
                    },
                    "required": ["title", "questions"],
                }
            },
        }
    }


SYSTEM_PROMPT = (
    "You write practice quizzes for university students from their lecture notes. "
    "Only ask about content that appears in the notes. Each question has exactly four "
    "choices and one correct answer. Keep explanations to one or two sentences. "
    "Write in the same language as the notes."
)


def build_user_prompt(text, num_questions):
    return (
        f"Create {num_questions} multiple-choice questions from the lecture notes below, "
        f"then call {QUIZ_TOOL_NAME}.\n\n<notes>\n{text}\n</notes>"
    )


class QuizValidationError(ValueError):
    pass


def validate_quiz(quiz, num_questions):
    """Raise QuizValidationError if the model output is not a usable quiz."""
    if not isinstance(quiz, dict):
        raise QuizValidationError("quiz is not an object")
    questions = quiz.get("questions")
    if not isinstance(questions, list) or len(questions) != num_questions:
        raise QuizValidationError(
            f"expected {num_questions} questions, got {len(questions) if isinstance(questions, list) else 'none'}"
        )
    for i, q in enumerate(questions):
        if not isinstance(q, dict):
            raise QuizValidationError(f"question {i} is not an object")
        if not str(q.get("question", "")).strip():
            raise QuizValidationError(f"question {i} has no text")
        choices = q.get("choices")
        if not isinstance(choices, list) or len(choices) != 4 or not all(str(c).strip() for c in choices):
            raise QuizValidationError(f"question {i} must have 4 non-empty choices")
        if len({str(c).strip().lower() for c in choices}) != 4:
            raise QuizValidationError(f"question {i} has duplicate choices")
        ans = q.get("answer_index")
        if not isinstance(ans, int) or isinstance(ans, bool) or not 0 <= ans <= 3:
            raise QuizValidationError(f"question {i} answer_index must be 0-3")
    return quiz


def result_key_for(upload_key):
    """uploads/abc/lecture 1.pdf -> quizzes/abc/lecture 1.json"""
    stem = upload_key[:-4] if upload_key.lower().endswith(".pdf") else upload_key
    if stem.startswith("uploads/"):
        stem = stem[len("uploads/") :]
    return f"quizzes/{stem}.json"
