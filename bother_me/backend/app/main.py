from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy import inspect, text

from .db import engine
from .routers import bothers, friends, groups, messages, users


def _ensure_messages_read_at():
    inspector = inspect(engine)
    if not inspector.has_table("messages"):
        return
    cols = {c["name"] for c in inspector.get_columns("messages")}
    if "read_at" not in cols:
        col_type = "TIMESTAMPTZ" if engine.dialect.name == "postgresql" else "TIMESTAMP"
        with engine.begin() as conn:
            conn.execute(text(f"ALTER TABLE messages ADD COLUMN read_at {col_type}"))
            conn.execute(text("UPDATE messages SET read_at = created_at"))


@asynccontextmanager
async def lifespan(_app: FastAPI):
    _ensure_messages_read_at()
    yield


app = FastAPI(title="BotherMe API", lifespan=lifespan)

# Allow Flutter web / local tools to call the API during development
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])

app.include_router(users.router)
app.include_router(friends.router)
app.include_router(groups.router)
app.include_router(messages.router)
app.include_router(bothers.router)


@app.get("/health")
def health():
    return {"ok": True}
