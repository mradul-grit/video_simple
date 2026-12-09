"""Load test for POST /line-priorities-jobs (reference-style-edit, Requirement 21.4 - 21.8, 21.11).

What it does (run from storyforge-ai-studio, against a STAGING server only):

 1. Refuses to run when the target is the production host (see PRODUCTION_HOSTS).
 2. Seeds 100 test users and one finished clip job each, inside the api container (the same
    token function as dev-login, so it also works when APP_ENV=production on staging; the HTTP
    dev-login is limited to 10 per minute per IP and would take 10 minutes for 100 users).
 3. Real phase: 30 requests with the real Gemini provider. The measured waiting times
    (provenance.seconds) are kept.
 4. Stand-in phase: the other 270 requests with EDIT_LLM_PROVIDER=stand_in, which sleeps for the
    measured Gemini waiting times. 300 requests in all, 3 per user, spread over one simulated
    day (compressed to --sim-seconds) with a burst of 30 requests inside 60 seconds.
 5. Polls every job to the end, samples `docker stats` memory and /health/ready latency every
    5 seconds, and checks the targets below.
 6. Writes a JSON result and a markdown block for docs/AI_EVALUATION.md.

Targets (Requirement 21): at least 95% of requests answered within 60 s; every request answered
within 120 s or with a failure flag that says a retry can succeed; no request lost; memory at or
below 1.6 GB; health check within 1 s throughout.

"Answered" means the job reached completed, or failed with retryable=true, or the POST was
refused with the AI_BUSY flag (429, retryable, "try again in N seconds", Requirement 21.9).
The JSON also gives the stricter share of requests that completed within 60 s.

Switching the provider needs the compose files on the staging host. By default the harness
recreates the two Celery workers itself (--provider-switch auto, using
docker-compose.loadtest.yml). Use --provider-switch manual to be told when to switch by hand.
GEMINI_API_KEY must be set on the staging host for the real phase.

Usage:
    # Plan only: nothing is sent.
    python scripts/run-line-priorities-load-test.py --base-url https://staging.example.com --dry-run
    # Docker on this machine:
    python scripts/run-line-priorities-load-test.py --base-url http://localhost:8000
    # Docker on a staging host over ssh:
    python scripts/run-line-priorities-load-test.py --base-url https://staging.example.com \
        --ssh "ssh ubuntu@staging.example.com" --compose-dir /srv/storyforge \
        --server-size "1 x 2 GB (API + Celery workers)"

Exit code 0 when every target is met, 1 when one is missed, 2 for a refused or failed run.
"""

from __future__ import annotations

import argparse
import json
import os
import random
import re
import shlex
import socket
import statistics
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import asdict, dataclass, field
from datetime import UTC, datetime
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

import httpx

# The live server. The harness refuses these names and any name that resolves to these addresses.
PRODUCTION_HOSTS = {"13-235-199-65.sslip.io", "13.235.199.65"}
PRODUCTION_IPS = {"13.235.199.65"}

API = "/api/v1"
MEMORY_LIMIT_MIB = 1.6 * 1024
ANSWER_SECONDS = 60.0
HARD_SECONDS = 120.0
HEALTH_SECONDS = 1.0
SAMPLE_EVERY = 5.0
EMAIL_DOMAIN = "loadtest.storyforge.invalid"
PROJECT_ID = "loadtest-project"

SEED_SCRIPT = r'''
import json, sys, uuid
from datetime import UTC, datetime, timedelta
from app.api.deps import create_dev_token
from app.db.base import SessionLocal
from app.db.models import ClipJob, ClipJobStatus, User

spec = json.load(sys.stdin)
db = SessionLocal()
out = {}
now = datetime.now(UTC)
for email in spec["emails"]:
    user = db.query(User).filter(User.email == email).first()
    if user is None:
        user = User(id=str(uuid.uuid4()), email=email, display_name=email.split("@")[0])
        db.add(user)
        db.commit()
    clip = ClipJob(
        owner_id=user.id, client_project_id=spec["project_id"], client_clip_id="lt-clip",
        declared_duration_seconds=60.0, status=ClipJobStatus.completed, stage="completed",
        progress=100, result={"segments": [
            {"start": i * 3.0, "end": i * 3.0 + 2.5,
             "text": "Load test line number %d with a few spoken words." % (i + 1)}
            for i in range(spec["segments"])]},
        completed_at=now, expires_at=now + timedelta(days=1),
    )
    db.add(clip)
    db.commit()
    out[email] = {"token": create_dev_token(user.id, user.email), "clip_job_id": clip.id}
print(json.dumps(out))
'''

CLEANUP_SCRIPT = r'''
import json, sys
from app.db.base import SessionLocal
from app.db.models import User

spec = json.load(sys.stdin)
db = SessionLocal()
n = db.query(User).filter(User.email.like("%@" + spec["domain"])).delete(synchronize_session=False)
db.commit()
print(json.dumps({"deleted_users": n}))
'''


class Refused(Exception):
    """The run must not start (production target, bad options)."""


# --------------------------------------------------------------------------- production guard


def check_not_production(base_url: str, *extra_texts: str, resolve: bool = True) -> None:
    host = (urlparse(base_url).hostname or "").lower()
    if not host:
        raise Refused(f"Cannot read a host name from {base_url!r}.")
    blocked = set(PRODUCTION_HOSTS) | {
        h.strip().lower()
        for h in os.environ.get("STORYFORGE_PRODUCTION_HOSTS", "").split(",")
        if h.strip()
    }
    if host in blocked:
        raise Refused(f"{host} is the production server. The load test only runs on staging.")
    for text in extra_texts:
        for h in blocked:
            if h and h in (text or "").lower():
                raise Refused(f"{h} (production) appears in the ssh or compose options.")
    if resolve:
        try:
            addrs = {i[4][0] for i in socket.getaddrinfo(host, None)}
        except OSError:
            return
        bad = addrs & (PRODUCTION_IPS | {h for h in blocked if re.fullmatch(r"[\d.]+", h)})
        if bad:
            raise Refused(f"{host} resolves to the production address {sorted(bad)[0]}.")


# --------------------------------------------------------------------------- plan


@dataclass
class Planned:
    index: int
    phase: str  # "real" | "stand_in"
    user: int
    at: float  # seconds from the start of the phase
    burst: bool = False


def build_plan(
    *,
    users: int = 100,
    total: int = 300,
    burst: int = 30,
    real: int = 30,
    sim_seconds: float = 900.0,
    real_spread: float = 120.0,
    seed: int = 1,
) -> list[Planned]:
    """300 requests, `total // users` per user. The first `real` (distinct users) use Gemini.

    The stand-in phase spreads its requests over `sim_seconds` (one simulated day) and puts
    `burst` of them, from distinct users, inside one 60 second window in the middle.
    """
    if total % users:
        raise Refused("--total must be a multiple of --users (each user sends the same number).")
    per_user = total // users
    if real > users or burst > users:
        raise Refused("--real and --burst cannot exceed --users (distinct users).")
    if total - real < burst:
        raise Refused("The stand-in phase must be large enough to hold the burst.")
    rng = random.Random(seed)
    # Real phase: one request from each of `real` distinct users.
    real_users = rng.sample(range(users), real)
    left = {u: per_user for u in range(users)}
    for u in real_users:
        left[u] -= 1
    stand_users = [u for u, n in left.items() for _ in range(n)]
    rng.shuffle(stand_users)
    burst_users = rng.sample(sorted(set(stand_users)), burst)
    for u in burst_users:
        stand_users.remove(u)
    plan: list[Planned] = []
    for u in real_users:
        plan.append(Planned(0, "real", u, rng.uniform(0, real_spread)))
    window_start = max(0.0, sim_seconds / 2 - 30)
    for u in burst_users:
        plan.append(Planned(0, "stand_in", u, window_start + rng.uniform(0, 60), True))
    for u in stand_users:
        plan.append(Planned(0, "stand_in", u, rng.uniform(0, sim_seconds)))
    plan.sort(key=lambda p: (p.phase != "real", p.at))
    for i, p in enumerate(plan):
        p.index = i
    return plan


# --------------------------------------------------------------------------- docker access


@dataclass
class Docker:
    ssh: str = ""
    compose_dir: str = "."
    compose_files: list[str] = field(default_factory=lambda: ["docker-compose.yml"])

    def _compose(self) -> list[str]:
        args = ["docker", "compose"]
        for f in self.compose_files:
            args += ["-f", f]
        return args

    def run(
        self,
        args: list[str],
        *,
        stdin: str | None = None,
        env: dict[str, str] | None = None,
        timeout: float = 600,
    ) -> str:
        if self.ssh:
            prefix = "".join(f"{k}={shlex.quote(v)} " for k, v in (env or {}).items())
            remote = f"cd {shlex.quote(self.compose_dir)} && {prefix}{shlex.join(args)}"
            cmd, cwd, full_env = [*shlex.split(self.ssh), remote], None, None
        else:
            cmd, cwd = args, self.compose_dir
            full_env = {**os.environ, **(env or {})}
        done = subprocess.run(
            cmd, input=stdin, capture_output=True, text=True, timeout=timeout, cwd=cwd, env=full_env
        )
        if done.returncode != 0:
            raise RuntimeError(f"{shlex.join(args)} failed: {done.stderr.strip()[:500]}")
        return done.stdout

    def _exec_python(self, script: str, payload: dict) -> dict:
        # The script reads its options from stdin as JSON, so it is passed with -c.
        out = self.run(
            [*self._compose(), "exec", "-T", "api", "python", "-c", script],
            stdin=json.dumps(payload),
        )
        return json.loads(out.strip().splitlines()[-1])

    def stats_mib(self) -> float:
        out = self.run(["docker", "stats", "--no-stream", "--format", "{{.Name}}|{{.MemUsage}}"])
        return sum_memory_mib(out)

    def set_provider(self, provider: str, latencies: list[float]) -> None:
        env = {
            "EDIT_LLM_PROVIDER": provider,
            "STAND_IN_LATENCIES_SECONDS": ",".join(f"{x:.2f}" for x in latencies),
        }
        files = [*self.compose_files, "docker-compose.loadtest.yml"]
        args = ["docker", "compose"]
        for f in files:
            args += ["-f", f]
        self.run([*args, "up", "-d", "--force-recreate", "worker", "clips-worker"], env=env)


_UNITS = {"b": 1 / 1048576, "kib": 1 / 1024, "kb": 1000 / 1048576, "mib": 1.0,
          "mb": 1e6 / 1048576, "gib": 1024.0, "gb": 1e9 / 1048576}  # fmt: skip


def parse_mem_mib(text: str) -> float:
    """'123.4MiB / 1.94GiB' -> 123.4 (the used part, in MiB)."""
    m = re.match(r"\s*([\d.]+)\s*([A-Za-z]+)", text.split("/")[0])
    if not m or m.group(2).lower() not in _UNITS:
        raise ValueError(f"Cannot read memory from {text!r}")
    return float(m.group(1)) * _UNITS[m.group(2).lower()]


def sum_memory_mib(docker_stats_output: str) -> float:
    total = 0.0
    for line in docker_stats_output.splitlines():
        if "|" in line:
            total += parse_mem_mib(line.split("|", 1)[1])
    return total


# --------------------------------------------------------------------------- one request


@dataclass
class Outcome:
    index: int
    phase: str
    user: int
    burst: bool
    kind: str = "pending"  # completed | failed | refused | lost | error
    seconds: float | None = None  # POST sent -> answer seen
    http_status: int | None = None
    error_code: str | None = None
    retryable: bool = False
    provider: str | None = None
    ai_seconds: float | None = None
    detail: str | None = None

    @property
    def answered_retryable(self) -> bool:
        return self.kind in ("failed", "refused") and self.retryable


def run_request(
    client: httpx.Client, p: Planned, account: dict, max_wait: float, poll: float = 2.0
) -> Outcome:
    o = Outcome(p.index, p.phase, p.user, p.burst)
    h = {"Authorization": f"Bearer {account['token']}"}
    t0 = time.monotonic()
    try:
        r = client.post(
            f"{API}/line-priorities-jobs",
            headers=h,
            json={"client_project_id": PROJECT_ID, "clip_job_ids": [account["clip_job_id"]]},
        )
        o.http_status = r.status_code
        if r.status_code == 429 or r.status_code >= 400:
            body = r.json() if r.headers.get("content-type", "").startswith("application/json") else {}
            d = body.get("detail", body) if isinstance(body, dict) else {}
            d = d if isinstance(d, dict) else {"message": str(d)}
            o.error_code = d.get("code") or f"HTTP_{r.status_code}"
            o.retryable = bool(d.get("retryable")) and o.error_code == "AI_BUSY"
            o.kind = "refused" if r.status_code == 429 else "error"
            o.detail = str(d.get("message", ""))[:200]
            o.seconds = time.monotonic() - t0
            return o
        job = r.json()
        while job["status"] in ("queued", "running"):
            if time.monotonic() - t0 > max_wait:
                o.kind, o.seconds, o.detail = "lost", time.monotonic() - t0, "still pending"
                return o
            time.sleep(poll)
            g = client.get(f"{API}/line-priorities-jobs/{job['id']}", headers=h)
            if g.status_code == 404:
                o.kind, o.seconds, o.detail = "lost", time.monotonic() - t0, "job disappeared"
                return o
            g.raise_for_status()
            job = g.json()
        o.seconds = time.monotonic() - t0
        o.kind = "completed" if job["status"] == "completed" else "failed"
        o.error_code, o.retryable = job.get("error_code"), bool(job.get("retryable"))
        prov = job.get("provenance") or {}
        o.provider = prov.get("name")
        o.ai_seconds = prov.get("seconds")
        if o.kind == "completed" and prov.get("is_demo") and p.phase == "real":
            o.detail = "demo provider answered"
    except (httpx.HTTPError, ValueError, KeyError) as exc:
        o.kind, o.seconds, o.detail = "error", time.monotonic() - t0, f"{type(exc).__name__}: {exc}"
    return o


# --------------------------------------------------------------------------- sampling


class Sampler:
    """Every 5 s: memory from `docker stats` and /health/ready latency (two threads)."""

    def __init__(self, client: httpx.Client, docker: Docker | None, base_url: str) -> None:
        self.client, self.docker, self.base_url = client, docker, base_url
        self.memory: list[tuple[float, float]] = []  # (t, MiB)
        self.health: list[tuple[float, float, bool]] = []  # (t, seconds, ok)
        self.memory_errors: list[str] = []
        self._stop = threading.Event()
        self._threads: list[threading.Thread] = []
        self._t0 = time.monotonic()

    def start(self) -> None:
        self._t0 = time.monotonic()
        self._threads = [threading.Thread(target=self._health, daemon=True)]
        if self.docker is not None:
            self._threads.append(threading.Thread(target=self._memory, daemon=True))
        for t in self._threads:
            t.start()

    def stop(self) -> None:
        self._stop.set()
        for t in self._threads:
            t.join(timeout=30)

    def _loop(self, fn: Any) -> None:
        while not self._stop.is_set():
            started = time.monotonic()
            fn()
            self._stop.wait(max(0.0, SAMPLE_EVERY - (time.monotonic() - started)))

    def _health(self) -> None:
        def one() -> None:
            t = time.monotonic()
            try:
                r = self.client.get(f"{API}/health/ready", timeout=10)
                ok = r.status_code == 200
            except httpx.HTTPError:
                ok = False
            self.health.append((t - self._t0, time.monotonic() - t, ok))

        self._loop(one)

    def _memory(self) -> None:
        def one() -> None:
            try:
                assert self.docker is not None
                self.memory.append((time.monotonic() - self._t0, self.docker.stats_mib()))
            except Exception as exc:  # keep sampling; the gap is reported
                self.memory_errors.append(str(exc)[:200])

        self._loop(one)


# --------------------------------------------------------------------------- evaluation


def pct(n: int, d: int) -> float:
    return round(100.0 * n / d, 1) if d else 0.0


def evaluate(
    outcomes: list[Outcome],
    memory: list[tuple[float, float]],
    health: list[tuple[float, float, bool]],
    *,
    expected: int,
    real_expected: int,
    memory_measured: bool = True,
) -> dict[str, Any]:
    n = len(outcomes)
    kinds: dict[str, int] = {}
    for o in outcomes:
        kinds[o.kind] = kinds.get(o.kind, 0) + 1

    def answered_within(o: Outcome, limit: float) -> bool:
        if o.seconds is None or o.seconds > limit:
            return False
        return o.kind == "completed" or o.answered_retryable

    within60 = sum(answered_within(o, ANSWER_SECONDS) for o in outcomes)
    completed60 = sum(o.kind == "completed" and (o.seconds or 1e9) <= ANSWER_SECONDS for o in outcomes)
    # Every request: answered in 120 s, or a retryable failure flag (a refusal or failed job).
    hard_bad = [
        o.index
        for o in outcomes
        if not (answered_within(o, HARD_SECONDS) or o.answered_retryable)
    ]
    lost = [o.index for o in outcomes if o.kind == "lost"] + (
        [-1] * max(0, expected - n)
    )
    secs = sorted(o.seconds for o in outcomes if o.kind == "completed" and o.seconds is not None)
    peak = max((m for _, m in memory), default=None)
    h_max = max((s for _, s, _ in health), default=None)
    h_fail = sum(1 for _, s, ok in health if not ok or s > HEALTH_SECONDS)
    real_ok = sum(
        1 for o in outcomes if o.phase == "real" and o.kind == "completed" and o.provider
        and o.provider != "stand_in" and o.detail != "demo provider answered"
    )  # fmt: skip
    checks = {
        "answered_within_60s_at_least_95pct": n > 0 and within60 * 100 >= 95 * expected,
        "every_request_within_120s_or_retryable_flag": not hard_bad and n >= expected,
        "no_request_lost": not lost,
        "memory_at_most_1_6_gb": memory_measured and peak is not None and peak <= MEMORY_LIMIT_MIB,
        "health_within_1s_throughout": bool(health) and h_fail == 0,
        "real_gemini_requests_at_least_30": real_ok >= real_expected,
        "300_requests_sent": n >= expected,
    }
    return {
        "requests": n,
        "outcomes": kinds,
        "answered_within_60s": within60,
        "answered_within_60s_pct": pct(within60, expected),
        "completed_within_60s_pct": pct(completed60, expected),
        "busy_refusals": sum(1 for o in outcomes if o.kind == "refused" and o.error_code == "AI_BUSY"),
        "other_refusals_or_errors": [
            {"index": o.index, "kind": o.kind, "code": o.error_code, "detail": o.detail}
            for o in outcomes
            if o.kind in ("error", "refused") and not o.answered_retryable
        ][:20],
        "failed_jobs": sum(1 for o in outcomes if o.kind == "failed"),
        "requests_over_limit_without_flag": hard_bad[:20],
        "lost_requests": lost[:20],
        "completed_seconds": {
            "p50": round(statistics.median(secs), 1) if secs else None,
            "p95": round(secs[min(len(secs) - 1, int(0.95 * len(secs)))], 1) if secs else None,
            "max": round(secs[-1], 1) if secs else None,
        },
        "real_gemini_completed": real_ok,
        "memory_peak_mib": round(peak, 1) if peak is not None else None,
        "memory_samples": len(memory),
        "health_max_seconds": round(h_max, 3) if h_max is not None else None,
        "health_samples": len(health),
        "health_bad_samples": h_fail,
        "checks": checks,
        "passed": all(checks.values()),
    }


def markdown_block(result: dict[str, Any]) -> str:
    ev, c = result["evaluation"], result["evaluation"]["checks"]
    mark = lambda ok: "pass" if ok else "FAIL"  # noqa: E731
    mem = ev["memory_peak_mib"]
    lines = [
        f"### Line_Priorities load test ({result['date']})",
        "",
        f"- Server: {result['server_size']} at {result['host']}; app version/commit: "
        f"{result['server_version']}.",
        f"- Requests: {ev['requests']} from {result['users']} users, {result['real_requests']} on "
        f"real Gemini, the rest on the stand-in with {len(result['stand_in_latencies'])} measured "
        f"waiting times; burst of {result['burst']} within 60 s; simulated day "
        f"{result['sim_seconds']:.0f} s.",
        "",
        "| Target (Requirement 21) | Result | Status |",
        "| --- | --- | --- |",
        f"| At least 95% answered within 60 s | {ev['answered_within_60s_pct']}% "
        f"({ev['completed_within_60s_pct']}% completed within 60 s; {ev['busy_refusals']} "
        f"AI_BUSY refusals) | {mark(c['answered_within_60s_at_least_95pct'])} |",
        f"| Every request within 120 s or a retryable flag | "
        f"{len(ev['requests_over_limit_without_flag'])} without | "
        f"{mark(c['every_request_within_120s_or_retryable_flag'])} |",
        f"| No request lost | {len(ev['lost_requests'])} lost | {mark(c['no_request_lost'])} |",
        f"| Memory at most 1.6 GB | peak {mem} MiB (limit {MEMORY_LIMIT_MIB:.0f} MiB) | "
        f"{mark(c['memory_at_most_1_6_gb'])} |",
        f"| Health check within 1 s | max {ev['health_max_seconds']} s over "
        f"{ev['health_samples']} samples | {mark(c['health_within_1s_throughout'])} |",
        f"| At least 30 real Gemini requests | {ev['real_gemini_completed']} completed | "
        f"{mark(c['real_gemini_requests_at_least_30'])} |",
        "",
        f"Completed request time: p50 {ev['completed_seconds']['p50']} s, "
        f"p95 {ev['completed_seconds']['p95']} s, max {ev['completed_seconds']['max']} s. "
        f"Outcomes: {json.dumps(ev['outcomes'])}.",
        f"Overall: **{'PASSED' if ev['passed'] else 'NOT PASSED'}**.",
        "",
    ]
    return "\n".join(lines)


# --------------------------------------------------------------------------- run


def phase(
    client: httpx.Client,
    items: list[Planned],
    accounts: list[dict],
    max_wait: float,
    log: Any,
) -> list[Outcome]:
    if not items:
        return []
    t0 = time.monotonic()
    futures = []
    with ThreadPoolExecutor(max_workers=min(len(items), 200)) as pool:
        for p in sorted(items, key=lambda x: x.at):
            delay = p.at - (time.monotonic() - t0)
            if delay > 0:
                time.sleep(delay)
            futures.append(pool.submit(run_request, client, p, accounts[p.user], max_wait))
        outcomes = [f.result() for f in futures]
    log(f"  phase done: {len(outcomes)} requests in {time.monotonic() - t0:.0f} s")
    return outcomes


def switch(args: argparse.Namespace, docker: Docker, provider: str, lat: list[float], log: Any):
    if args.provider_switch == "auto":
        log(f"Switching the Celery workers to EDIT_LLM_PROVIDER={provider} ...")
        docker.set_provider(provider, lat)
        time.sleep(args.settle_seconds)
    else:
        extra = f" STAND_IN_LATENCIES_SECONDS={','.join(f'{x:.2f}' for x in lat)}" if lat else ""
        input(
            f"Set EDIT_LLM_PROVIDER={provider}{extra} on the worker and clips-worker containers, "
            "recreate them, then press Enter ... "
        )


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawTextHelpFormatter)
    ap.add_argument("--base-url", required=True, help="staging server, e.g. https://staging.example.com")
    ap.add_argument("--users", type=int, default=100)
    ap.add_argument("--total", type=int, default=300)
    ap.add_argument("--burst", type=int, default=30)
    ap.add_argument("--real", type=int, default=30, help="requests on real Gemini (at least 30)")
    ap.add_argument("--sim-seconds", type=float, default=900.0, help="one simulated day, compressed")
    ap.add_argument("--real-spread", type=float, default=120.0)
    ap.add_argument("--max-wait", type=float, default=150.0, help="seconds before a job counts as lost")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--ssh", default="", help='e.g. "ssh ubuntu@host"; docker commands run there')
    ap.add_argument("--compose-dir", default=".", help="folder with the compose files (on the host)")
    ap.add_argument("--compose-files", default="docker-compose.yml,docker-compose.prod.yml")
    ap.add_argument("--provider-switch", choices=("auto", "manual"), default="auto")
    ap.add_argument("--settle-seconds", type=float, default=20.0)
    ap.add_argument("--latencies", default="", help="stand-in seconds, comma-separated, if the real phase gave none")
    ap.add_argument("--no-docker", action="store_true", help="skip docker stats (memory check then fails)")
    ap.add_argument("--server-size", default="not stated")
    ap.add_argument("--server-version", default="not stated")
    ap.add_argument("--out", default="load-test-result.json")
    ap.add_argument("--md-out", default="load-test-result.md")
    ap.add_argument("--keep-data", action="store_true", help="leave the test users in the database")
    ap.add_argument("--dry-run", action="store_true", help="check the target and print the plan only")
    args = ap.parse_args(argv)

    def log(msg: str) -> None:
        print(msg, flush=True)

    try:
        base = args.base_url.rstrip("/")
        check_not_production(base, args.ssh, args.compose_dir)
        if args.real < 30:
            raise Refused("Requirement 21.5 needs at least 30 real Gemini requests (--real >= 30).")
        plan = build_plan(
            users=args.users, total=args.total, burst=args.burst, real=args.real,
            sim_seconds=args.sim_seconds, real_spread=args.real_spread, seed=args.seed,
        )  # fmt: skip
    except Refused as exc:
        print(f"REFUSED: {exc}", file=sys.stderr)
        return 2

    real_items = [p for p in plan if p.phase == "real"]
    stand_items = [p for p in plan if p.phase == "stand_in"]
    log(f"Target {base}: {len(plan)} requests, {len({p.user for p in plan})} users, "
        f"{len(real_items)} real Gemini, {len(stand_items)} stand-in "
        f"({sum(p.burst for p in plan)} in the burst window).")  # fmt: skip
    if args.dry_run:
        log("Dry run: nothing sent.")
        return 0

    docker = Docker(
        ssh=args.ssh,
        compose_dir=args.compose_dir,
        compose_files=[f for f in args.compose_files.split(",") if f],
    )
    emails = [f"lt-{i:03d}@{EMAIL_DOMAIN}" for i in range(args.users)]
    started_at = datetime.now(UTC)
    sampler: Sampler | None = None
    outcomes: list[Outcome] = []
    stand_latencies: list[float] = []
    try:
        with httpx.Client(base_url=base, timeout=30) as client:
            log("Seeding users and finished clip jobs ...")
            seeded = docker._exec_python(
                SEED_SCRIPT, {"emails": emails, "project_id": PROJECT_ID, "segments": 20}
            )
            accounts = [seeded[e] for e in emails]
            sampler = Sampler(client, None if args.no_docker else docker, base)
            sampler.start()

            switch(args, docker, "gemini", [], log)
            log(f"Real phase: {len(real_items)} requests on Gemini ...")
            outcomes += phase(client, real_items, accounts, args.max_wait, log)
            stand_latencies = [
                o.ai_seconds for o in outcomes
                if o.kind == "completed" and o.ai_seconds and o.provider not in (None, "stand_in")
                and o.detail != "demo provider answered"
            ]  # fmt: skip
            if not stand_latencies and args.latencies:
                stand_latencies = [float(x) for x in args.latencies.split(",") if x.strip()]
            if not stand_latencies:
                log("No Gemini waiting times were measured and --latencies is empty: stop.")
                raise Refused("The real phase gave no waiting times for the stand-in.")

            switch(args, docker, "stand_in", stand_latencies, log)
            log(f"Stand-in phase: {len(stand_items)} requests over {args.sim_seconds:.0f} s ...")
            outcomes += phase(client, stand_items, accounts, args.max_wait, log)
            sampler.stop()
            ev = evaluate(
                outcomes, sampler.memory, sampler.health, expected=len(plan),
                real_expected=args.real, memory_measured=not args.no_docker,
            )  # fmt: skip
            if not args.keep_data:
                try:
                    docker._exec_python(CLEANUP_SCRIPT, {"domain": EMAIL_DOMAIN})
                except Exception as exc:
                    log(f"Warning: cleanup failed ({exc}); remove @{EMAIL_DOMAIN} users by hand.")
            try:
                if args.provider_switch == "auto":
                    switch(args, docker, "gemini", [], log)
            except Exception as exc:
                log(f"Warning: could not restore the workers' provider ({exc}).")
    except Refused as exc:
        print(f"REFUSED: {exc}", file=sys.stderr)
        return 2
    except Exception as exc:
        if sampler:
            sampler.stop()
        print(f"RUN FAILED: {type(exc).__name__}: {exc}", file=sys.stderr)
        return 2

    result = {
        "date": started_at.date().isoformat(),
        "started_at": started_at.isoformat(),
        "host": urlparse(base).hostname,
        "server_size": args.server_size,
        "server_version": args.server_version,
        "users": args.users,
        "real_requests": len(real_items),
        "burst": args.burst,
        "sim_seconds": args.sim_seconds,
        "stand_in_latencies": [round(x, 2) for x in stand_latencies],
        "evaluation": ev,
        "memory_samples_mib": [[round(t, 1), round(m, 1)] for t, m in sampler.memory],
        "health_samples": [[round(t, 1), round(s, 3), ok] for t, s, ok in sampler.health],
        "memory_errors": sampler.memory_errors[:10],
        "outcomes": [asdict(o) for o in outcomes],
    }
    Path(args.out).write_text(json.dumps(result, indent=2), encoding="utf-8")
    md = markdown_block(result)
    Path(args.md_out).write_text(md, encoding="utf-8")
    log(md)
    log(f"Wrote {args.out} and {args.md_out}. Paste the markdown into docs/AI_EVALUATION.md.")
    return 0 if ev["passed"] else 1


if __name__ == "__main__":
    sys.exit(main())
