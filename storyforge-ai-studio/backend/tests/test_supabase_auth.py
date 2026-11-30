"""Supabase access tokens: verified with the project's public key, linked to users by email."""

from __future__ import annotations

import time
import uuid

import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import ec

from app.api import deps
from app.config import settings
from app.db.models import User

URL = "https://testproject.supabase.co"
KEY = ec.generate_private_key(ec.SECP256R1())
OTHER = ec.generate_private_key(ec.SECP256R1())


def token(sub=None, email="creator@example.com", *, aud="authenticated", iss=f"{URL}/auth/v1",
          exp_in=3600, key=KEY):  # fmt: skip
    claims = {"sub": sub or str(uuid.uuid4()), "email": email, "aud": aud, "iss": iss,
              "exp": int(time.time()) + exp_in, "role": "authenticated"}  # fmt: skip
    return jwt.encode(claims, key, algorithm="ES256", headers={"kid": "test"})


@pytest.fixture(autouse=True)
def supabase(monkeypatch):
    monkeypatch.setattr(settings, "supabase_url", URL)
    monkeypatch.setattr(deps._Jwks, "key_for", classmethod(lambda cls, t: KEY.public_key()))


def me(client, tok):
    return client.get("/api/v1/projects", headers={"Authorization": f"Bearer {tok}"})


def test_valid_token_creates_the_user_once(client, session_factory):
    sub = str(uuid.uuid4())
    assert me(client, token(sub)).status_code == 200
    assert me(client, token(sub)).status_code == 200
    with session_factory() as db:
        users = db.query(User).filter(User.email == "creator@example.com").all()
        assert [u.id for u in users] == [sub]


def test_existing_dev_account_is_linked_by_email(client):
    dev = client.post("/api/v1/auth/dev-login", json={"email": "Same@Example.com"}).json()[
        "access_token"
    ]
    created = client.post("/api/v1/projects", json={"title": "Earlier"},
                          headers={"Authorization": f"Bearer {dev}"})  # fmt: skip
    assert created.status_code == 201
    r = me(client, token(email="same@example.com"))
    assert r.status_code == 200
    assert [p["title"] for p in r.json()["items"]] == ["Earlier"]


@pytest.mark.parametrize(
    ("tok", "why"),
    [
        (lambda: token(aud="anon"), "audience"),
        (lambda: token(iss="https://evil.supabase.co/auth/v1"), "issuer"),
        (lambda: token(exp_in=-120), "expired"),
        (lambda: token(key=OTHER), "signature"),
    ],
)
def test_bad_tokens_are_refused(client, tok, why):
    assert me(client, tok()).status_code == 401, why


def test_dev_tokens_are_refused_outside_development(client, monkeypatch):
    dev = client.post("/api/v1/auth/dev-login", json={"email": "d@example.com"}).json()[
        "access_token"
    ]
    monkeypatch.setattr(settings, "app_env", "production")
    assert me(client, dev).status_code == 401


def test_system_info_exposes_only_public_auth_values(client, monkeypatch):
    monkeypatch.setattr(settings, "supabase_publishable_key", "sb_publishable_x")
    auth = client.get("/api/v1/system/info").json()["auth"]
    assert auth == {
        "supabase_url": URL,
        "supabase_publishable_key": "sb_publishable_x",
        "dev_login": True,
    }
