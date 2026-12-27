import base64
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import uuid
import zipfile

bundle = Path(sys.argv[1]) if len(sys.argv) > 1 else Path("build/release.noindex/Apxel Live.app")
live = bundle.resolve() / "Contents/MacOS/ApxelDesk"
inbox = bundle.resolve() / "Contents/Resources/inbox.py"
pic = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")

with TemporaryDirectory(dir=Path.cwd() / "build") as tmp:
    home = Path(tmp).resolve()
    env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home))

    def run(*args):
        return subprocess.run(args, capture_output=True, text=True, env=env, timeout=20)

    oversized = home / "long_cards.zip"
    with zipfile.ZipFile(oversized, "w") as z:
        z.writestr("01.png", pic)
        z.writestr("copywriting.txt", "正文：" + "图" * 999 + "🎨")
    failed = run(live, "--preview-zip", oversized)
    message = failed.stdout + failed.stderr
    assert failed.returncode != 0 and "1001" in message and "1000" in message, failed
    assert run(live, "--preview-zip", oversized, "--publish-now").returncode != 0
    broken = home / "broken_cards.zip"
    with zipfile.ZipFile(broken, "w") as z:
        z.writestr("01.png", pic[:8])
        z.writestr("copywriting.txt", "标题：图片检查\n正文：合成素材")
    failed = run(live, "--preview-zip", broken)
    assert failed.returncode != 0 and "无法解码第 1 张卡片" in failed.stdout + failed.stderr, failed
    assert not (home / "Apxel").exists() and not (home / "Library/Application Support/Apxel Publisher").exists()
    assert not list((home / "Library/Caches").glob("Apxel-Preview-*"))
    print("PASS local ZIP preview checks UTF-16 length and image decoding before inference, no queue or cache left")

    thread = "https://gemini.google.com/u/1/app/abc123"
    for bad in ["file:///tmp/document", "https://user@host.com/s", "https://example.org/\ncmd", "https://localhost/", thread]:
        failure = run(live, "--preview-link", bad)
        assert failure.returncode != 0 and "PREVIEW STOP" in failure.stdout, failure
    assert run(live, "--preview-link", "https://example.org/", "other").returncode != 0
    for bad in ["", "https://gemini.google.com/app", thread + "?query", thread + "#anchor", thread + "/../new",
                thread + "%2fnew", thread.replace(".com/", ".com.example.org/"), thread.replace("https://", "https://a@")]:
        failure = run(live, "--preview-link", "https://example.org/", "--thread", bad)
        assert failure.returncode != 0 and "请填写 Gemini 会话地址" in failure.stdout, failure
    assert not (home / "Apxel").exists()
    print("PASS rejected invalid article, skill and conversation before opening Chrome")

    job_id = str(uuid.uuid4()).upper()
    job = home / "Apxel/链接预览" / job_id
    job.mkdir(parents=True, mode=0o700)
    source = dict(url="https://example.org/paper", skill="xhs-tech-canvas", id=job_id)
    request = job / "request.json"
    request.write_text(json.dumps(source))
    queue = home / "Apxel/待发布"
    unsent = run(live, "--resume-link", job_id)
    assert unsent.returncode != 0 and "尚未发送" in unsent.stdout and not queue.exists(), unsent
    assert not (job / "send-started").exists()
    print("PASS unsent request refused before opening Chrome")
    stem = "apxel_" + job_id.lower()[:12].replace("-", "") + "_cards"
    archive = job / (stem + ".zip")
    title = "缓存命中了怎么还慢"
    with zipfile.ZipFile(archive, "w") as z:
        z.writestr("01.png", pic)
        z.writestr("copywriting.txt", "标题：" + title + "\n正文：合成素材\n话题：#测试")
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    for invalid in [dict(id=str(uuid.uuid4())), dict(skill="other"), dict(url="file:///tmp/paper"),
                    dict(conversation=thread + "/new")]:
        request.write_text(json.dumps(dict(source, **invalid)))
        rejected = run(live, "--resume-link", job_id)
        assert rejected.returncode != 0 and "PREVIEW STOP" in rejected.stdout, rejected
        assert not (job / "input.json").exists() and not queue.exists()
    request.write_text(json.dumps(source))
    print("PASS invalid saved task ID, skill and URL refused before preparation")

    other_id = str(uuid.uuid4()).upper()
    other = job.parent / other_id
    other.mkdir(mode=0o700)
    (other / "request.json").write_text(json.dumps(dict(source, id=other_id, conversation=thread)))
    other_stem = "apxel_" + other_id.lower()[:12].replace("-", "") + "_cards"
    (other / (other_stem + ".zip")).write_bytes(archive.read_bytes())
    for _ in range(2):
        preview = run(live, "--resume-link", job_id)
        assert preview.returncode == 0 and "PREVIEW ready" in preview.stdout, preview
        assert not queue.exists()
        assert not (other / "input.json").exists() and not (other / "draft.json").exists()
        draft = json.loads((job / "draft.json").read_text())
        assert draft["sourceDigest"] == digest and draft["title"] == title
        assert json.loads((job / "receipt.json").read_text())["state"] == "prepared"
        assert not (job / "send-started").exists()
    print("PASS repeat preview, preserved title, no send, no live queue")

    preview = run(live, "--resume-link", other_id)
    assert preview.returncode == 0 and json.loads((other / "draft.json").read_text())["title"] == title, preview
    manifest = other / "input.json"
    manifest.write_text(json.dumps(dict(json.loads(manifest.read_text()), title="另一个合法标题")))
    mismatch = run(live, "--resume-link", other_id)
    assert mismatch.returncode != 0 and "标题不一致" in mismatch.stdout, mismatch
    for prefix in ["", "标题：2. 实测全胜\n"]:
        bad_id = str(uuid.uuid4()).upper()
        folder = job.parent / bad_id
        folder.mkdir(mode=0o700)
        (folder / "request.json").write_text(json.dumps(dict(source, id=bad_id, conversation=thread)))
        with zipfile.ZipFile(folder / ("apxel_" + bad_id.lower()[:12].replace("-", "") + "_cards.zip"), "w") as z:
            z.writestr("01.png", pic)
            z.writestr("copywriting.txt", prefix + "正文：合成素材")
        failure = run(live, "--resume-link", bad_id)
        assert failure.returncode != 0 and "缺少合规标题" in failure.stdout, failure
        assert not (folder / "draft.json").exists() and not queue.exists()
    print("PASS continued generation preserved the supplied title and stopped before local retitling")
    original = archive.read_bytes()
    archive.write_bytes(original + b"changed")
    bad = run(live, "--resume-link", job_id)
    assert bad.returncode != 0 and not queue.exists(), bad
    archive.write_bytes(original)
    print("PASS changed archive refused")

    add = ["/usr/bin/python3", "-I", inbox, "--add", archive]
    result = run(*add)
    assert result.returncode == 0 and (queue / archive.name).read_bytes() == original, result
    assert run(*add).returncode != 0 and len(list(queue.iterdir())) == 1
    print("PASS isolated queue accepted once, no schedule or public submission")
