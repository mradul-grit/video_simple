FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1

RUN apt-get update && apt-get install -y --no-install-recommends \
    ffmpeg \
    fontconfig \
    fonts-dejavu-core \
    libgomp1 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY pyproject.toml ./
COPY app ./app
# Database migrations: the API runs `alembic upgrade head` at start (production has no source mount).
COPY alembic.ini ./
COPY migrations ./migrations
# Optional dependency groups. The worker adds "ai" (faster-whisper); the API does not need it.
ARG EXTRAS=dev
RUN pip install --upgrade pip && pip install -e ".[${EXTRAS}]"

RUN useradd --create-home --uid 10001 storyforge \
    && mkdir -p /app/media_data \
    && chown -R storyforge /app/media_data
USER storyforge
EXPOSE 8000
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "2", "--proxy-headers"]
