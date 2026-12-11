import logging
import os
from functools import lru_cache

import firebase_admin
from firebase_admin import credentials, messaging
from sqlalchemy import delete
from sqlmodel import Session, select

from .config import settings
from .db import engine
from .models import PushDevice

log = logging.getLogger(__name__)


@lru_cache(maxsize=1)
def _firebase_app():
    try:
        return firebase_admin.get_app("bother-push")
    except ValueError:
        try:
            cred = None
            if settings.google_application_credentials and os.path.exists(settings.google_application_credentials):
                cred = credentials.Certificate(settings.google_application_credentials)
            return firebase_admin.initialize_app(
                credential=cred,
                options={"projectId": settings.firebase_project_id, "httpTimeout": 10},
                name="bother-push",
            )
        except ValueError:
            # Another request may have initialized the named app.
            return firebase_admin.get_app("bother-push")


def send_bother_push(bother_id: int, recipient_ids: list[int]):
    if not settings.fcm_enabled:
        return

    try:
        with Session(engine) as session:
            devices = session.exec(
                select(PushDevice.fid, PushDevice.user_id)
                .where(PushDevice.user_id.in_(recipient_ids))
            ).all()
        for fid, user_id in devices:
            try:
                # Keep the sender and message private on shared devices and lock screens.
                messaging.send(messaging.Message(
                    fid=fid,
                    notification=messaging.Notification(
                        title="New Bother Request", body="Open BotherMe to see who bothered you."
                    ),
                    data={"type": "bother", "bother_id": str(bother_id)},
                    android=messaging.AndroidConfig(
                        priority="high",
                        notification=messaging.AndroidNotification(channel_id="channel_id"),
                    ),
                    apns=messaging.APNSConfig(payload=messaging.APNSPayload(
                        aps=messaging.Aps(sound="default"),
                    )),
                ), app=_firebase_app())
            except messaging.UnregisteredError:
                with Session(engine) as session:
                    session.execute(delete(PushDevice).where(
                        PushDevice.fid == fid, PushDevice.user_id == user_id,
                    ))
                    session.commit()
            except Exception as exc:
                log.warning("FCM delivery failed for bother %s (%s)", bother_id, type(exc).__name__)
    except Exception:
        log.exception("Could not send push notifications for bother %s", bother_id)


def send_message_push(sender_id: int, sender_name: str, recipient_id: int, message_body: str):
    if not settings.fcm_enabled:
        return

    try:
        with Session(engine) as session:
            devices = session.exec(
                select(PushDevice.fid, PushDevice.user_id)
                .where(PushDevice.user_id == recipient_id)
            ).all()
        for fid, user_id in devices:
            try:
                messaging.send(messaging.Message(
                    fid=fid,
                    notification=messaging.Notification(
                        title=f"Message from {sender_name}",
                        body=message_body,
                    ),
                    data={"type": "message", "sender_id": str(sender_id)},
                    android=messaging.AndroidConfig(
                        priority="high",
                        notification=messaging.AndroidNotification(channel_id="channel_id"),
                    ),
                    apns=messaging.APNSConfig(payload=messaging.APNSPayload(
                        aps=messaging.Aps(sound="default"),
                    )),
                ), app=_firebase_app())
            except messaging.UnregisteredError:
                with Session(engine) as session:
                    session.execute(delete(PushDevice).where(
                        PushDevice.fid == fid, PushDevice.user_id == user_id,
                    ))
                    session.commit()
            except Exception as exc:
                log.warning("FCM delivery failed for message from %s (%s)", sender_id, type(exc).__name__)
    except Exception:
        log.exception("Could not send push notification for message from %s", sender_id)


def send_friend_request_push(sender_id: int, sender_name: str, addressee_id: int):
    if not settings.fcm_enabled:
        return

    try:
        with Session(engine) as session:
            devices = session.exec(
                select(PushDevice.fid, PushDevice.user_id)
                .where(PushDevice.user_id == addressee_id)
            ).all()
        for fid, user_id in devices:
            try:
                messaging.send(messaging.Message(
                    fid=fid,
                    notification=messaging.Notification(
                        title="New Friend Request",
                        body=f"{sender_name} sent you a friend request.",
                    ),
                    data={"type": "friend_request", "sender_id": str(sender_id)},
                    android=messaging.AndroidConfig(
                        priority="high",
                        notification=messaging.AndroidNotification(channel_id="channel_id"),
                    ),
                    apns=messaging.APNSConfig(payload=messaging.APNSPayload(
                        aps=messaging.Aps(sound="default"),
                    )),
                ), app=_firebase_app())
            except messaging.UnregisteredError:
                with Session(engine) as session:
                    session.execute(delete(PushDevice).where(
                        PushDevice.fid == fid, PushDevice.user_id == user_id,
                    ))
                    session.commit()
            except Exception as exc:
                log.warning("FCM delivery failed for friend request from %s (%s)", sender_id, type(exc).__name__)
    except Exception:
        log.exception("Could not send push notification for friend request from %s", sender_id)
