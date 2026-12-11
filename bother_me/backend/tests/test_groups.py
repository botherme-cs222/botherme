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


class GroupRoutesTest(unittest.TestCase):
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
        self.client = TestClient(app)
        self.addCleanup(self.client.close)

    def headers(self, uid):
        return {"Authorization": f"Bearer {uid}"}

    def test_create_and_list_groups(self):
        res = self.client.post(
            "/groups",
            json={"name": "  Study Crew  ", "member_ids": [3, 2, 3]},
            headers=self.headers("alice"),
        )
        self.assertEqual(res.status_code, 201, res.text)
        data = res.json()
        self.assertEqual(data["name"], "Study Crew")
        self.assertEqual([m["username"] for m in data["members"]], ["bob", "carol"])

        listed = self.client.get("/groups", headers=self.headers("alice"))
        self.assertEqual(listed.status_code, 200)
        self.assertEqual(len(listed.json()), 1)
        self.assertEqual(listed.json()[0]["id"], data["id"])

        bob_groups = self.client.get("/groups", headers=self.headers("bob"))
        self.assertEqual(bob_groups.status_code, 200)
        self.assertEqual(bob_groups.json(), [])

    def test_rejects_blank_name_empty_members_self_or_non_friends(self):
        for payload, expected in (
            ({"name": "   ", "member_ids": [2]}, 422),
            ({"name": "Squad", "member_ids": []}, 422),
            ({"name": "Squad", "member_ids": [1]}, 400),
            ({"name": "Squad", "member_ids": [4]}, 403),
            ({"name": "Squad", "member_ids": [999]}, 404),
        ):
            with self.subTest(payload=payload):
                res = self.client.post("/groups", json=payload, headers=self.headers("alice"))
                self.assertEqual(res.status_code, expected)

    def test_update_and_delete_group(self):
        created = self.client.post(
            "/groups",
            json={"name": "Study Crew", "member_ids": [2]},
            headers=self.headers("alice"),
        ).json()
        gid = created["id"]

        # Only owner can update or delete
        self.assertEqual(
            self.client.patch(
                f"/groups/{gid}",
                json={"name": "Hijack"},
                headers=self.headers("bob"),
            ).status_code,
            404,
        )
        self.assertEqual(
            self.client.delete(f"/groups/{gid}", headers=self.headers("bob")).status_code,
            404,
        )

        # Update name and members
        updated = self.client.patch(
            f"/groups/{gid}",
            json={"name": "  Game Night  ", "member_ids": [3]},
            headers=self.headers("alice"),
        )
        self.assertEqual(updated.status_code, 200, updated.text)
        self.assertEqual(updated.json()["name"], "Game Night")
        self.assertEqual([m["username"] for m in updated.json()["members"]], ["carol"])

        # Reject invalid update
        self.assertEqual(
            self.client.patch(
                f"/groups/{gid}",
                json={"name": "   "},
                headers=self.headers("alice"),
            ).status_code,
            422,
        )
        self.assertEqual(
            self.client.patch(
                f"/groups/{gid}",
                json={"member_ids": [4]},
                headers=self.headers("alice"),
            ).status_code,
            403,
        )

        # Delete group
        deleted = self.client.delete(f"/groups/{gid}", headers=self.headers("alice"))
        self.assertEqual(deleted.status_code, 204)
        self.assertEqual(self.client.get("/groups", headers=self.headers("alice")).json(), [])

    def test_routes_require_authentication(self):
        self.assertEqual(self.client.get("/groups").status_code, 401)
        self.assertEqual(self.client.post("/groups", json={"name": "X", "member_ids": [2]}).status_code, 401)
        self.assertEqual(self.client.patch("/groups/1", json={"name": "Y"}).status_code, 401)
        self.assertEqual(self.client.delete("/groups/1").status_code, 401)
