import unittest
from unittest.mock import patch

from fastapi import Header, HTTPException
from fastapi.testclient import TestClient
from firebase_admin import messaging
from sqlalchemy import event, func
from sqlalchemy.pool import StaticPool
from sqlmodel import Session, SQLModel, create_engine, select

from app import push
from app.auth import get_firebase_claims
from app.db import get_session
from app.main import app
from app.models import Bother, BotherRecipient, Friendship, PushDevice, User


class BotherRoutesTest(unittest.TestCase):
    def setUp(self):
        engine = create_engine(
            "sqlite://",
            connect_args={"check_same_thread": False},
            poolclass=StaticPool,
        )
        self.engine = engine
        self.addCleanup(engine.dispose)

        @event.listens_for(engine, "connect")
        def enable_foreign_keys(connection, _):
            connection.execute("PRAGMA foreign_keys=ON")

        SQLModel.metadata.create_all(engine)
        with Session(engine) as session:
            session.add_all([
                User(id=i, firebase_uid=name, username=name, email=f"{name}@example.com")
                for i, name in enumerate(("alice", "bob", "carol", "dave"), start=1)
            ])
            session.flush()
            session.add_all([
                Friendship(requester_id=1, addressee_id=2, accepted=True),
                Friendship(requester_id=3, addressee_id=1, accepted=True),
                Friendship(requester_id=1, addressee_id=4),
            ])
            session.commit()

        def test_session():
            with Session(engine) as session:
                yield session

        def test_claims(authorization: str = Header(default="")):
            scheme, _, uid = authorization.partition(" ")
            if scheme != "Bearer" or not uid:
                raise HTTPException(401, "Missing test token")
            return {"uid": uid}

        self.addCleanup(app.dependency_overrides.clear)
        app.dependency_overrides[get_session] = test_session
        app.dependency_overrides[get_firebase_claims] = test_claims
        # Using TestClient without its context manager skips the PostgreSQL startup hook.
        self.client = TestClient(app)
        self.addCleanup(self.client.close)

    def headers(self, uid):
        return {"Authorization": f"Bearer {uid}"}

    def send(self, recipients, message="Want to study?", **extra):
        return self.client.post(
            "/bothers",
            json={"recipient_ids": recipients, "message": message, **extra},
            headers=self.headers("alice"),
        )

    def inbox(self, uid):
        response = self.client.get("/bothers/inbox", headers=self.headers(uid))
        self.assertEqual(response.status_code, 200)
        return response.json()

    def unread(self, uid):
        response = self.client.get("/bothers/unread-count", headers=self.headers(uid))
        self.assertEqual(response.status_code, 200)
        return response.json()["unread_count"]

    def mark_read(self, uid, bother_id):
        return self.client.patch(f"/bothers/{bother_id}/read", headers=self.headers(uid))

    def test_send_to_accepted_friends_in_both_directions_and_deduplicate(self):
        response = self.send([2, 3, 2], message="  Want to study?  ", sender_id=4)
        self.assertEqual(response.status_code, 201, response.text)
        data = response.json()
        self.assertEqual(data["sender_id"], 1)
        self.assertEqual(data["recipient_ids"], [2, 3])
        self.assertEqual(data["message"], "Want to study?")
        self.assertIsNone(data["scheduled_at"])
        self.assertEqual(self.inbox("carol")[0]["id"], data["id"])

    def test_self_send_is_rejected(self):
        self.assertEqual(self.send([1]).status_code, 400)

    def test_blank_and_overlong_messages_are_rejected(self):
        for message in ("", "  \t  ", "a" * 2001):
            with self.subTest(length=len(message)):
                self.assertEqual(self.send([2], message=message).status_code, 422)

    def test_empty_recipient_list_is_rejected(self):
        self.assertEqual(self.send([]).status_code, 422)

    def test_pending_friend_is_rejected(self):
        self.assertEqual(self.send([4]).status_code, 403)

    def test_invalid_recipient_rejects_entire_send(self):
        for invalid, status in ((4, 403), (999, 404)):
            with self.subTest(recipient=invalid):
                self.assertEqual(self.send([2, invalid]).status_code, status)
                with Session(self.engine) as session:
                    for table in (Bother, BotherRecipient):
                        self.assertEqual(
                            session.exec(select(func.count()).select_from(table)).one(), 0
                        )

    def test_inbox_is_recipient_only_and_newest_first(self):
        first = self.send([2], message="First").json()
        second = self.send([2], message="Second").json()
        entries = self.inbox("bob")
        self.assertEqual([row["id"] for row in entries], [second["id"], first["id"]])
        self.assertEqual(entries[0]["sender_username"], "alice")
        self.assertEqual(entries[0]["message"], "Second")
        self.assertNotIn("recipient_ids", entries[0])
        for uid in ("alice", "carol", "dave"):
            self.assertEqual(self.inbox(uid), [])

    def test_only_recipient_can_mark_read(self):
        bother_id = self.send([2]).json()["id"]
        for uid in ("alice", "carol"):
            self.assertEqual(self.mark_read(uid, bother_id).status_code, 404)
        self.assertIsNone(self.inbox("bob")[0]["read_at"])

    def test_read_is_idempotent_and_unread_counts_are_independent(self):
        bother_id = self.send([2, 3]).json()["id"]
        self.assertEqual(self.unread("bob"), 1)
        self.assertEqual(self.unread("carol"), 1)
        response = self.mark_read("bob", bother_id)
        self.assertEqual(response.status_code, 200, response.text)
        read_at = response.json()["read_at"]
        self.assertIsNotNone(read_at)
        self.assertEqual(self.mark_read("bob", bother_id).json()["read_at"], read_at)
        self.assertEqual(self.inbox("bob")[0]["read_at"], read_at)
        self.assertEqual(self.unread("bob"), 0)
        self.assertEqual(self.unread("carol"), 1)

    def test_bothers_appear_in_conversations_with_shared_read_status(self):
        first = self.send([2, 3], "Want to study?").json()
        self.client.post(
            "/messages", json={"recipient_id": 2, "body": "Direct message"},
            headers=self.headers("alice"),
        )
        second = self.send([2], "How about now?").json()

        def messages_get(path, uid):
            response = self.client.get(path, headers=self.headers(uid))
            self.assertEqual(response.status_code, 200, response.text)
            return response.json()

        bob = messages_get("/messages", "bob")[0]
        self.assertEqual(bob["last_message"], "alice bothered you: How about now?")
        self.assertEqual(bob["unread_count"], 3)
        self.assertEqual(messages_get("/messages/unread-count", "bob")["unread_count"], 3)
        self.assertEqual(messages_get("/messages", "dave"), [])

        self.assertEqual(self.mark_read("bob", first["id"]).status_code, 200)
        self.assertEqual(messages_get("/messages/unread-count", "bob")["unread_count"], 2)
        thread = messages_get("/messages/1", "bob")
        self.assertEqual([entry["body"] for entry in thread], [
            "alice bothered you: Want to study?",
            "Direct message",
            "alice bothered you: How about now?",
        ])
        self.assertEqual([entry["is_bother"] for entry in thread], [True, False, True])
        self.assertEqual(thread[-1]["id"], second["id"])
        self.assertTrue(all(entry["read_at"] is not None for entry in thread))
        self.assertEqual(self.unread("bob"), 0)
        self.assertEqual(self.unread("carol"), 1)
        self.assertEqual(messages_get("/messages/unread-count", "bob")["unread_count"], 0)
        self.assertEqual(
            messages_get("/messages/2", "alice")[-1]["body"],
            "You bothered them: How about now?",
        )

    def test_push_is_queued_after_commit_for_the_actual_recipients(self):
        def check_commit(bother_id, recipient_ids):
            self.assertEqual(recipient_ids, [2, 3])
            with Session(self.engine) as session:
                self.assertIsNotNone(session.get(Bother, bother_id))
                for recipient_id in recipient_ids:
                    self.assertIsNotNone(session.get(BotherRecipient, (bother_id, recipient_id)))

        with patch("app.routers.bothers.send_bother_push", side_effect=check_commit) as send:
            self.assertEqual(self.send([2, 3, 2]).status_code, 201)
            self.assertEqual(self.send([2, 4]).status_code, 403)
            send.assert_called_once()

    def test_push_device_follows_signed_in_account_and_cannot_be_removed_by_others(self):
        path = "/users/me/push-devices"
        self.assertEqual(self.client.put(path, json={"fid": "test-fid"}).status_code, 401)
        registration = {"fid": "test-fid", "user_id": 4}
        for uid in ("alice", "alice", "bob"):
            response = self.client.put(path, json=registration, headers=self.headers(uid))
            self.assertEqual(response.status_code, 204, response.text)
        self.assertEqual(
            self.client.delete(f"{path}/test-fid", headers=self.headers("alice")).status_code, 204
        )
        with Session(self.engine) as session:
            self.assertEqual(session.get(PushDevice, "test-fid").user_id, 2)
        self.assertEqual(
            self.client.delete(f"{path}/test-fid", headers=self.headers("bob")).status_code, 204
        )
        with Session(self.engine) as session:
            self.assertIsNone(session.get(PushDevice, "test-fid"))

    def test_push_sends_to_recipient_devices_and_prunes_unregistered_installations(self):
        with Session(self.engine) as session:
            session.add_all([
                PushDevice(fid="bob-live", user_id=2),
                PushDevice(fid="bob-stale", user_id=2),
                PushDevice(fid="carol-device", user_id=3),
            ])
            session.commit()

        sent_fids = set()

        def send(message, app):
            sent_fids.add(message.fid)
            self.assertEqual(message.data, {"type": "bother", "bother_id": "10"})
            self.assertIsNotNone(message.notification)
            if message.fid == "bob-stale":
                raise messaging.UnregisteredError("Installation no longer registered")

        with (
            patch.object(push, "engine", self.engine),
            patch.object(push.settings, "fcm_enabled", True),
            patch.object(push, "_firebase_app"),
            patch.object(push.messaging, "send", side_effect=send),
        ):
            push.send_bother_push(10, [2])

        self.assertEqual(sent_fids, {"bob-live", "bob-stale"})
        with Session(self.engine) as session:
            self.assertIsNone(session.get(PushDevice, "bob-stale"))
            self.assertIsNotNone(session.get(PushDevice, "bob-live"))
            self.assertIsNotNone(session.get(PushDevice, "carol-device"))

    def test_routes_require_authentication(self):
        for method, path in (
            ("POST", "/bothers"),
            ("GET", "/bothers/inbox"),
            ("PATCH", "/bothers/1/read"),
            ("GET", "/bothers/unread-count"),
        ):
            with self.subTest(path=path):
                response = self.client.request(method, path)
                self.assertEqual(response.status_code, 401)
