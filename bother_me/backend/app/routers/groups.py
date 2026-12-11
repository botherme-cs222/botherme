from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import delete, or_
from sqlmodel import Session, select

from ..auth import get_current_user
from ..db import get_session
from ..models import (
    Friendship,
    Group,
    GroupCreate,
    GroupMember,
    GroupPublic,
    GroupUpdate,
    User,
)

router = APIRouter(prefix="/groups", tags=["groups"])


def _group_public(group: Group, members: list[User]) -> GroupPublic:
    sorted_members = sorted(members, key=lambda u: (u.full_name or u.username).lower())
    return GroupPublic(
        id=group.id,
        name=group.name,
        members=sorted_members,
        created_at=group.created_at,
    )


@router.get("", response_model=list[GroupPublic])
def list_groups(
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    groups = session.exec(
        select(Group)
        .where(Group.owner_id == me.id)
        .order_by(Group.created_at.desc(), Group.id.desc())
    ).all()
    if not groups:
        return []

    group_ids = [g.id for g in groups]
    rows = session.exec(
        select(GroupMember.group_id, User)
        .join(User, User.id == GroupMember.user_id)
        .where(GroupMember.group_id.in_(group_ids))
    ).all()

    members_by_group: dict[int, list[User]] = {gid: [] for gid in group_ids}
    for gid, user in rows:
        members_by_group[gid].append(user)

    return [_group_public(g, members_by_group[g.id]) for g in groups]


def _validate_group_name(raw_name: str) -> str:
    name = raw_name.strip()
    if not name:
        raise HTTPException(422, "Group name cannot be blank")
    return name


def _validate_members(session: Session, me: User, raw_member_ids: list[int]) -> tuple[list[int], list[User]]:
    member_ids = list(dict.fromkeys(raw_member_ids))
    if me.id in member_ids:
        raise HTTPException(400, "You do not need to add yourself to a group")

    users = list(session.exec(select(User).where(User.id.in_(member_ids))).all())
    if len(users) != len(member_ids):
        raise HTTPException(404, "One or more members were not found")

    friendships = session.exec(
        select(Friendship).where(
            Friendship.accepted.is_(True),
            or_(
                (Friendship.requester_id == me.id) & Friendship.addressee_id.in_(member_ids),
                (Friendship.addressee_id == me.id) & Friendship.requester_id.in_(member_ids),
            ),
        )
    ).all()
    friend_ids = {
        f.addressee_id if f.requester_id == me.id else f.requester_id
        for f in friendships
    }
    if not friend_ids.issuperset(member_ids):
        raise HTTPException(403, "All group members must be accepted friends")
    return member_ids, users


@router.post("", response_model=GroupPublic, status_code=201)
def create_group(
    body: GroupCreate,
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    name = _validate_group_name(body.name)
    member_ids, users = _validate_members(session, me, body.member_ids)

    group = Group(name=name, owner_id=me.id)
    session.add(group)
    session.flush()
    session.add_all([
        GroupMember(group_id=group.id, user_id=member_id)
        for member_id in member_ids
    ])
    session.commit()
    session.refresh(group)
    return _group_public(group, users)


@router.patch("/{group_id}", response_model=GroupPublic)
def update_group(
    group_id: int,
    body: GroupUpdate,
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    group = session.get(Group, group_id)
    if group is None or group.owner_id != me.id:
        raise HTTPException(404, "Group not found")

    if body.name is not None:
        group.name = _validate_group_name(body.name)

    if body.member_ids is not None:
        member_ids, users = _validate_members(session, me, body.member_ids)
        session.exec(delete(GroupMember).where(GroupMember.group_id == group_id))
        session.add_all([
            GroupMember(group_id=group_id, user_id=member_id)
            for member_id in member_ids
        ])
    else:
        users = list(
            session.exec(
                select(User)
                .join(GroupMember, GroupMember.user_id == User.id)
                .where(GroupMember.group_id == group_id)
            ).all()
        )

    session.add(group)
    session.commit()
    session.refresh(group)
    return _group_public(group, users)


@router.delete("/{group_id}", status_code=204)
def delete_group(
    group_id: int,
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    group = session.get(Group, group_id)
    if group is None or group.owner_id != me.id:
        raise HTTPException(404, "Group not found")

    session.exec(delete(GroupMember).where(GroupMember.group_id == group_id))
    session.delete(group)
    session.commit()
