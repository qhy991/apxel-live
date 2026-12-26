"""MiniCPM-o inference on mac-studio6. One stdin request, one stdout event."""
import base64
import fcntl
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time


def answer():
    obj = json.loads(sys.stdin.buffer.readline(16 * 1024 * 1024))
    question = obj["question"].strip()
    jpeg = base64.b64decode(obj["image"], validate=True)
    if not question or len(question) > 1500 or not jpeg.startswith(b"\xff\xd8"):
        raise ValueError()
    directory = Path.home() / "Research/minicpm-o"
    with tempfile.TemporaryDirectory(prefix="apxel-frame-") as tmp, open("/tmp/enginetailor-metal.lock", "a") as lock:
        path = Path(tmp) / "frame.jpg"
        path.write_bytes(jpeg)
        start = time.monotonic()
        while True:
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if time.monotonic() - start > 10:
                    raise TimeoutError()
                time.sleep(.25)
        run = subprocess.run(["/bin/bash", directory / "perf/mtmd/ask.sh", "4_5", path, question],
                             cwd=directory, env={**os.environ, "FUSED":"1", "GGML_METAL_NO_RESIDENCY":"1"},
                             capture_output=True, stdin=subprocess.DEVNULL, timeout=50, text=True)
        if run.returncode:
            raise RuntimeError()
        match = re.search(r'MTMD_FUSED tokens=\d+ images=\d+\s*(.*?)\n[\d.]+ I llama_perf_context_print:', run.stdout, re.S)
        if not match or not match[1].strip():
            raise RuntimeError()
        return match[1].strip()


if __name__ == "__main__":
    try:
        print(json.dumps({"event": "done", "text": answer()}, ensure_ascii=False))
    except (TimeoutError, subprocess.TimeoutExpired):
        print(json.dumps({"event": "error", "text": "Mac Studio 正忙，请稍后再试。"}))
    except Exception:
        print(json.dumps({"event": "error", "text": "MiniCPM-o 无法处理这个画面，请框选更小范围或缩短问题。"}))
