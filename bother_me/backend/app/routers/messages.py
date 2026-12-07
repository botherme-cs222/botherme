from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import or_
from sqlmodel import Session, select

from ..auth import get_current_user
from ..db import get_session
from ..models import ConversationPublic, Message, MessageCreate, MessagePublic, User

router = APIRouter(prefix="/messages", tags=["messages"])


@router.get("", response_model=list[ConversationPublic])
def list_conversations(
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    """Return one latest message per person the signed-in user has messaged."""
    messages = session.exec(
        select(Message)
        .where(or_(Message.sender_id == me.id, Message.recipient_id == me.id))
        .order_by(Message.created_at.desc(), Message.id.desc())
    ).all()

    conversations = []
    seen = set()
    for message in messages:
        other_id = message.recipient_id if message.sender_id == me.id else message.sender_id
        if other_id in seen:
            continue
        seen.add(other_id)
        other = session.get(User, other_id)
        if other:
            conversations.append(ConversationPublic(
                user_id=other.id,
                username=other.username,
                full_name=other.full_name,
                last_message=message.body,
                last_message_at=message.created_at,
            ))
    return conversations


@router.get("/{user_id}", response_model=list[MessagePublic])
def get_conversation(
    user_id: int,
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    """Return messages exchanged between the signed-in user and user_id."""
    if session.get(User, user_id) is None:
        raise HTTPException(404, "Recipient not found")
    return session.exec(
        select(Message)
        .where(
            or_(
                (Message.sender_id == me.id) & (Message.recipient_id == user_id),
                (Message.sender_id == user_id) & (Message.recipient_id == me.id),
            )
        )
        .order_by(Message.created_at, Message.id)
    ).all()


@router.post("", response_model=MessagePublic, status_code=201)
def send_message(
    body: MessageCreate,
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

    message = Message(sender_id=me.id, recipient_id=body.recipient_id, body=text)
    session.add(message)
    session.commit()
    session.refresh(message)
    return message
