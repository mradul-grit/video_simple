"""SQLAlchemy declarative base and session factory."""

from __future__ import annotations

from collections.abc import Iterator
from typing import Any, cast

from sqlalchemy import create_engine
from sqlalchemy.engine import CursorResult, Result
from sqlalchemy.orm import DeclarativeBase, Session, sessionmaker

from app.config import settings

_pg = settings.database_url.startswith("postgresql")
engine = create_engine(
    settings.database_url,
    pool_pre_ping=True,
    pool_size=settings.db_pool_size,
    max_overflow=settings.db_max_overflow,
    pool_timeout=10,  # a saturated pool answers 503 quickly instead of freezing requests
    pool_recycle=1800,
    **({"connect_args": {"connect_timeout": 5}} if _pg else {}),
)

SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)


class Base(DeclarativeBase):
    pass


def get_db() -> Iterator[Session]:
    """FastAPI dependency that yields a database session."""
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()


def rows_changed(result: Result[Any]) -> int:
    """Rows an UPDATE changed (Session.execute() is typed as Result, which hides rowcount)."""
    return cast(CursorResult[Any], result).rowcount
