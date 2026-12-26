"""MiniCPM-o 4.5 on Mac Studio. One approved audio and image pair per JSON line."""
import base64
import fcntl
import io
import json
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import time
import wave


ROOT = Path.home() / "Research/minicpm-o"
ASSETS = Path.home() / "Research/minicpm-v-ios-deploy/app/llama.cpp-omni/tools/omni/assets"
MODEL = "MiniCPM-o-4_5-Q4_K_M.gguf"
RATE = 16000
MAX_LINE = 16 * 1024 * 1024


def pcm(wav):
    with wave.open(io.BytesIO(wav), "rb") as source:
        if source.getparams()[:3] != (1, 2, RATE) or not 0 < source.getnframes() <= 15 * RATE:
            raise ValueError()
        data = source.readframes(source.getnframes())
        if len(data) != 2 * source.getnframes():
            raise ValueError()
        return data


class Engine:
    def __init__(self):
        self.child = None

    def close(self):
        if self.child is not None:
            child, self.child = self.child, None
            if child.poll() is None:
                child.kill()
            child.wait()
            child.stdin.close()
            child.stdout.close()

    def infer(self, directory, timeout):
        warm = self.child is not None and self.child.poll() is None
        signal.alarm(max(1, int(timeout)))
        try:
            if not warm:
                self.close()
                self.child = subprocess.Popen(
                    [ROOT / "perf/omni/desk-voice-engine", ROOT / "MiniCPM-o-4_5-gguf"],
                    cwd=directory, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            child = self.child
            child.stdin.write(os.fsencode(directory) + b"\n")
            child.stdin.flush()
            images, audio = 0, False
            for line in child.stdout:
                image = re.search(rb"OMNI_FUSED tokens=\d+ images=(\d+)", line)
                if image:
                    images = int(image[1])
                if re.search(rb"user audio embedding: n_pos=[1-9]", line):
                    audio = True
                if line.startswith(b"DESK_RESULT "):
                    match = re.fullmatch(rb"DESK_RESULT apxinf-mlx (\d+) (.*?)\|END\|\n", line)
                    if not match or not images or not audio:
                        raise RuntimeError()
                    return match[2].decode().strip(), int(match[1]), images, warm
            raise RuntimeError()
        except BaseException:
            self.close()
            raise
        finally:
            signal.alarm(0)


def busy(signum, frame):
    raise TimeoutError()


def stop(signum, frame):
    raise SystemExit(128 + signum)


def answer(line, engine):
    request = json.loads(line)
    audio = pcm(base64.b64decode(request["audio"], validate=True))
    image = base64.b64decode(request["image"], validate=True)
    if not image.startswith(b"\xff\xd8\xff") or not image.endswith(b"\xff\xd9"):
        raise ValueError()
    guide = pcm((ROOT / "perf/desk-voice-guide.wav").read_bytes())
    with tempfile.TemporaryDirectory(prefix="apxel-voice-") as tmp:
        directory = Path(tmp).resolve()
        (directory / "tools/omni").mkdir(parents=True)
        (directory / "tools/omni/assets").symlink_to(ASSETS)
        (directory / "in_0000.wav").symlink_to(ROOT / "cases/omni_0000.wav")
        (directory / "in_0001.jpg").write_bytes(image)
        with wave.open(str(directory / "in_0001.wav"), "wb") as dest:
            dest.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
            dest.writeframes(audio + bytes(2 * RATE * 150 // 1000) + guide)

        with open("/tmp/enginetailor-metal.lock", "a") as lock:
            start = time.monotonic()
            signal.alarm(45)
            try:
                fcntl.flock(lock, fcntl.LOCK_EX)
            finally:
                signal.alarm(0)
            waited = time.monotonic() - start
            text, tokens, images, warm = engine.infer(directory, min(50, 60 - waited))
            elapsed = time.monotonic() - start - waited

    if tokens <= 0 or images <= 0:
        raise RuntimeError()
    if not re.fullmatch(r"0|[1-9][0-9]*", text):
        return {"event": "error", "text": "MiniCPM-o 未返回单个操作编号，未执行。"}
    return {"event": "done", "model": MODEL, "text": text, "audio": True,
            "prefill": tokens, "images": images, "selector": "apxinf-mlx", "warm": warm,
            "wait_ms": round(waited * 1000), "run_ms": round(elapsed * 1000)}


def main():
    signal.signal(signal.SIGALRM, busy)
    for sig in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, stop)
    engine = Engine()
    try:
        serve(engine)
    finally:
        engine.close()


def serve(engine):
    while True:
        signal.alarm(120)
        try:
            line = sys.stdin.buffer.readline(MAX_LINE + 1)
        except TimeoutError:
            return
        finally:
            signal.alarm(0)
        if not line:
            return
        if len(line) > MAX_LINE:
            print(json.dumps({"event": "error", "text": "录音或画面过大，请缩短指令。"}), flush=True)
            return
        try:
            event = answer(line, engine)
        except (TimeoutError, subprocess.TimeoutExpired):
            event = {"event": "error", "text": "Mac Studio 正忙，请稍后再试。"}
        except (KeyError, TypeError, ValueError, wave.Error, EOFError):
            event = {"event": "error", "text": "无法读取录音或画面，请重新录制。"}
        except Exception:
            event = {"event": "error", "text": "MiniCPM-o 语音推理失败，未执行。"}
        del line
        print(json.dumps(event, ensure_ascii=False), flush=True)


if __name__ == "__main__":
    main()
