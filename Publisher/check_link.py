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

    for bad in ["file:///tmp/document", "https://user@host.com/s", "https://example.org/\ncmd", "https://localhost/"]:
        failure = run(live, "--preview-link", bad)
        assert failure.returncode != 0 and "PREVIEW STOP" in failure.stdout, failure
    assert run(live, "--preview-link", "https://example.org/", "other").returncode != 0
    print("PASS rejected invalid link and skill before launching Chrome")

    job_id = str(uuid.uuid4()).upper()
    job = home / "Apxel/链接预览" / job_id
    job.mkdir(parents=True, mode=0o700)
    source = dict(url="https://example.org/paper", skill="xhs-tech-canvas", id=job_id)
    (job / "request.json").write_text(json.dumps(source))
    stem = "apxel_" + job_id.lower()[:12].replace("-", "") + "_cards"
    archive = job / (stem + ".zip")
    title = "缓存命中了怎么还慢"
    with zipfile.ZipFile(archive, "w") as z:
        z.writestr("01.png", pic)
        z.writestr("copywriting.txt", "标题：" + title + "\n正文：合成素材\n话题：#测试")
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    queue = home / "Apxel/待发布"
    for _ in range(2):
        preview = run(live, "--resume-link", job_id)
        assert preview.returncode == 0 and "PREVIEW ready" in preview.stdout, preview
        assert not queue.exists()
        draft = json.loads((job / "draft.json").read_text())
        assert draft["sourceDigest"] == digest and draft["title"] == title
        assert json.loads((job / "receipt.json").read_text())["state"] == "prepared"
        assert not (job / "send-started").exists()
    print("PASS repeat preview, preserved title, no send, no live queue")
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
