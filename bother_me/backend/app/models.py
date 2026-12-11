"""SQLModel classes.

`table=True` classes mirror the tables in schema.sql (schema.sql is the source of truth;
we never call create_all). The other classes are request/response shapes for the API.
"""
from datetime import datetime, timezone
from typing import Literal, Optional

from pydantic import Field as ValidationField
from sqlmodel import Field, SQLModel

Status = Literal["irl", "online", "anywhere", "dnd"]


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


# ---------- Tables ----------

class User(SQLModel, table=True):
    __tablename__ = "users"
    id: Optional[int] = Field(default=None, primary_key=True)
    firebase_uid: str
    username: str
    full_name: Optional[str] = None
    email: str
    status: str = "anywhere"
    created_at: datetime = Field(default_factory=utcnow)


class PushDevice(SQLModel, table=True):
    __tablename__ = "push_devices"
    fid: str = Field(primary_key=True)
    user_id: int = Field(foreign_key="users.id", ondelete="CASCADE", index=True)


class Friendship(SQLModel, table=True):
    __tablename__ = "friendships"
    requester_id: int = Field(primary_key=True, foreign_key="users.id")
    addressee_id: int = Field(primary_key=True, foreign_key="users.id")
    accepted: bool = False
    created_at: datetime = Field(default_factory=utcnow)


class Group(SQLModel, table=True):
    __tablename__ = "groups"
    id: Optional[int] = Field(default=None, primary_key=True)
    name: str
    owner_id: int = Field(foreign_key="users.id")
    icon: Optional[str] = None
    color: Optional[str] = None
    created_at: datetime = Field(default_factory=utcnow)


class GroupMember(SQLModel, table=True):
    __tablename__ = "group_members"
    group_id: int = Field(primary_key=True, foreign_key="groups.id")
    user_id: int = Field(primary_key=True, foreign_key="users.id")


class Bother(SQLModel, table=True):
    __tablename__ = "bothers"
    id: Optional[int] = Field(default=None, primary_key=True)
    sender_id: int = Field(foreign_key="users.id")
    group_id: Optional[int] = Field(default=None, foreign_key="groups.id")
    message: str
    scheduled_at: Optional[datetime] = None
    created_at: datetime = Field(default_factory=utcnow)


class BotherRecipient(SQLModel, table=True):
    __tablename__ = "bother_recipients"
    bother_id: int = Field(primary_key=True, foreign_key="bothers.id")
    recipient_id: int = Field(primary_key=True, foreign_key="users.id")
    read_at: Optional[datetime] = None


class Message(SQLModel, table=True):
    __tablename__ = "messages"
    id: Optional[int] = Field(default=None, primary_key=True)
    sender_id: int = Field(foreign_key="users.id")
    recipient_id: int = Field(foreign_key="users.id")
    body: str
    read_at: Optional[datetime] = None
    created_at: datetime = Field(default_factory=utcnow)


# ---------- API request/response shapes ----------

class PushDeviceRegistration(SQLModel):
    fid: str = ValidationField(min_length=1, max_length=255, pattern=r"^[A-Za-z0-9_-]+$")


class UserPublic(SQLModel):
    id: int
    username: str
    full_name: Optional[str]
    status: str


class UserCreate(SQLModel):
    username: str
    full_name: Optional[str] = None


class UserUpdate(SQLModel):
    full_name: Optional[str] = None
    status: Optional[Status] = None


class MessageCreate(SQLModel):
    recipient_id: int
    body: str = Field(min_length=1, max_length=10000)


class MessagePublic(SQLModel):
    id: int
    is_bother: bool = False
    sender_id: int
    recipient_id: int
    body: str
    read_at: Optional[datetime] = None
    created_at: datetime


class ConversationPublic(SQLModel):
    user_id: int
    username: str
    full_name: Optional[str]
    last_message: str
    last_message_at: datetime
    unread_count: int = 0


class FriendRequestCreate(SQLModel):
    addressee_id: int


class FriendRequestPublic(SQLModel):
    user_id: int
    username: str
    full_name: Optional[str]
    status: str
    direction: Literal["incoming", "outgoing"]
    created_at: datetime


class BotherCreate(SQLModel):
    recipient_ids: list[int] = Field(min_length=1)
    message: str = Field(min_length=1, max_length=2000)


class BotherPublic(SQLModel):
    id: int
    sender_id: int
    message: str
    created_at: datetime
    scheduled_at: Optional[datetime] = None


class BotherSent(BotherPublic):
    recipient_ids: list[int]


class BotherInboxEntry(BotherPublic):
    sender_username: str
    sender_full_name: Optional[str] = None
    read_at: Optional[datetime] = None


class GroupCreate(SQLModel):
    name: str = Field(min_length=1, max_length=100)
    member_ids: list[int] = Field(min_length=1)


class GroupUpdate(SQLModel):
    name: Optional[str] = Field(default=None, min_length=1, max_length=100)
    member_ids: Optional[list[int]] = Field(default=None, min_length=1)


class GroupPublic(SQLModel):
    id: int
    name: str
    members: list[UserPublic]
    created_at: datetime
