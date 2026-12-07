from celery import Celery

from app.config import settings

celery_app = Celery(
    "storyforge",
    broker=settings.redis_url,
    backend=settings.redis_url,
    include=[
        "app.workers.tasks",
        "app.workers.clip_tasks",
        "app.workers.dub_tasks",
        "app.workers.enhance_tasks",
        "app.workers.maintenance",
    ],
)
celery_app.conf.update(
    task_serializer="json",
    accept_content=["json"],
    result_serializer="json",
    task_acks_late=True,
    # A worker killed mid-task (out of memory) re-queues the task instead of losing it silently.
    task_reject_on_worker_lost=True,
    worker_prefetch_multiplier=1,
    task_track_started=True,
    timezone="UTC",
    enable_utc=True,
    # No task may run for ever: soft limit raises inside the task, hard limit kills it.
    task_soft_time_limit=1500,
    task_time_limit=1800,
    # Redis redelivers an unacknowledged task after this long; it must exceed the longest task.
    broker_transport_options={"visibility_timeout": 3 * 3600},
    result_expires=3600,
    broker_connection_retry_on_startup=True,
    # Each kind of work has its own queue and worker, so a long dub or render never blocks analysis.
    task_routes={
        "app.workers.clip_tasks.run_clip_analysis": {"queue": "clips"},
        "app.workers.clip_tasks.run_project_ai": {"queue": "clips"},
        "app.workers.clip_tasks.run_line_priorities": {"queue": "clips"},
        "app.workers.dub_tasks.verify_voice": {"queue": "voice"},
        "app.workers.dub_tasks.run_dub": {"queue": "dub"},
        "app.workers.enhance_tasks.run_enhance": {"queue": "enhance"},
        "app.workers.clip_tasks.purge_expired_clip_jobs": {"queue": "celery"},
        "app.workers.maintenance.reap_stuck_jobs": {"queue": "celery"},
        "app.workers.maintenance.purge_expired": {"queue": "celery"},
        "app.workers.maintenance.heartbeat": {"queue": "celery"},
    },
    beat_schedule={
        "purge-expired-clip-jobs": {
            "task": "app.workers.clip_tasks.purge_expired_clip_jobs",
            "schedule": 3600.0,
        },
        "purge-expired": {"task": "app.workers.maintenance.purge_expired", "schedule": 3600.0},
        "reap-stuck-jobs": {"task": "app.workers.maintenance.reap_stuck_jobs", "schedule": 300.0},
        "heartbeat": {"task": "app.workers.maintenance.heartbeat", "schedule": 60.0},
    },
)
