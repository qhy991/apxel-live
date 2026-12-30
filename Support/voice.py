"""One local MiniCPM-o session for audio actions, typed commands and picture questions."""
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


PUBLISHER = sys.argv[1:] == ["--publisher"]
ASSETS = Path(__file__).resolve().parent
VERSION = os.environ.get("APXEL_MINICPM", "4.5")
O55 = VERSION == "5.5"
STEM = "MiniCPM-o-" + VERSION.replace(".", "_")
ENGINE = ASSETS.parent / "MacOS" / ("desk-omni55" if O55 else "desk-voice-engine")
WEIGHTS = Path.home() / "Models" / (STEM + "-gguf")
MODEL = STEM + "-Q4_K_M.gguf"
EXPECTED = (40, "llama.cpp-omni", "greedy") if O55 else (36, "apxinf-metal", "apxinf-mlx")
RATE = 16000
MAX_LINE = 16 * 1024 * 1024


def pcm(wav):
    with wave.open(io.BytesIO(wav), "rb") as source:
        if source.getparams()[:3] != (1, 2, RATE) or not 0 < source.getnframes() <= 12 * RATE:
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

    def start(self):
        if self.child is not None and self.child.poll() is None:
            return
        self.close()
        self.child = subprocess.Popen(
            [ENGINE, WEIGHTS], cwd=ASSETS, stdin=subprocess.PIPE,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        self.used = False

    def infer(self, request):
        self.start()
        warm = self.used
        self.used = True
        child = self.child
        child.stdin.write(json.dumps(request).encode() + b"\n")
        child.stdin.flush()
        for line in child.stdout:
            if line.startswith(b"DESK_RESULT "):
                result = json.loads(line[len(b"DESK_RESULT "):])
                if "limit" in result:
                    return {"event": "limit", "text": "输入或回答过长，请缩短指令。本轮未执行。"}
                if ((result["layers"], result["backend"], result["selector"]) != EXPECTED
                        or result.get("model", None if O55 else MODEL) != MODEL
                        or result["prefill"] <= 0 or result["images"] <= 0
                        or (result["audio_tokens"] > 0) != ("question" not in request)):
                    raise RuntimeError()
                result["warm"] = warm
                return result
            if line.startswith((b"DESK_FAILURE ", b"apxinf-metal: ")):
                sys.stderr.buffer.write(line)
        raise RuntimeError()


def answer(line, engine):
    request = json.loads(line)
    if not isinstance(request, dict):
        raise ValueError()
    agent = "agent" in request
    if agent:
        if PUBLISHER or request["agent"] is not True or set(request) != {"agent","question","image"}:
            raise ValueError()
    elif set(request) not in ({"audio","image"}, {"question","image"}):
        raise ValueError()
    image = base64.b64decode(request["image"], validate=True)
    if not image.startswith(b"\xff\xd8\xff") or not image.endswith(b"\xff\xd9"):
        raise ValueError()

    with tempfile.TemporaryDirectory(prefix="apxel-local-") as tmp:
        directory = Path(tmp)
        (directory / "in_0001.jpg").write_bytes(image)
        prompt = {"directory": tmp}
        if "audio" in request:
            audio = pcm(base64.b64decode(request["audio"], validate=True))
            if not O55:
                guide = pcm((ASSETS / "guide.wav").read_bytes())
                (directory / "in_0000.wav").symlink_to(ASSETS / "reference.wav")
                audio += bytes(2 * RATE * 150 // 1000) + guide
            with wave.open(str(directory / "in_0001.wav"), "wb") as dest:
                dest.setparams((1, 2, RATE, 0, "NONE", "not compressed"))
                dest.writeframes(audio)
        else:
            question = request["question"]
            if not isinstance(question, str) or not question.strip() or len(question) > 1500:
                raise ValueError()
            prompt["question"] = question
            if agent:
                prompt["agent"] = True
        start = time.monotonic()
        result = engine.infer(prompt)
        if result.get("event") == "limit":
            return result
        result.update(event="done", model=MODEL, audio="audio" in request,
                      run_ms=round((time.monotonic() - start) * 1000))
    text = result["text"].strip()
    if not text or ("audio" in request and not re.fullmatch(r"0|[1-9][0-9]*", text)):
        if agent:
            engine.close()
        return {"event":"error","text":"MiniCPM-o 没有返回有效结果，未执行。"}
    result["text"] = text
    return result


def timeout(signum, frame):
    raise TimeoutError()


def stop(signum, frame):
    raise SystemExit(128 + signum)


def error(text):
    print(json.dumps({"event":"error","text":text},ensure_ascii=False), flush=True)


def serve(engine, lock):
    if sys.argv[1:] == ["--preload"]:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        engine.start()
    while True:
        signal.alarm(100)
        try:
            line = sys.stdin.buffer.readline(MAX_LINE + 1)
        except TimeoutError:
            return
        finally:
            signal.alarm(0)
        if not line:
            return
        if len(line) > MAX_LINE:
            error("输入过大，请缩短指令。")
            return
        # One model instance fits this Mac. A second app must not allocate another.
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            error("本机已有 MiniCPM-o 会话，请在原浮窗操作或稍后重试。")
            return
        # The publisher enforces a per-request deadline in PublisherBrain.
        if not PUBLISHER:
            signal.alarm(295 if O55 else 110)
        try:
            event = answer(line, engine)
        except TimeoutError:
            error("本机 MiniCPM-o 推理超时，已停止。")
            return
        except (TypeError, ValueError, wave.Error, EOFError):
            error("无法读取录音、问题或图片，请重试。")
            return
        except Exception:
            error("本机 MiniCPM-o 推理失败，请检查模型文件和可用内存。")
            return
        finally:
            signal.alarm(0)
        del line
        print(json.dumps(event, ensure_ascii=False), flush=True)


if __name__ == "__main__":
    signal.signal(signal.SIGALRM, timeout)
    for sig in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
        signal.signal(sig, stop)
    if VERSION not in {"4.5", "5.5"}:
        error("未知的 MiniCPM-o 版本，已停止。")
        sys.exit(1)
    if not (WEIGHTS / MODEL).is_file():
        error(f"未找到 MiniCPM-o {VERSION}，请检查 ~/Models/{WEIGHTS.name}。")
        sys.exit(1)
    engine = Engine()
    with open(Path(tempfile.gettempdir()) / "com.apxel.Desk.VoiceLocal.lock", "a") as lock:
        try:
            serve(engine, lock)
        finally:
            engine.close()
