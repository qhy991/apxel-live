"""MiniCPM-o inference on mac-studio6. One stdin request, one stdout event."""
import base64
import fcntl
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import time


MODEL = "MiniCPM-o-4_5-Q4_K_M.gguf"


def busy(signum, frame):
    raise TimeoutError()


def final_answer(text):
    text = text.strip()
    if text.startswith("<think>"):
        _, _, text = text.partition("</think>")
        text = text.strip()
    if not text or "<think>" in text or "</think>" in text:
        raise ValueError()
    return text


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
        signal.signal(signal.SIGALRM, busy)
        signal.alarm(45)
        try:
            fcntl.flock(lock, fcntl.LOCK_EX)
        finally:
            signal.alarm(0)
        waited = time.monotonic() - start
        prompt = Path(tmp) / "question.txt"
        prompt.write_text(question, encoding="utf-8")
        weights = directory / "MiniCPM-o-4_5-gguf"
        command = [directory / "perf/mtmd/llama-mtmd-fused",
                   "-m", weights / MODEL, "--mmproj", weights / "vision/MiniCPM-o-4_5-vision-F16.gguf",
                   "--image", path, "-f", prompt, "--offline", "-lv", "4", "-ngl", "99",
                   "-c", "4096", "-b", "2048", "-ub", "2048", "-n", "96", "--temp", "0", "--seed", "42"]
        run = subprocess.run(command, cwd=directory,
                             env={**os.environ, "GGML_METAL_NO_RESIDENCY":"1"},
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, timeout=min(50, 60 - waited), text=True)
        if run.returncode:
            raise RuntimeError()
        match = re.search(r'MTMD_FUSED tokens=(\d+) images=(\d+)\s*(.*?)\n[\d.]+ I llama_perf_context_print:', run.stdout, re.S)
        if not match:
            raise RuntimeError()
        return {"event": "done", "model": MODEL, "text": final_answer(match[3]),
                "prefill": int(match[1]), "images": int(match[2]),
                "wait_ms": round(waited * 1000), "run_ms": round((time.monotonic() - start - waited) * 1000)}


if __name__ == "__main__":
    try:
        print(json.dumps(answer(), ensure_ascii=False))
    except (TimeoutError, subprocess.TimeoutExpired):
        print(json.dumps({"event": "error", "text": "Mac Studio 正忙，请稍后再试。"}))
    except Exception:
        print(json.dumps({"event": "error", "text": "MiniCPM-o 无法处理这个画面，请框选更小范围或缩短问题。"}))
