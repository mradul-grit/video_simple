from celery import Celery

from app.config import settings

celery_app = Celery(
    "storyforge",
    broker=settings.redis_url,
    backend=settings.redis_url,
    include=["app.workers.tasks", "app.workers.clip_tasks", "app.workers.dub_tasks"],
)
celery_app.conf.update(
    task_serializer="json",
    accept_content=["json"],
    result_serializer="json",
    task_acks_late=True,
    worker_prefetch_multiplier=1,
    task_track_started=True,
    timezone="UTC",
    enable_utc=True,
    # Clip analysis has its own queue so a long story or render job never blocks it.
    task_routes={
        "app.workers.clip_tasks.run_clip_analysis": {"queue": "clips"},
        "app.workers.clip_tasks.purge_expired_clip_jobs": {"queue": "clips"},
        "app.workers.clip_tasks.run_project_ai": {"queue": "clips"},
        # Dubbing waits on the GPU service for minutes; its own queue and worker keep analysis fast.
        "app.workers.dub_tasks.verify_voice": {"queue": "dub"},
        "app.workers.dub_tasks.run_dub": {"queue": "dub"},
    },
    beat_schedule={
        "purge-expired-clip-jobs": {
            "task": "app.workers.clip_tasks.purge_expired_clip_jobs",
            "schedule": 3600.0,
        },
    },
)
