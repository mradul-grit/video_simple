"""docs/ENHANCEMENT.md: the end-to-end sync verification and the timing fixes it led to."""

from pathlib import Path

p = Path(__file__).resolve().parents[1] / "docs/ENHANCEMENT.md"
s = p.read_text(encoding="utf-8").replace("\r\n", "\n")


def sub(old: str, new: str) -> None:
    global s
    if new in s:
        return
    if old not in s:
        raise SystemExit(f"missing: {old[:80]!r}")
    s = s.replace(old, new, 1)


sub(
    "Timing is exact: the join anchors on the sharpened pieces' first frame and keeps every source\n"
    "timestamp, and the result is rejected if any frame is more than 2 ms off. The phone's offset is\n"
    "the cut's real start (the key frame before the asked start).\n",
    "Timing is exact, and was checked frame by frame on the phone (see Verified):\n\n"
    "- The server keeps every source timestamp; the join anchors on the sharpened pieces' first\n"
    "  frame, and the result is rejected if any frame is more than 2 ms off.\n"
    "- The output has no B-frames, so presentation order is decode order and the file needs no edit\n"
    "  list (Android's own extractor ignores edit lists; with B-frames the encoder shifts the start\n"
    "  by the reorder delay). Set on the codec context: the `bf` option alone was not applied.\n"
    "- The phone places the AI picture with the cut's real start to the microsecond (`startUs`; the\n"
    "  plan carries 6 decimals). A millisecond offset was up to 1 ms early and dropped the frame\n"
    "  just after a cut; the device test reproduces that and the checker catches it.\n"
    "- Media3 keeps a clipped item's frames after its start and up to its end (measured: a frame\n"
    "  exactly on the start is left out, one exactly on the end kept). The AI frames' times differ\n"
    "  from the original's by a few microseconds of rounding, so the AI window is moved 10 us later:\n"
    "  a frame exactly on a cut falls on the same side as in the original.\n"
    "- Every download is probed on the phone before it is used, and its length goes into the plan.\n",
)

sub(
    "- Server pipeline with the real model on CPU: 29 frames 478x850 -> 1080x1920, identical\n"
    "  timestamps (`scripts/smoke_enhance_job.py`).\n",
    "- Server pipeline with the real model on CPU: 29 frames 478x850 -> 1080x1920, identical\n"
    "  timestamps (`scripts/smoke_enhance_job.py`).\n"
    "- **Lip sync, end to end on the Z Flip 4** (3 Dec 2026; `scripts/run-enhance-e2e.ps1`, then\n"
    "  `scripts/run-enhance-timing.ps1`): the phone cut a real WhatsApp clip's picture (30 frames,\n"
    "  starting on the key frame at 2.033333 s), the server sharpened it with the real model (815 s on\n"
    "  this CPU, 27 s a frame), the phone downloaded it and exported the same edit with the original\n"
    "  and with the AI picture, for four cut positions: between frames, exactly on frames (twice) and\n"
    "  a third of a millisecond before a frame. `scripts/check_enhance_sync.py` found the moment each\n"
    "  frame shows by matching fine structure, and paired frames by timestamp: every pair showed the\n"
    "  same moment, timestamps within 0.01 ms, and the sound was sample-identical in all four. The\n"
    "  live preview with the AI picture played and seeked without errors. A control export with the\n"
    "  old millisecond offset dropped one frame after the cut, and the checker reported it.\n"
    "  (A first checker that re-timed frames to a fixed 30 fps reported a one-frame lag that was not\n"
    "  there: it duplicated a frame where timestamps fall between slots. It decodes frames as they\n"
    "  are now.)\n",
)

sub(
    "Measured: on the development CPU (Ryzen 5 3500U, shared with a build) 41.6 s per 478x850 frame.\n",
    "Measured on the development CPU (Ryzen 5 3500U): 27-42 s per 478x850 frame (27 s with nothing\n"
    "else running).\n",
)
p.write_text(s, encoding="utf-8")
print("ok")
