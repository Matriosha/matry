"""Persistent local Kokoro-82M ONNX text-to-speech worker.

Reads one JSON request per line from stdin:
    {"text": "Hello!", "voice": "af_heart", "speed": 1.0, "out": "/tmp/out.wav"}

Writes one JSON response per line to stdout:
    {"ok": true, "out": "/tmp/out.wav", "ms": 210}
"""

from __future__ import annotations

import json
import os
import sys
import time
from pathlib import Path

TTS_DIR = Path.home() / ".freefall" / "tts"
MODEL_PATH = TTS_DIR / "kokoro-v1.0.int8.onnx"
VOICES_PATH = TTS_DIR / "voices-v1.0.bin"


def main() -> int:
    if not MODEL_PATH.exists() or not VOICES_PATH.exists():
        print(json.dumps({"ok": False, "error": "Kokoro model files not downloaded"}), flush=True)
        return 2

    import soundfile as sf
    from kokoro_onnx import Kokoro

    kokoro = Kokoro(str(MODEL_PATH), str(VOICES_PATH))
    print(json.dumps({"ready": True}), flush=True)

    for raw in sys.stdin:
        raw = raw.strip()
        if not raw:
            continue
        try:
            req = json.loads(raw)
            text = str(req.get("text") or "").strip()
            voice = str(req.get("voice") or "af_heart").strip()
            speed = float(req.get("speed") or 1.0)
            out = str(req.get("out") or "").strip()
            if not text or not out:
                print(json.dumps({"ok": False, "error": "missing text or out"}), flush=True)
                continue
            t0 = time.perf_counter()
            lang = "en-gb" if voice.startswith("b") else "en-us"
            samples, sample_rate = kokoro.create(text, voice=voice, speed=speed, lang=lang)
            sf.write(out, samples, sample_rate)
            ms = int((time.perf_counter() - t0) * 1000)
            print(json.dumps({"ok": True, "out": out, "ms": ms}), flush=True)
        except Exception as exc:
            print(json.dumps({"ok": False, "error": f"{type(exc).__name__}: {exc}"}), flush=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
