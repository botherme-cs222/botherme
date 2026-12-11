from contextlib import asynccontextmanager

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from sqlalchemy import inspect, text

from .db import engine
from .models import PushDevice
from .routers import bothers, friends, groups, messages, push_devices, users


def _upgrade_existing_schema():
    with engine.begin() as connection:
        postgres = connection.dialect.name == "postgresql"
        if postgres:
            connection.execute(text("SELECT pg_advisory_xact_lock(222113)"))
        inspector = inspect(connection)
        timestamp_type = "TIMESTAMPTZ" if postgres else "TIMESTAMP"
        for table in ("messages", "bother_recipients"):
            if not inspector.has_table(table):
                continue
            columns = {column["name"] for column in inspector.get_columns(table)}
            if "read_at" not in columns:
                connection.execute(text(f"ALTER TABLE {table} ADD COLUMN read_at {timestamp_type}"))
                if table == "messages":
                    connection.execute(text("UPDATE messages SET read_at = created_at"))
        PushDevice.__table__.create(connection, checkfirst=True)


@asynccontextmanager
async def lifespan(_app: FastAPI):
    _upgrade_existing_schema()
    yield


app = FastAPI(title="BotherMe API", lifespan=lifespan)

# Allow Flutter web / local tools to call the API during development
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])

app.include_router(users.router)
app.include_router(push_devices.router)
app.include_router(friends.router)
app.include_router(groups.router)
app.include_router(messages.router)
app.include_router(bothers.router)


@app.get("/health")
def health():
    return {"ok": True}
