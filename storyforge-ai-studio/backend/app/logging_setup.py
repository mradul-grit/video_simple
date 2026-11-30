"""Logging with a request id on every line, and optional error tracking (Sentry).

The request id comes from the X-Request-Id header (or is made up) and is also returned to the
client, so a user's "something went wrong" report can be matched to the exact server log lines.
"""

from __future__ import annotations

import contextvars
import logging
import sys

request_id_var: contextvars.ContextVar[str] = contextvars.ContextVar("request_id", default="-")


class _RequestIdFilter(logging.Filter):
    def filter(self, record: logging.LogRecord) -> bool:
        record.request_id = request_id_var.get()
        return True


def setup(level: str, sentry_dsn: str = "", environment: str = "production") -> None:
    handler = logging.StreamHandler(sys.stdout)
    handler.addFilter(_RequestIdFilter())
    handler.setFormatter(
        logging.Formatter("%(asctime)s %(levelname)s [%(request_id)s] %(name)s: %(message)s")
    )
    root = logging.getLogger()
    root.handlers[:] = [handler]
    root.setLevel(level.upper())
    for noisy in ("httpx", "httpcore", "urllib3"):
        logging.getLogger(noisy).setLevel(logging.WARNING)  # URLs carry signed tokens
    if sentry_dsn:
        try:
            import sentry_sdk

            sentry_sdk.init(
                dsn=sentry_dsn,
                environment=environment,
                traces_sample_rate=0.0,
                send_default_pii=False,
            )
        except ImportError:
            logging.getLogger(__name__).warning("SENTRY_DSN is set but sentry-sdk is not installed")
