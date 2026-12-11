from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException
from sqlalchemy import func, or_, update
from sqlmodel import Session, select

from ..auth import get_current_user
from ..db import get_session
from ..models import (
    Bother, BotherCreate, BotherInboxEntry, BotherRecipient, BotherSent,
    Friendship, User, utcnow,
)

from ..push import send_bother_push

router = APIRouter(prefix="/bothers", tags=["bothers"])


@router.post("", response_model=BotherSent, status_code=201)
def send_bother(
    body: BotherCreate,
    background_tasks: BackgroundTasks,
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    message = body.message.strip()
    if not message:
        raise HTTPException(422, "Message cannot be blank")

    recipient_ids = list(dict.fromkeys(body.recipient_ids))
    if me.id in recipient_ids:
        raise HTTPException(400, "You cannot send a Bother Request to yourself")

    existing_ids = session.exec(select(User.id).where(User.id.in_(recipient_ids))).all()
    if len(existing_ids) != len(recipient_ids):
        raise HTTPException(404, "One or more recipients were not found")

    friendships = session.exec(
        select(Friendship).where(
            Friendship.accepted.is_(True),
            or_(
                (Friendship.requester_id == me.id) & Friendship.addressee_id.in_(recipient_ids),
                (Friendship.addressee_id == me.id) & Friendship.requester_id.in_(recipient_ids),
            ),
        )
    ).all()
    friend_ids = {
        friendship.addressee_id if friendship.requester_id == me.id else friendship.requester_id
        for friendship in friendships
    }
    if not friend_ids.issuperset(recipient_ids):
        raise HTTPException(403, "All recipients must be accepted friends")

    bother = Bother(sender_id=me.id, message=message)
    session.add(bother)
    session.flush()
    session.add_all([
        BotherRecipient(bother_id=bother.id, recipient_id=recipient_id)
        for recipient_id in recipient_ids
    ])
    result = BotherSent(**bother.model_dump(exclude={"group_id"}), recipient_ids=recipient_ids)
    session.commit()
    background_tasks.add_task(send_bother_push, result.id, recipient_ids)
    return result


def _inbox_query(recipient_id: int):
    return (
        select(Bother, User, BotherRecipient.read_at)
        .join(BotherRecipient, BotherRecipient.bother_id == Bother.id)
        .join(User, User.id == Bother.sender_id)
        .where(BotherRecipient.recipient_id == recipient_id)
    )


def _inbox_entry(bother: Bother, sender: User, read_at):
    return BotherInboxEntry(
        **bother.model_dump(exclude={"group_id"}),
        sender_username=sender.username,
        sender_full_name=sender.full_name,
        read_at=read_at,
    )


@router.get("/inbox", response_model=list[BotherInboxEntry])
def list_inbox(
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    rows = session.exec(
        _inbox_query(me.id).order_by(Bother.created_at.desc(), Bother.id.desc())
    ).all()
    return [_inbox_entry(*row) for row in rows]


@router.patch("/{bother_id}/read", response_model=BotherInboxEntry)
def mark_read(
    bother_id: int,
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    session.execute(
        update(BotherRecipient)
        .where(
            BotherRecipient.bother_id == bother_id,
            BotherRecipient.recipient_id == me.id,
            BotherRecipient.read_at.is_(None),
        )
        .values(read_at=utcnow())
    )
    row = session.exec(_inbox_query(me.id).where(Bother.id == bother_id)).one_or_none()
    if row is None:
        raise HTTPException(404, "Bother Request not found")

    entry = _inbox_entry(*row)
    session.commit()
    return entry


@router.get("/unread-count")
def unread_count(
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    count = session.exec(
        select(func.count()).select_from(BotherRecipient).where(
            BotherRecipient.recipient_id == me.id,
            BotherRecipient.read_at.is_(None),
        )
    ).one()
    return {"unread_count": count}
