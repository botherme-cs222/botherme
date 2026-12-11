import unittest

from fastapi import Header, HTTPException
from fastapi.testclient import TestClient
from sqlalchemy import event
from sqlalchemy.pool import StaticPool
from sqlmodel import Session, SQLModel, create_engine

from app.auth import get_firebase_claims
from app.db import get_session
from app.main import app
from app.models import Friendship, User


class MessagingTest(unittest.TestCase):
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

    def send(self, uid, recipient_id, body="hey"):
        return self.client.post(
            "/messages",
            json={"recipient_id": recipient_id, "body": body},
            headers=self.headers(uid),
        )

    def test_friend_can_send(self):
        self.assertEqual(self.send("alice", 2).status_code, 201)
        self.assertEqual(self.send("alice", 3).status_code, 201)

    def test_pending_or_non_friend_is_blocked(self):
        self.assertEqual(self.send("alice", 4).status_code, 403)
        self.assertEqual(self.send("bob", 3).status_code, 403)

    def test_removed_friend_is_blocked_both_ways_but_history_kept(self):
        self.assertEqual(self.send("alice", 2, "before removal").status_code, 201)
        response = self.client.delete("/friends/2", headers=self.headers("alice"))
        self.assertEqual(response.status_code, 204)

        self.assertEqual(self.send("alice", 2).status_code, 403)
        self.assertEqual(self.send("bob", 1).status_code, 403)

        for uid, other_id in (("alice", 2), ("bob", 1)):
            with self.subTest(uid=uid):
                history = self.client.get(f"/messages/{other_id}", headers=self.headers(uid))
                self.assertEqual(history.status_code, 200)
                self.assertEqual([m["body"] for m in history.json()], ["before removal"])
                conversations = self.client.get("/messages", headers=self.headers(uid)).json()
                self.assertEqual([c["user_id"] for c in conversations], [other_id])
