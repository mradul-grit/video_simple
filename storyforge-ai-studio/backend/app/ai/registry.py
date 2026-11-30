"""Pick providers from settings. An unknown name is a configuration error, never a demo fallback."""

from __future__ import annotations

from typing import Any

from app.ai.base import ProviderError, StoryAnalysisProvider, TranscriptionProvider
from app.ai.story import DemoStoryAnalyser, OllamaStoryAnalyser
from app.ai.transcription import DemoTranscriber, FasterWhisperTranscriber


def get_transcriber(settings: Any) -> TranscriptionProvider:
    name = settings.transcription_provider
    if name == "mock":
        return DemoTranscriber()
    if name == "sarvam":
        from app.ai.sarvam import SarvamTranscriber

        return SarvamTranscriber(settings.sarvam_api_key, settings.sarvam_model)
    if name == "faster_whisper":
        return FasterWhisperTranscriber(
            settings.whisper_model,
            model_dir=settings.whisper_model_dir,
            device=settings.whisper_device,
            compute_type=settings.whisper_compute_type,
            cpu_threads=settings.whisper_cpu_threads,
            keep_fillers=settings.whisper_keep_fillers,
            vad_filter=settings.whisper_vad_filter,
        )
    raise ProviderError(
        str(name or "transcription"),
        "AI_NOT_CONFIGURED",
        f"Unknown transcription provider '{name}'.",
    )


def get_story_analyser(settings: Any) -> StoryAnalysisProvider:
    name = settings.llm_provider
    if name == "mock":
        return DemoStoryAnalyser()
    if name == "ollama":
        return OllamaStoryAnalyser(
            settings.ollama_base_url,
            settings.ollama_model,
            timeout_seconds=settings.ollama_timeout_seconds,
            num_ctx=settings.ollama_num_ctx,
            window_segments=settings.story_window_segments,
        )
    raise ProviderError(
        str(name or "story"), "AI_NOT_CONFIGURED", f"Unknown story provider '{name}'."
    )
