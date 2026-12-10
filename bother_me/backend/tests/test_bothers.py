import unittest

from fastapi import Header, HTTPException
from fastapi.testclient import TestClient
from sqlalchemy import event, func
from sqlalchemy.pool import StaticPool
from sqlmodel import Session, SQLModel, create_engine, select

from app.auth import get_firebase_claims
from app.db import get_session
from app.main import app
from app.models import Bother, BotherRecipient, Friendship, User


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
