# Video enhancement and super-resolution

What it does, how it was chosen, what it costs, and what has and has not been verified.

## What the user gets

| | Enhance picture (on the phone) | AI sharpen (cloud) |
|---|---|---|
| Where | Look > Enhance picture: Off / Natural / Strong | Look > AI sharpen, per clip |
| What | edge-preserving denoise + motion-gated temporal denoise + gated detail boost at the clip's size, contrast-adaptive sharpening (AMD FidelityFX RCAS) at the output size | Real-ESRGAN compact (realesr-general-x4v3) with temporal stabilisation, up to 2K |
| Phones | every phone (GLES shaders in the existing Media3 graph) | any phone: the work is on a GPU server |
| Cost | free | GPU time (estimate below) |
| Preview | live, identical to the export | the AI picture replaces the clip's picture everywhere |
| Data sent | nothing | the picture only (no sound), only the part the edit uses, after consent |

Export size: Standard / 1080p / 2K / 4K. 2K and 4K are offered only when a hardware H.264
encoder accepts the size (`MediaCodecList`); bitrate scales with pixels (12 Mbit/s at 1080x1920,
about 21 at 2K, 40 at 4K) and the AVC level goes to 5.1 above 1080p. The live preview stays at
1080p-class whatever the export size. "Hold: original" on the preview shows the unenhanced
picture for comparison.

The original footage is never changed: the AI picture is a separate file per clip
(`projects/<id>/enhance/`), used by the plan as the clip's video only (`sources[].video`, with
the offset of the part it covers), while the clip's own sound plays as before. A picture that no
longer covers the whole part of the clip the edit uses is not used (the original shows).

## How the approach was chosen

Benchmark: `tools/enhance_bench/bench.py` (run in the GPU service image, CPU), on real phone
footage. Two tests:

- **synthetic**: a 1080x1920 night clip from the phone (noisy, motion), degraded to 720x1280 +
  x264 CRF 26, enhanced back to 1080x1920 and scored against the original (PSNR, SSIM, LPIPS,
  temporal error).
- **real**: a 478x850 WhatsApp clip (heavily compressed, talking person, brick wall) to
  1080x1920; no ground truth, so detail (mean |Laplacian|), residual noise in flat areas,
  flicker in static areas, and the frames themselves.

Results (20 frames per crop; lower LPIPS / noise / flicker is better):

| Method | LPIPS person / grass | Real: detail face / bricks | Real: noise face | Real: flicker face | CPU s per input Mpx |
|---|---|---|---|---|---|
| bilinear (the app before) | 0.117 / 0.182 | 12.6 / 13.9 | 0.65 | 9.3 | 0.1 |
| lanczos | 0.095 / 0.163 | 16.0 / 18.0 | 0.95 | 9.9 | 0.1 |
| phone shader, Natural | 0.114 / 0.169 | 22.3 / 24.4 | 0.50 | 8.1 | (GPU shader) |
| phone shader, Strong | 0.137 / 0.189 | 27.1 / 29.2 | 0.69 | 8.0 | (GPU shader) |
| QuickSRNet-S (on-device AI candidate) | 0.092 / 0.145 | 20.6 / 24.1 | 0.98 | 9.8 | 6 |
| denoise + QuickSRNet-S | 0.106 / 0.162 | 19.3 / 22.0 | 0.29 | 7.9 | 8 |
| QuickSRNet-L | 0.096 / 0.147 | 21.1 / 25.7 | 1.00 | 9.9 | 40 |
| Real-ESRGAN compact | 0.126 / 0.199 | 30.8 / 37.9 | 1.28* | 9.2 | 50 |
| Real-ESRGAN compact + stabilisation | 0.128 / 0.203 | 30.4 / 37.5 | 1.19* | 8.3 | 50 |

\* Real-ESRGAN's "noise" is restored texture (brick grain, fabric), not grain: the frames show
it removes compression noise.

What the numbers and the frames say:

- On **real low-quality footage** Real-ESRGAN is far ahead: glasses, eyes, brick mortar lines
  and printed text come back, compression mush goes, faces stay natural (no invented features).
  Its full-reference scores on the synthetic test are worse only because the "ground truth" is a
  noisy night clip that it cleans; no method recovers motion blur.
- **QuickSRNet** (the model that runs on phone NPUs) wins LPIPS on the synthetic test but on real
  footage keeps the blockiness; after denoising it is softer than the shader pipeline. It would
  need a LiteRT runtime, NPU delegates (Qualcomm only) and per-frame GPU readback for a result
  that looks worse than the shader on the footage this app is for. Not shipped.
- The **shader pipeline** gives most of the visible on-phone gain at no cost, runs on every GPU
  and needs no new dependency. Strong goes as far as it can without halos; further looked harsh.
- **Real-ESRGAN on the phone** is not practical: about 1.2 million multiply-adds per input pixel,
  1.1 trillion per 720p frame; at the few hundred GFLOPS a phone GPU sustains in TFLite, that is
  2-4 s per frame, 1-2 hours per minute of video, with the phone hot. So low-end phones are
  never asked to run it, and neither are high-end ones.
- Per-frame models shimmer a little; blending each output with the previous one where the
  input did not change cut static-area flicker by about 10% (9.2 -> 8.3) at no visible cost.

Considered and not used:

| Option | Why not |
|---|---|
| BasicVSR++ / RealBasicVSR (Apache-2.0) | temporally better, 3-6x the compute; the upgrade path if GPU cost allows |
| NAFNet (MIT) deblur/denoise | heavy; trained on GoPro motion blur; the denoise part is covered |
| GFPGAN / CodeFormer face restoration | invent facial detail (identity drift); CodeFormer licence is non-commercial |
| Diffusion upscalers (Upscale-A-Video, etc.) | minutes of GPU per second of video |
| Per-minute commercial APIs | price per minute far above self-hosting at this volume, and the video leaves our control |

Licences: Real-ESRGAN code and weights BSD-3-Clause; QuickSRNet (AIMET model zoo) BSD-3-Clause;
FidelityFX RCAS MIT (attribution in `EnhanceEffect.kt`).

## How the cloud path works

```
phone: lossless cut of the used part, video track only (MediaExtractor -> MediaMuxer, no re-encode)
  -> POST /api/v1/enhance-jobs (consent: true)  -> one-use signed upload URL
  -> PUT upload                                 -> POST /start
worker (enhance queue, concurrency 1):
  probe (codec, <= 1080p, length) -> cut into ~6 s pieces on key frames (stream copy)
  -> each piece: GPU service POST /v1/enhance (Real-ESRGAN + stabilisation, display orientation,
     source timestamps kept, H.264 CRF 18 without B-frames); retried on its own on cold starts
  -> pieces joined by timestamp (PyAV) -> frame count and every timestamp checked against the
     upload -> stored -> upload deleted
phone: polls, downloads (size checked), plays it as the clip's picture, deletes the server copy.
```

Timing is exact, and was checked frame by frame on the phone (see Verified):

- The server keeps every source timestamp; the join anchors on the sharpened pieces' first
  frame, and the result is rejected if any frame is more than 2 ms off.
- The output has no B-frames, so presentation order is decode order and the file needs no edit
  list (Android's own extractor ignores edit lists; with B-frames the encoder shifts the start
  by the reorder delay). Set on the codec context: the `bf` option alone was not applied.
- The phone places the AI picture with the cut's real start to the microsecond (`startUs`; the
  plan carries 6 decimals). A millisecond offset was up to 1 ms early and dropped the frame
  just after a cut; the device test reproduces that and the checker catches it.
- Media3 keeps a clipped item's frames after its start and up to its end (measured: a frame
  exactly on the start is left out, one exactly on the end kept). The AI frames' times differ
  from the original's by a few microseconds of rounding, so the AI window is moved 10 us later:
  a frame exactly on a cut falls on the same side as in the original.
- Every download is probed on the phone before it is used, and its length goes into the plan.

Limits and safety: consent is recorded per job; 5 minutes per clip, 20 minutes a day per user, 2
at a time, 20 jobs an hour; inputs above 1080p are refused (nothing to gain); HDR clips are kept
on the phone (the model works in 8-bit SDR, the phone tone-maps); the GPU service needs a shared
token and never stores anything; signed upload and download links; the upload is deleted when
the job ends, the result when the phone has it (or after 24 h); stuck jobs are failed after 2 h
(10 h on CPU dev machines); account deletion removes all of it.

On the phone: jobs carry on when the editor closes, resume after a restart (an interrupted
upload is marked "Try again"), cancel works at every step and removes the server job, failures
say why and offer a retry when it can help.

## Cost

Measured on the development CPU (Ryzen 5 3500U): 27-42 s per 478x850 frame (27 s with nothing
else running).
Production needs a GPU; these are **estimates, not measurements** (no GPU account yet):

- Compute: 1.2M MAC per input pixel; an L4 (about 120 dense fp16 TFLOPS) at 25-40% utilisation
  does a 720p frame in 50-80 ms, a 478x850 frame in 20-35 ms.
- One minute of 30 fps 720p: 1,800 frames x about 0.06 s = about 110 s of GPU. At Modal's L4 price
  (about $0.80/hour; confirm before launch) that is $0.025, plus container CPU and memory, a cold
  start per job (20-40 s) and about 10% retries: **about $0.04-0.05 per minute of 720p**, about
  $0.02 for messaging-app quality clips.
- Network: upload is the clip's own video bitrate for the used seconds (about 11 MB a minute for a
  WhatsApp clip, 60-90 MB for a phone's 720p); the download measured 7.9 Mbit/s at 1080x1920
  (about 60 MB a minute). Modal includes 1 TiB/month of egress on the starter plan.
- Storage: transient only (deleted on download, at most 24 h).
- At 1,000 monthly users with 20% using it for 3 minutes a week: about 2,600 minutes a month,
  roughly $100-130 a month; the daily quota caps the worst case at 20 minutes per user per day.
- A T4 is about 3x slower at three quarters of the price (worse per minute); an A10G is about 1.5x
  faster at about 1.4x the price (similar). Measure on the real GPU before choosing.

## Verified, and not

Verified:

- Benchmark above (CPU, real phone footage).
- Z Flip 4 (Snapdragon 8+ Gen 1, Android 14): the shaders compile and run in the preview with no
  errors (including a seek, which resets the temporal filter); exports of real footage with
  Natural: +24-26% detail, -9-13% residual noise, -14-20% flicker against Off; Strong: +41%
  detail; enhancement adds about 5% to export time (134 frames at 1080x1920 in 1.01 s vs 0.96 s);
  2K (180 frames) in 2.6 s, 4K in 2.9 s; the phone reports hardware 2K and 4K encoders.
- GPU service on CPU: frame count and every timestamp kept, rotation to display orientation,
  stop requests, size limits (`gpu/test_enhance.py`, real model).
- Server pipeline with the real model on CPU: 29 frames 478x850 -> 1080x1920, identical
  timestamps (`scripts/smoke_enhance_job.py`).
- **Lip sync, end to end on the Z Flip 4** (3 Dec 2026; `scripts/run-enhance-e2e.ps1`, then
  `scripts/run-enhance-timing.ps1`): the phone cut a real WhatsApp clip's picture (30 frames,
  starting on the key frame at 2.033333 s), the server sharpened it with the real model (815 s on
  this CPU, 27 s a frame), the phone downloaded it and exported the same edit with the original
  and with the AI picture, for four cut positions: between frames, exactly on frames (twice) and
  a third of a millisecond before a frame. `scripts/check_enhance_sync.py` found the moment each
  frame shows by matching fine structure, and paired frames by timestamp: every pair showed the
  same moment, timestamps within 0.01 ms, and the sound was sample-identical in all four. The
  live preview with the AI picture played and seeked without errors. A control export with the
  old millisecond offset dropped one frame after the cut, and the checker reported it.
  (A first checker that re-timed frames to a fixed 30 fps reported a one-frame lag that was not
  there: it duplicated a frame where timestamps fall between slots. It decodes frames as they
  are now.)
- Backend tests (`tests/test_enhance.py`): consent, limits, single-use upload, ownership,
  unreadable and oversized inputs, rotated clips, cancel and delete, exact joins, GPU retries,
  reaper, purge, account deletion. App tests (`test/enhance_test.dart`): advice, export sizes,
  plan wiring, the full job flow against fakes, failures, cancel, restart, short downloads.

Not verified (no hardware or account):

- A low-end phone (2-3 GB RAM, Mali/PowerVR GPU): the shader's speed there. The preview renders
  at preview size, so it should hold; if it stutters the user can pick Off. Test on one before
  launch.
- A real cloud GPU: speed and cost above are estimates.
- Poor networks beyond what the tests fake (dropped uploads are retried by the user; polling
  survives outages of about 15 minutes).
- iOS: not built.

## Operating it

- `ENHANCE_PROVIDER=gpu` (or `demo` for a labelled stand-in, `off` to hide it), the
  `enhance-worker` service (`--profile enhance`), and the GPU service with the weights in
  `/models/realesrgan` (downloaded and checksum-checked on first use).
- Production: run `gpu/` on a serverless GPU (scale to zero) and point `ENHANCE_GPU_URL` at it;
  more `enhance-worker` processes if the queue waits.
- `ENHANCE_PIECE_SECONDS` (default 6): shorter pieces retry cheaper, longer ones cut per-request
  overhead.
