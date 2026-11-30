"""FastAPI shared dependencies: auth, DB session, storage.

Two kinds of bearer token are accepted:

- Supabase Auth access tokens (real accounts). Verified with the project's public signing keys
  (JWKS, ES256/RS256): issuer, audience "authenticated", expiry and subject are all checked.
  No Supabase secret is needed on this server.
- Development tokens (HS256, signed with SECRET_KEY by /auth/dev-login). Accepted ONLY when
  APP_ENV=development; anywhere else they are refused.

A Supabase user is linked to an existing account with the same email, so projects made with the
development login carry over.
"""

from __future__ import annotations

import logging
import threading
import uuid
from datetime import UTC, datetime, timedelta
from typing import Annotated, Any

import jwt
from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from sqlalchemy import func
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.config import settings
from app.db.base import get_db
from app.db.models import User

logger = logging.getLogger(__name__)
_bearer = HTTPBearer(auto_error=False)
_ASYMMETRIC = ("ES256", "RS256")


def _create_dev_token(user_id: str, email: str) -> str:
    expire = datetime.now(UTC) + timedelta(minutes=settings.access_token_expire_minutes)
    payload = {"sub": user_id, "email": email, "exp": expire}
    return jwt.encode(payload, settings.secret_key, algorithm=settings.algorithm)


def _unauthorized(detail: str) -> HTTPException:
    return HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail=detail)


class _Jwks:
    """The Supabase project's public signing keys, cached (PyJWKClient refetches on a new kid)."""

    _client: jwt.PyJWKClient | None = None
    _url: str | None = None
    _lock = threading.Lock()

    @classmethod
    def key_for(cls, token: str) -> Any:
        url = f"{settings.supabase_url.rstrip('/')}/auth/v1/.well-known/jwks.json"
        with cls._lock:
            if cls._client is None or cls._url != url:
                cls._client, cls._url = (
                    jwt.PyJWKClient(url, cache_keys=True, lifespan=3600, timeout=10),
                    url,
                )
            client = cls._client
        return client.get_signing_key_from_jwt(token).key


def _decode_supabase(token: str) -> dict[str, Any]:
    if not settings.supabase_url:
        raise _unauthorized("Account sign-in is not configured on this server")
    try:
        key = _Jwks.key_for(token)
    except jwt.PyJWKClientError as exc:
        logger.warning("supabase signing keys unavailable: %s", exc)
        raise HTTPException(
            status.HTTP_503_SERVICE_UNAVAILABLE, "Sign-in check is unavailable. Try again."
        ) from exc
    return jwt.decode(
        token,
        key,
        algorithms=list(_ASYMMETRIC),
        audience="authenticated",
        issuer=f"{settings.supabase_url.rstrip('/')}/auth/v1",
        options={"require": ["sub", "exp", "iss", "aud"]},
        leeway=30,
    )


def _decode_dev(token: str) -> dict[str, Any]:
    if settings.app_env != "development":
        raise _unauthorized("Development tokens are not accepted on this server")
    return jwt.decode(
        token,
        settings.secret_key,
        algorithms=[settings.algorithm],
        options={"require": ["sub", "exp"]},
    )


def _decode_token(token: str) -> tuple[str, dict[str, Any]]:
    """(kind, claims) where kind is "supabase" or "dev"."""
    try:
        alg = jwt.get_unverified_header(token).get("alg")
        if alg in _ASYMMETRIC:
            return "supabase", _decode_supabase(token)
        if alg == settings.algorithm:
            return "dev", _decode_dev(token)
        raise _unauthorized("Unsupported token")
    except jwt.ExpiredSignatureError as exc:
        raise _unauthorized("Token expired") from exc
    except jwt.InvalidTokenError as exc:
        raise _unauthorized(f"Invalid token: {exc}") from exc


def _supabase_user(db: Session, claims: dict[str, Any]) -> User:
    sub = str(claims["sub"])
    email = str(claims.get("email") or "").strip().lower()
    user = db.get(User, sub)
    if user is not None:
        return user
    if not email:
        raise _unauthorized("This account has no email address")
    user = db.query(User).filter(func.lower(User.email) == email).first()
    if user is not None:
        return user  # same person, earlier development account: keep their projects
    meta = claims.get("user_metadata") or {}
    user = User(id=sub if _is_uuid(sub) else str(uuid.uuid4()), email=email,
                display_name=str(meta.get("full_name") or email.split("@")[0])[:200])  # fmt: skip
    db.add(user)
    try:
        db.commit()
    except IntegrityError:  # two first requests at once: the other one created it
        db.rollback()
        user = db.query(User).filter(func.lower(User.email) == email).one()
    return user


def _is_uuid(v: str) -> bool:
    try:
        uuid.UUID(v)
    except ValueError:
        return False
    return True


def get_current_user(
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(_bearer)],
    db: Annotated[Session, Depends(get_db)],
) -> User:
    if credentials is None:
        raise _unauthorized("Missing token")
    kind, claims = _decode_token(credentials.credentials)
    user = _supabase_user(db, claims) if kind == "supabase" else db.get(User, claims["sub"])
    if user is None or not user.is_active:
        raise _unauthorized("User not found")
    return user


def get_token_claims(
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(_bearer)],
) -> tuple[str, dict[str, Any]]:
    """(kind, claims) of the verified bearer token: kind is "supabase" or "dev"."""
    if credentials is None:
        raise _unauthorized("Missing token")
    return _decode_token(credentials.credentials)


CurrentUser = Annotated[User, Depends(get_current_user)]
TokenClaims = Annotated[tuple[str, dict[str, Any]], Depends(get_token_claims)]
DbSession = Annotated[Session, Depends(get_db)]

# Export token creator for the dev-login endpoint
create_dev_token = _create_dev_token
