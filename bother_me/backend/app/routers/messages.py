from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException
from sqlalchemy import func, literal, or_, union_all, update
from sqlmodel import Session, select

from ..auth import get_current_user
from ..db import get_session
from ..push import send_message_push
from ..models import (
    Bother,
    BotherRecipient,
    ConversationPublic,
    Friendship,
    Message,
    MessageCreate,
    MessagePublic,
    User,
    utcnow,
)

router = APIRouter(prefix="/messages", tags=["messages"])


def _conversation_entries():
    return union_all(
        select(
            Message.id, Message.sender_id, Message.recipient_id, Message.body,
            Message.read_at, Message.created_at, literal(False).label("is_bother"),
        ),
        select(
            Bother.id, Bother.sender_id, BotherRecipient.recipient_id, Bother.message,
            BotherRecipient.read_at, Bother.created_at, literal(True),
        ).join(BotherRecipient, BotherRecipient.bother_id == Bother.id)
        .where(Bother.scheduled_at.is_(None)),
    ).subquery()


def _entry_body(entry, sender: User, viewer: User):
    if not entry.is_bother:
        return entry.body
    if sender.id == viewer.id:
        return f"You bothered them: {entry.body}"
    name = (sender.full_name or "").strip() or sender.username
    return f"{name} bothered you: {entry.body}"


def _unread_entries(entries, recipient_id: int):
    return entries.recipient_id == recipient_id, entries.read_at.is_(None)


@router.get("", response_model=list[ConversationPublic])
def list_conversations(
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    entries = _conversation_entries().c
    messages = session.execute(
        select(*entries)
        .where(or_(entries.sender_id == me.id, entries.recipient_id == me.id))
        .order_by(entries.created_at.desc(), entries.is_bother.desc(), entries.id.desc())
    ).all()

    unread_by_sender = dict(session.execute(
        select(entries.sender_id, func.count()).where(*_unread_entries(entries, me.id))
        .group_by(entries.sender_id)
    ).all())

    conversations = []
    seen = set()
    for message in messages:
        other_id = message.recipient_id if message.sender_id == me.id else message.sender_id
        if other_id in seen:
            continue
        seen.add(other_id)
        other = session.get(User, other_id)
        if other:
            sender = me if message.sender_id == me.id else other
            conversations.append(ConversationPublic(
                user_id=other.id,
                username=other.username,
                full_name=other.full_name,
                last_message=_entry_body(message, sender, me),
                last_message_at=message.created_at,
                unread_count=unread_by_sender.get(other.id, 0),
            ))
    return conversations


@router.get("/unread-count")
def get_unread_message_count(
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    entries = _conversation_entries().c
    count = session.exec(
        select(func.count()).where(*_unread_entries(entries, me.id))
    ).one()
    return {"unread_count": count}


@router.get("/{user_id}", response_model=list[MessagePublic])
def get_conversation(
    user_id: int,
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    other = session.get(User, user_id)
    if other is None:
        raise HTTPException(404, "Recipient not found")

    entries = _conversation_entries().c
    messages = session.execute(
        select(*entries)
        .where(or_(
            (entries.sender_id == me.id) & (entries.recipient_id == user_id),
            (entries.sender_id == user_id) & (entries.recipient_id == me.id),
        ))
        .order_by(entries.created_at, entries.is_bother, entries.id)
    ).all()

    now = utcnow()
    results = []
    read_message_ids = []
    read_bother_ids = []
    for message in messages:
        values = dict(message._mapping)
        sender = me if message.sender_id == me.id else other
        values["body"] = _entry_body(message, sender, me)
        if message.recipient_id == me.id and message.read_at is None:
            ids = read_bother_ids if message.is_bother else read_message_ids
            ids.append(message.id)
            values["read_at"] = now
        results.append(MessagePublic(**values))

    if read_message_ids:
        session.execute(update(Message).where(
            Message.id.in_(read_message_ids), Message.read_at.is_(None),
        ).values(read_at=now))
    if read_bother_ids:
        session.execute(update(BotherRecipient).where(
            BotherRecipient.bother_id.in_(read_bother_ids),
            BotherRecipient.recipient_id == me.id,
            BotherRecipient.read_at.is_(None),
        ).values(read_at=now))
    if read_message_ids or read_bother_ids:
        session.commit()

    return results


@router.post("", response_model=MessagePublic, status_code=201)
def send_message(
    body: MessageCreate,
    background_tasks: BackgroundTasks,
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    """Save a direct message. Sender identity always comes from verified auth."""
    text = body.body.strip()
    if not text:
        raise HTTPException(422, "Message body cannot be blank")
    if body.recipient_id == me.id:
        raise HTTPException(400, "You cannot message yourself")
    if session.get(User, body.recipient_id) is None:
        raise HTTPException(404, "Recipient not found")

    friendship = session.exec(
        select(Friendship).where(
            Friendship.accepted == True,  # noqa: E712
            or_(
                (Friendship.requester_id == me.id) & (Friendship.addressee_id == body.recipient_id),
                (Friendship.requester_id == body.recipient_id) & (Friendship.addressee_id == me.id),
            ),
        )
    ).first()
    if friendship is None:
        raise HTTPException(403, "You can only message friends")

    message = Message(sender_id=me.id, recipient_id=body.recipient_id, body=text)
    session.add(message)
    session.commit()
    session.refresh(message)

    sender_name = (me.full_name or "").strip() or me.username
    background_tasks.add_task(send_message_push, me.id, sender_name, body.recipient_id, text)
    return message
