import os
import secrets
import sqlite3
import time

from fastapi import FastAPI, HTTPException
from openai import OpenAI, OpenAIError
from pydantic import BaseModel

app = FastAPI(
    title="Alice GPT",
    docs_url=None,
    redoc_url=None,
    openapi_url=None,
)

MODEL = os.getenv("OPENAI_MODEL", "gpt-4.1-mini")
ALICE_WEBHOOK_SECRET = os.environ["ALICE_WEBHOOK_SECRET"]

# Яндекс ждёт ответ навыка 4,5 секунды вместе с сетью.
client = OpenAI(
    api_key=os.environ["OPENAI_API_KEY"],
    timeout=3.8,
    max_retries=0,
)

# Предел одной реплики Алисы: response.text и response.tts — не больше 1024 символов.
ALICE_MAX_CHARS = 1024

# Память разговоров: ключ — user_id Яндекса, значение — id последнего ответа OpenAI.
# Сами тексты хранит OpenAI (store=True), здесь только ссылка на них.
ALICE_MEMORY_TTL = 30 * 60
ALICE_MEMORY_DB = os.getenv("ALICE_MEMORY_DB", "/app/data/alice_memory.db")

with sqlite3.connect(ALICE_MEMORY_DB, timeout=5) as conn:
    conn.execute(
        """
        CREATE TABLE IF NOT EXISTS alice_memory (
            user_id TEXT PRIMARY KEY,
            response_id TEXT NOT NULL,
            updated_at REAL NOT NULL
        )
        """
    )


def load_alice_memory(user_id: str):
    """Возвращает последний response_id, если контекст ещё актуален."""
    if not user_id:
        return None

    with sqlite3.connect(ALICE_MEMORY_DB, timeout=5) as conn:
        row = conn.execute(
            "SELECT response_id, updated_at FROM alice_memory WHERE user_id = ?",
            (user_id,),
        ).fetchone()

    if row and time.time() - row[1] < ALICE_MEMORY_TTL:
        return row[0]

    return None


def save_alice_memory(user_id: str, response_id: str):
    """Сохраняет последний ответ пользователя."""
    if not user_id or not response_id:
        return

    with sqlite3.connect(ALICE_MEMORY_DB, timeout=5) as conn:
        conn.execute(
            """
            INSERT INTO alice_memory (user_id, response_id, updated_at)
            VALUES (?, ?, ?)
            ON CONFLICT(user_id) DO UPDATE SET
                response_id = excluded.response_id,
                updated_at = excluded.updated_at
            """,
            (user_id, response_id, time.time()),
        )


def clear_alice_memory(user_id: str):
    """Удаляет ссылку на историю пользователя."""
    if not user_id:
        return

    with sqlite3.connect(ALICE_MEMORY_DB, timeout=5) as conn:
        conn.execute(
            "DELETE FROM alice_memory WHERE user_id = ?",
            (user_id,),
        )


def fit_alice_text(text: str, incomplete: bool = False) -> str:
    """Укладывает ответ в предел Алисы, обрезая по концу предложения."""
    if not text or (len(text) <= ALICE_MAX_CHARS and not incomplete):
        return text

    cut = text[:ALICE_MAX_CHARS]
    end = max(cut.rfind(mark) for mark in ".!?…")

    if end >= len(cut) // 2:
        return cut[: end + 1]

    # Предложение слишком длинное: режем по последнему пробелу.
    return cut[: ALICE_MAX_CHARS - 1].rsplit(" ", 1)[0].rstrip(",;:—- ") + "…"


@app.get("/health")
def health():
    return {"status": "ok"}


class AliceRequest(BaseModel):
    version: str = "1.0"
    session: dict
    request: dict


@app.post("/alice/webhook/{webhook_secret}")
def alice_webhook(webhook_secret: str, payload: AliceRequest):
    if not secrets.compare_digest(webhook_secret, ALICE_WEBHOOK_SECRET):
        raise HTTPException(status_code=404, detail="Not Found")

    question = str(payload.request.get("command") or "").strip()
    user_id = str(payload.session.get("user_id") or "").strip()

    if question.lower().strip(" .!?") == "начни новый разговор":
        if user_id:
            clear_alice_memory(user_id)
        answer = "Хорошо, начинаем новый разговор."

    elif not question:
        answer = "Привет! Задай мне любой вопрос."

    else:
        previous_id = load_alice_memory(user_id)

        try:
            kwargs = {
                "model": MODEL,
                "instructions": (
                    "Ты дружелюбный голосовой помощник Алиса. "
                    "Отвечай на русском языке естественно, по существу. "
                    "Не используй Markdown, списки и эмодзи: ответ читается вслух. "
                    "Ответ — не длиннее 900 символов вместе с пробелами: "
                    "это предел одной реплики Алисы. "
                    "Если тема большая, расскажи главное и закончи мысль "
                    "в этом объёме, не обрывая на полуслове."
                ),
                "input": question[:2000],
                "max_output_tokens": 400,
                "store": bool(user_id),
            }

            if previous_id:
                kwargs["previous_response_id"] = previous_id

            response = client.responses.create(**kwargs)
            answer = fit_alice_text(
                response.output_text.strip(),
                incomplete=response.status == "incomplete",
            )

            if not answer:
                answer = "Не получилось подготовить ответ. Попробуй ещё раз."

            elif user_id:
                save_alice_memory(user_id, response.id)

        except OpenAIError:
            answer = "Не удалось быстро получить ответ. Попробуй ещё раз."

    return {
        "version": payload.version,
        "session": payload.session,
        "response": {
            "text": answer,
            "end_session": False,
        },
    }
