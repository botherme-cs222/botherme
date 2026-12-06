"""Authentication: the Flutter app signs in with Firebase, then sends the Firebase ID
token as `Authorization: Bearer <token>`. We verify it here; no passwords live in our DB.
"""
import logging

from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from google.auth.transport import requests as google_requests
from google.oauth2 import id_token
from sqlmodel import Session, select

from .config import settings
from .db import get_session
from .models import User

log = logging.getLogger(__name__)

# We verify Firebase ID tokens with google-auth (installed with firebase-admin). It only
# needs the public project ID. firebase_admin.auth.verify_id_token would also demand a
# service-account key / Application Default Credentials, which we don't need just to log in.
_google_request = google_requests.Request()
_expected_issuer = f"https://securetoken.google.com/{settings.firebase_project_id}"

bearer = HTTPBearer()


def _verify_firebase_token(token: str) -> dict:
    """Checks signature, expiry, audience (project ID) and issuer. Returns the claims."""
    claims = id_token.verify_firebase_token(
        token, _google_request, audience=settings.firebase_project_id
    )
    if claims.get("iss") != _expected_issuer:
        raise ValueError(f"Wrong issuer: {claims.get('iss')}")
    if not claims.get("sub"):
        raise ValueError("Token has no subject (uid)")
    claims["uid"] = claims["sub"]  # Firebase UID
    return claims


def get_firebase_claims(creds: HTTPAuthorizationCredentials = Depends(bearer)) -> dict:
    """Returns the verified token claims ({"uid": ..., "email": ...})."""
    token = creds.credentials

    # Local testing shortcut: "dev:<firebase_uid>" (e.g. dev:seed-alice)
    if settings.dev_auth and token.startswith("dev:"):
        uid = token[4:]
        return {"uid": uid, "email": f"{uid}@dev.local"}

    try:
        return _verify_firebase_token(token)
    except Exception as e:
        log.warning("Firebase token rejected: %s: %s", type(e).__name__, e)
        raise HTTPException(status.HTTP_401_UNAUTHORIZED, "Invalid or expired Firebase token")


def get_current_user(
    claims: dict = Depends(get_firebase_claims),
    session: Session = Depends(get_session),
) -> User:
    """The signed-in user's row. 404 if they haven't called POST /users/me yet."""
    user = session.exec(select(User).where(User.firebase_uid == claims["uid"])).first()
    if user is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "User not registered; call POST /users/me first")
    return user
