from fastapi import APIRouter, BackgroundTasks, Depends, HTTPException
from sqlalchemy import or_
from sqlmodel import Session, select

from ..auth import get_current_user
from ..db import get_session
from ..models import FriendRequestCreate, FriendRequestPublic, Friendship, User, UserPublic
from ..push import send_friend_request_push

router = APIRouter(prefix="/friends", tags=["friends"])


def _to_request_public(other: User, friendship: Friendship, direction: str) -> FriendRequestPublic:
    return FriendRequestPublic(
        user_id=other.id,
        username=other.username,
        full_name=other.full_name,
        status=other.status,
        direction=direction,
        created_at=friendship.created_at,
    )


@router.get("", response_model=list[UserPublic])
def list_friends(
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    """Return accepted friends with their current live status."""
    friendships = session.exec(
        select(Friendship).where(
            Friendship.accepted == True,  # noqa: E712
            or_(Friendship.requester_id == me.id, Friendship.addressee_id == me.id),
        )
    ).all()

    friends = []
    for f in friendships:
        other_id = f.addressee_id if f.requester_id == me.id else f.requester_id
        other = session.get(User, other_id)
        if other:
            friends.append(other)
    friends.sort(key=lambda u: (u.full_name or u.username).lower())
    return friends


@router.get("/requests", response_model=list[FriendRequestPublic])
def list_friend_requests(
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    """Return pending incoming and outgoing friend requests for the signed-in user."""
    pending = session.exec(
        select(Friendship)
        .where(
            Friendship.accepted == False,  # noqa: E712
            or_(Friendship.requester_id == me.id, Friendship.addressee_id == me.id),
        )
        .order_by(Friendship.created_at.desc())
    ).all()

    results = []
    for f in pending:
        incoming = f.addressee_id == me.id
        other_id = f.requester_id if incoming else f.addressee_id
        other = session.get(User, other_id)
        if other:
            results.append(_to_request_public(other, f, "incoming" if incoming else "outgoing"))
    return results


@router.post("/requests", response_model=FriendRequestPublic, status_code=201)
def send_friend_request(
    body: FriendRequestCreate,
    background_tasks: BackgroundTasks,
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    """Send a friend request from the signed-in user to addressee_id."""
    if body.addressee_id == me.id:
        raise HTTPException(400, "You cannot add yourself as a friend")

    target = session.get(User, body.addressee_id)
    if target is None:
        raise HTTPException(404, "User not found")

    existing = session.exec(
        select(Friendship).where(
            or_(
                (Friendship.requester_id == me.id) & (Friendship.addressee_id == body.addressee_id),
                (Friendship.requester_id == body.addressee_id) & (Friendship.addressee_id == me.id),
            )
        )
    ).first()

    if existing is not None:
        if existing.accepted:
            raise HTTPException(409, "Already friends")
        if existing.requester_id == me.id:
            raise HTTPException(409, "Friend request already sent")
        raise HTTPException(409, "This user already sent you a friend request")

    friendship = Friendship(requester_id=me.id, addressee_id=body.addressee_id, accepted=False)
    session.add(friendship)
    session.commit()
    session.refresh(friendship)

    sender_name = (me.full_name or "").strip() or me.username
    background_tasks.add_task(send_friend_request_push, me.id, sender_name, body.addressee_id)
    return _to_request_public(target, friendship, "outgoing")


@router.post("/requests/{requester_id}/accept", response_model=UserPublic)
def accept_friend_request(
    requester_id: int,
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    """Accept an incoming friend request so both users become friends."""
    friendship = session.exec(
        select(Friendship).where(
            Friendship.requester_id == requester_id,
            Friendship.addressee_id == me.id,
            Friendship.accepted == False,  # noqa: E712
        )
    ).first()
    if friendship is None:
        raise HTTPException(404, "Friend request not found")

    friendship.accepted = True
    session.add(friendship)
    session.commit()

    requester = session.get(User, requester_id)
    if requester is None:
        raise HTTPException(404, "User not found")
    return requester


@router.post("/requests/{requester_id}/deny", status_code=204)
def deny_friend_request(
    requester_id: int,
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    """Deny and remove an incoming friend request."""
    friendship = session.exec(
        select(Friendship).where(
            Friendship.requester_id == requester_id,
            Friendship.addressee_id == me.id,
            Friendship.accepted == False,  # noqa: E712
        )
    ).first()
    if friendship is None:
        raise HTTPException(404, "Friend request not found")

    session.delete(friendship)
    session.commit()


@router.delete("/{friend_id}", status_code=204)
def remove_friend(
    friend_id: int,
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    """Remove an accepted friend, regardless of who sent the original request."""
    friendship = session.exec(
        select(Friendship).where(
            Friendship.accepted == True,  # noqa: E712
            or_(
                (Friendship.requester_id == me.id) & (Friendship.addressee_id == friend_id),
                (Friendship.requester_id == friend_id) & (Friendship.addressee_id == me.id),
            ),
        )
    ).first()
    if friendship is None:
        raise HTTPException(404, "Friendship not found")

    session.delete(friendship)
    session.commit()
