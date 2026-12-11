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


class RemoveFriendTest(unittest.TestCase):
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

    def remove(self, uid, friend_id):
        return self.client.delete(f"/friends/{friend_id}", headers=self.headers(uid))

    def friend_ids(self, uid):
        response = self.client.get("/friends", headers=self.headers(uid))
        self.assertEqual(response.status_code, 200, response.text)
        return [user["id"] for user in response.json()]

    def test_requester_can_remove_and_both_sides_see_it(self):
        self.assertEqual(self.remove("alice", 2).status_code, 204)
        self.assertNotIn(2, self.friend_ids("alice"))
        self.assertNotIn(1, self.friend_ids("bob"))
        self.assertIn(3, self.friend_ids("alice"))

    def test_addressee_can_remove(self):
        self.assertEqual(self.remove("alice", 3).status_code, 204)
        self.assertNotIn(3, self.friend_ids("alice"))
        self.assertNotIn(1, self.friend_ids("carol"))

    def test_pending_request_is_not_removable(self):
        self.assertEqual(self.remove("alice", 4).status_code, 404)
        with Session(self.engine) as session:
            self.assertIsNotNone(session.get(Friendship, (1, 4)))

    def test_non_friend_or_unknown_user_returns_404(self):
        for friend_id in (999, 1):
            with self.subTest(friend_id=friend_id):
                self.assertEqual(self.remove("alice", friend_id).status_code, 404)
        self.assertEqual(self.remove("bob", 3).status_code, 404)

    def test_removed_friend_cannot_be_bothered(self):
        self.assertEqual(self.remove("bob", 1).status_code, 204)
        response = self.client.post(
            "/bothers",
            json={"recipient_ids": [2], "message": "Hi"},
            headers=self.headers("alice"),
        )
        self.assertEqual(response.status_code, 403)

    def test_can_send_new_request_after_removal(self):
        self.assertEqual(self.remove("alice", 2).status_code, 204)
        response = self.client.post(
            "/friends/requests", json={"addressee_id": 1}, headers=self.headers("bob")
        )
        self.assertEqual(response.status_code, 201, response.text)

    def test_requires_authentication(self):
        self.assertEqual(self.client.delete("/friends/2").status_code, 401)
