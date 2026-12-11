from fastapi import APIRouter, Depends, Response
from sqlalchemy import delete
from sqlalchemy.dialects.postgresql import insert as postgres_insert
from sqlalchemy.dialects.sqlite import insert as sqlite_insert
from sqlmodel import Session

from ..auth import get_current_user
from ..db import get_session
from ..models import PushDevice, PushDeviceRegistration, User

router = APIRouter(prefix="/users/me/push-devices", tags=["push devices"])


@router.put("", status_code=204)
def register_device(
    body: PushDeviceRegistration,
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    insert = sqlite_insert if session.get_bind().dialect.name == "sqlite" else postgres_insert
    statement = insert(PushDevice).values(fid=body.fid, user_id=me.id)
    session.execute(statement.on_conflict_do_update(
        index_elements=[PushDevice.fid], set_={"user_id": me.id}
    ))
    session.commit()
    return Response(status_code=204)


@router.delete("/{fid}", status_code=204)
def unregister_device(
    fid: str,
    me: User = Depends(get_current_user),
    session: Session = Depends(get_session),
):
    session.execute(delete(PushDevice).where(PushDevice.fid == fid, PushDevice.user_id == me.id))
    session.commit()
    return Response(status_code=204)
