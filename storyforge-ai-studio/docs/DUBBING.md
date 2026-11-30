# Voice cloning, dubbing and lip-sync

Status: dubbing (voice clone + translation + timed speech) is built. Lip-sync is designed here
and needs a GPU host and a licence check before it is built (see "Lip-sync").

## What the user gets

1. **Create my AI voice**: read one consent sentence aloud (about 10 s). That recording is the
   consent record and the voice sample.
2. **Dub this video**: pick a language. The app plays the video with the user's own voice
   speaking the translation, timed to the original sentences, with subtitles in the new
   language. Export works as usual.
3. **Lip-sync** (phase 2): the mouth is redrawn to match the new speech.

## Decision

Hybrid, matching architecture v2 (video stays on the phone; the cloud gets only audio):

| Step | Where | What | Why |
|---|---|---|---|
| Transcript | existing clip analysis | Sarvam Saaras v4 (or Whisper) | already done for cuts and subtitles |
| Translation | worker → Gemini (`gemini-3.5-flash-lite`) | one call per job, timing-aware | already used for editing; costs a fraction of a cent per video |
| Cloned speech | **GPU service** (`gpu/`) | Chatterbox Multilingual, MIT licence | open weights, commercial use allowed, 23 languages incl. Hindi, English, Spanish; zero-shot cloning from a few seconds |
| Timing and mix | worker (FFmpeg) | fit each sentence into its original slot, -14 LUFS | same loudness as the clean voice |
| Playback and export | phone (Media3) | the dub is one more aligned voice file per clip | the render plan already supports a voice file per clip, so preview and export need no new engine code |

The GPU service is a single stateless HTTP container. It runs on:

- a laptop CPU for development (slow, but real),
- a **serverless GPU** in production (scale to zero, billed per second; e.g. Modal, RunPod
  Serverless or Beam), or
- a rented GPU box once volume is steady.

Rejected:

- **Per-minute dubbing APIs** (ElevenLabs Dubbing, HeyGen, Rask): the costs grow with every
  minute and the voice data leaves for a third party.
- **XTTS-v2, F5-TTS, Fish Speech**: weights are under non-commercial licences.
- **Sarvam Bulbul**: good Indian-language TTS but no voice cloning.
- **Uploading the video for dubbing**: the voice track is enough; only lip-sync needs pixels.

### Cost (estimate, to measure after deployment)

Chatterbox is a 0.5B model. On an L4-class GPU (about USD 0.80 an hour on serverless hosts)
speech generates faster than real time, so a minute of dubbed speech should cost well under one
US cent of GPU time, plus a cold start (model load) when the service has been idle. Gemini
translation for a few minutes of speech is a fraction of a cent. These are estimates: measure
`X-Generation-Seconds` from the GPU service on the chosen GPU before setting prices.

## Safety and consent

- **Your own voice only.** A voice is created from a recording of the consent sentence in the
  user's chosen language. The server transcribes it and accepts it only if the sentence was
  actually said (fuzzy match, so accents and ASR slips pass). The recording, its transcript, the
  time and the matched score are stored as the consent record.
- **No uploads of other people's audio as a voice.** There is no "clone from a file" path.
- **Disclosure.** The editor labels dubbed audio "AI voice"; exports of dubbed videos should be
  marked as AI-altered when published (YouTube, Instagram and Facebook require this for
  realistic synthetic content). Chatterbox embeds Resemble's PerTh watermark in generated audio.
- **Deletion.** Deleting a voice removes its sample at once. Deleting the account removes all
  voices and dubs. Dub audio expires with the clip analysis retention (7 days by default).
- The GPU service stores nothing; it gets the reference audio and the text per request, behind a
  shared token, and is not reachable from the internet in development.

## Timing

Translations are usually longer or shorter than the original. The worker:

1. asks Gemini for a translation that fits each sentence's duration (a character budget per
   line from the target language's speaking rate),
2. gives each sentence a slot from its start to just before the next sentence (pauses are free
   room),
3. speeds a sentence up by at most 1.3x when it is still too long, then trims the last few
   hundred milliseconds with a fade as a last resort, and
4. places each sentence at its original start, so the dub follows the video's cuts, captions
   and pictures exactly.

The result is one audio file per clip, the same length as the clip, so cuts made in the editor
apply to the dub exactly as they do to the clean voice.

## Lip-sync (phase 2)

Designed, not built: it needs a CUDA GPU (none in the dev machine) and a licence decision.

- **Model**: MuseTalk 1.5 (code MIT; edits a 256x256 mouth region in real time on a V100-class
  GPU) is the first choice; LatentSync 1.6 (Apache-2.0, 512x512, sharper, needs about 18 GB of
  VRAM and is much slower) is the quality option. Wav2Lip is excluded (non-commercial weights).
- **Licences to confirm before launch**: MuseTalk's weight licence is questioned in its own
  issue tracker; LatentSync's default face detector uses InsightFace weights that are
  non-commercial and must be replaced (for example by MediaPipe face landmarks, Apache-2.0).
- **Privacy-preserving shape**: the phone already finds the face (ML Kit). For sit-down videos
  the face barely moves, so the phone uploads only a square face crop (about 512x512, a few MB
  per minute), never the whole video. The GPU returns the re-synced crop; the phone composites
  it back over the original frames (Media3 video compositor with a second sequence), so export
  quality and the rest of the frame are untouched.
- **Consent**: lip-sync gets its own one-time consent, because it uploads pixels.

## Operating it

- `docker compose --profile dub up -d gpu dub-worker` starts the GPU service (CPU build) and the
  dubbing worker locally.
- Production: build `gpu/Dockerfile` with `--build-arg TORCH_INDEX=https://download.pytorch.org/whl/cu124`,
  deploy it to the GPU host, and set `DUB_GPU_URL` and `DUB_GPU_TOKEN` for the dub worker.
- `DUB_PROVIDER=mock` gives labelled demo output (tones instead of speech) for tests.
