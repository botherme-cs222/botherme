from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import func, or_
from sqlmodel import Session, select

from ..auth import get_current_user
from ..db import get_session
from ..models import ConversationPublic, Friendship, Message, MessageCreate, MessagePublic, User, utcnow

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

    unread_by_sender = {
        sender_id: count
        for sender_id, count in session.exec(
            select(Message.sender_id, func.count(Message.id))
            .where(Message.recipient_id == me.id, Message.read_at.is_(None))
            .group_by(Message.sender_id)
        ).all()
    }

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
                unread_count=unread_by_sender.get(other.id, 0),
            ))
    return conversations


@router.get("/unread-count")
def get_unread_message_count(
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    """Return total unread direct messages received by the signed-in user."""
    count = session.exec(
        select(func.count(Message.id)).where(
            Message.recipient_id == me.id,
            Message.read_at.is_(None),
        )
    ).one()
    return {"unread_count": count}


@router.get("/{user_id}", response_model=list[MessagePublic])
def get_conversation(
    user_id: int,
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    """Return messages exchanged between the signed-in user and user_id, marking incoming ones read."""
    if session.get(User, user_id) is None:
        raise HTTPException(404, "Recipient not found")

    unread_incoming = session.exec(
        select(Message).where(
            Message.sender_id == user_id,
            Message.recipient_id == me.id,
            Message.read_at.is_(None),
        )
    ).all()
    if unread_incoming:
        now = utcnow()
        for msg in unread_incoming:
            msg.read_at = now
            session.add(msg)
        session.commit()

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
    return message
