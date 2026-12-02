# StoryForge GPU service (voice-cloned speech and AI video sharpening).
#   CPU (development):  docker build -t storyforge-gpu ./gpu
#   NVIDIA GPU:         docker build -t storyforge-gpu --build-arg TORCH_INDEX=https://download.pytorch.org/whl/cu124 ./gpu
# Model weights download from Hugging Face on first use into /models (mount a volume there).
FROM python:3.11-slim

ARG TORCH_INDEX=https://download.pytorch.org/whl/cpu
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 \
    HF_HOME=/models/huggingface PIP_NO_CACHE_DIR=1

RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg libsndfile1 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /srv
COPY requirements.txt .
# torch first, from the index that matches the hardware; chatterbox-tts pins torch 2.6.0.
RUN pip install torch==2.6.0 torchaudio==2.6.0 --index-url ${TORCH_INDEX} \
    && pip install -r requirements.txt

COPY app.py enhance.py .
RUN useradd --create-home gpu && mkdir -p /models && chown gpu /models
USER gpu
EXPOSE 8100
CMD ["uvicorn", "app:app", "--host", "0.0.0.0", "--port", "8100"]
