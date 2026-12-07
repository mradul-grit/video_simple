from __future__ import annotations

from functools import lru_cache

from pydantic import model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

_DEV_SECRETS = {
    "local_dev_insecure_secret_change_in_production",
    "dev_insecure_secret_change_before_any_deployment",
    "",
}

LINE_PRIORITIES_PER_DAY_FLOOR = 3


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore", case_sensitive=False)

    app_env: str = "production"  # development must be chosen on purpose (APP_ENV=development)
    app_name: str = "StoryForge AI Studio"
    api_v1_prefix: str = "/api/v1"
    log_level: str = "INFO"

    # Database
    database_url: str = (
        "postgresql+psycopg://storyforge:storyforge_dev_only@localhost:5433/storyforge"
    )
    redis_url: str = "redis://localhost:6380/0"

    # Storage
    storage_backend: str = "local"
    local_storage_root: str = "./media_data"
    storage_signing_secret: str = "local_dev_insecure_secret_change_in_production"

    # Canonical edit manifest schema; empty = search next to backend/ and the repo root
    manifest_schema_path: str = ""

    # Upload / processing safeguards
    max_upload_bytes: int = 1_073_741_824  # 1 GB
    max_video_duration_seconds: int = 900  # 15 min
    signed_url_ttl_seconds: int = 300
    default_media_retention_days: int = 7
    max_concurrent_jobs_per_user: int = 1
    ffprobe_timeout_seconds: int = 60
    # TTF used to burn in captions; empty = first installed of captions.FONT_CANDIDATES
    caption_font_path: str = ""

    # Rate limiting (fixed window). Backend: redis (shared) or memory (tests, single process).
    rate_limit_enabled: bool = True
    rate_limit_backend: str = "redis"
    # Short-lived lookups (image search results). redis (shared) or memory (tests).
    cache_backend: str = "redis"

    # AI providers. "mock" = labelled demo output for development and tests, never real AI.
    # Real providers fail with an explicit error; they never fall back to demo output.
    transcription_provider: str = "mock"  # mock | faster_whisper
    whisper_model: str = "small"
    whisper_model_dir: str = ""  # models downloaded into <dir>/<name> are used offline
    whisper_device: str = "cpu"
    whisper_compute_type: str = "int8"
    whisper_cpu_threads: int = 0  # 0 = library default
    whisper_keep_fillers: bool = True  # prompt Whisper to keep "um"/"uh" for filler cuts
    whisper_vad_filter: bool = True  # skip non-speech (prevents words "heard" in silence/music)

    llm_provider: str = "mock"  # mock | ollama
    ollama_base_url: str = "http://localhost:11434"
    ollama_model: str = "llama3.2:3b"
    ollama_timeout_seconds: int = 300
    ollama_num_ctx: int = 4096  # prompts are ~500-1,500 tokens; output ~600
    story_window_segments: int = 60  # transcript segments per model call (long videos)
    # Editorial pass over a whole project (retakes, captions, images). Empty: use llm_provider.
    edit_llm_provider: str = ""  # gemini | ollama | mock | stand_in
    gemini_api_key: str = ""
    gemini_model: str = "gemini-3.5-flash-lite"
    # Cloud speech-to-text for Indian languages (TRANSCRIPTION_PROVIDER=sarvam).
    sarvam_api_key: str = ""
    sarvam_model: str = "saaras:v4"
    # Supabase Auth (real accounts). The URL is enough to verify tokens; the publishable key is
    # public and handed to the app. The secret key is used for one thing only: removing the
    # sign-in account when a user deletes their account (Auth admin API).
    supabase_url: str = ""
    supabase_publishable_key: str = ""
    supabase_secret_key: str = ""
    # Dubbing (docs/DUBBING.md). Voice: "gpu" = the StoryForge GPU service, "mock" = demo tones.
    # Translator: "gemini" or "mock"; empty = Gemini when its key is set.
    dub_provider: str = "mock"
    dub_translator: str = ""
    dub_gpu_url: str = ""
    dub_gpu_token: str = ""
    dub_gpu_timeout_seconds: int = 300
    max_voices_per_user: int = 3
    # Limits on paid or heavy work per user (app.services.quota).
    max_active_clip_jobs: int = 30
    max_clip_jobs_per_day: int = 300
    max_active_project_ai: int = 3
    max_project_ai_per_day: int = 60
    max_active_dubs: int = 2
    max_dubs_per_day: int = 20
    # Line_Priorities (style matching): its own per-user bucket, apart from max_project_ai_*.
    max_active_line_priorities: int = 2
    max_line_priorities_per_day: int = 5  # never below LINE_PRIORITIES_PER_DAY_FLOOR
    # Server-wide daily budget for editorial AI calls (ProjectAiJob + LinePriorityJob) and the
    # flat per-call estimate used to count against it. 0 disables the cap.
    ai_daily_spend_cap_usd: float = 5.0
    gemini_cost_per_call_usd: float = 0.002
    # Back-pressure for Line_Priorities (AI_BUSY). The wait is estimated from the database as
    # (queued + running jobs, all users) x the seconds one job holds the worker. Above the
    # limit the API answers 429 AI_BUSY instead of queueing. Defaults: 5 s x 13 jobs = 65 s > 60 s,
    # so a request is refused when 13 or more jobs are already ahead of it (12 ahead = 60 s, ok).
    line_priorities_seconds_per_job: float = 5.0
    line_priorities_busy_wait_seconds: int = 60
    # EDIT_LLM_PROVIDER=stand_in (load test only): comma-separated seconds, the waiting times
    # measured on real Gemini calls. Each stand-in call sleeps for one value picked at random.
    stand_in_latencies_seconds: str = ""
    # AI video sharpening (docs/ENHANCEMENT.md). "gpu" = the GPU service, "demo" = a labelled
    # stand-in (classical scaling) for development, "off" = not offered.
    enhance_provider: str = "off"
    enhance_gpu_url: str = ""  # empty: the dubbing GPU service
    enhance_gpu_token: str = ""  # empty: the dubbing GPU token
    enhance_gpu_timeout_seconds: int = 900
    enhance_piece_seconds: float = 6.0
    max_enhance_seconds: int = 300  # per clip
    max_enhance_minutes_per_day: int = 20  # per user
    max_active_enhances: int = 2
    enhance_result_hours: int = 24  # the phone downloads it; then it is deleted
    stuck_enhance_minutes: int = 120
    # A job still queued/running after this long is failed by the reaper.
    stuck_clip_job_minutes: int = 45
    stuck_project_ai_minutes: int = 30
    stuck_line_priorities_minutes: int = 30
    stuck_dub_minutes: int = 60
    stuck_voice_minutes: int = 15
    # Operations
    sentry_dsn: str = ""
    internal_health_token: str = ""  # enables /health/internal
    legacy_api_enabled: bool | None = None  # the v1 server-side editor; None = development only
    db_pool_size: int = 10
    db_max_overflow: int = 20

    visual_search_provider: str = "openverse"
    image_generation_provider: str = "disabled"
    comfyui_base_url: str = "http://localhost:8188"

    # Optional object storage (S3-compatible) — server-side only
    s3_endpoint_url: str = ""
    s3_region: str = "ap-south-1"
    s3_bucket: str = ""
    s3_access_key_id: str = ""
    s3_secret_access_key: str = ""
    s3_force_path_style: bool = False

    # Optional provider keys (server-side only — never in mobile)
    pixabay_api_key: str = ""
    pexels_api_key: str = ""

    # Auth (dev-only stub until Phase 6)
    dev_auth_enabled: bool = True
    secret_key: str = "dev_insecure_secret_change_before_any_deployment"
    algorithm: str = "HS256"
    access_token_expire_minutes: int = 60 * 24  # 24 h

    @model_validator(mode="after")
    def _refuse_dev_secrets_outside_development(self) -> Settings:
        """Signing keys must be real secrets anywhere but a developer machine."""
        if self.app_env != "development":
            weak = [
                name
                for name in ("secret_key", "storage_signing_secret")
                if getattr(self, name) in _DEV_SECRETS or len(getattr(self, name)) < 32
            ]
            if weak:
                raise ValueError(
                    f"APP_ENV={self.app_env} needs strong values for: {', '.join(weak).upper()}"
                )
        return self

    @model_validator(mode="after")
    def _keep_line_priorities_above_floor(self) -> Settings:
        """A tester must always get at least 3 style matches a day (Req 21.2)."""
        if self.max_line_priorities_per_day < LINE_PRIORITIES_PER_DAY_FLOOR:
            self.max_line_priorities_per_day = LINE_PRIORITIES_PER_DAY_FLOOR
        return self

    @property
    def legacy_enabled(self) -> bool:
        return (
            self.app_env == "development"
            if self.legacy_api_enabled is None
            else self.legacy_api_enabled
        )


@lru_cache
def get_settings() -> Settings:
    return Settings()


settings = get_settings()
