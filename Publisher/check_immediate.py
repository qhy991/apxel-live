from contextlib import redirect_stdout
import base64
import fcntl
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import runpy
import shutil
import subprocess
import sys
import tempfile
import time
import zipfile
from unittest.mock import patch


repo = Path(__file__).resolve().parent.parent
# Foundation normalizes /private/var to /var only for existing paths. Use one canonical prefix throughout.
with tempfile.TemporaryDirectory(dir=repo) as tmp, patch.dict(os.environ, HOME=str(Path(tmp).resolve())):
    home = Path(tmp).resolve()
    app = home / "Applications/Apxel Live.app"
    script = app / "Contents/Resources/inbox.py"
    script.parent.mkdir(parents=True)
    shutil.copyfile(Path(__file__).with_name("inbox.py"), script)
    main = runpy.run_path(str(script))["main"]
    label = "com.apxel.Desk.Publisher.Queue"
    agent = home / "Library/LaunchAgents" / (label + ".plist")
    agent.parent.mkdir(parents=True)
    account = "PrivateFixture"
    config = dict(Label=label, ProgramArguments=["/usr/bin/python3", "-I", "-u", str(script), "--run", account])
    src = home / "sample cards.zip"
    src.write_bytes(b"synthetic cached archive")
    digest = hashlib.sha256(src.read_bytes()).hexdigest()
    jobs = home / "Library/Application Support/Apxel Publisher/Jobs"
    job = jobs / ("job." + digest)
    marker = jobs / (digest + ".submitted")
    receipt = job / "receipt.json"
    root = home / "Apxel"
    inbox = root / "待发布"
    record = root / "投递记录.txt"
    day = "2026-12-28"
    check = ["--check-now", str(src)]
    launches = []
    records_valid = True
    outcome = "blocked"
    prepare_error = None

    def mock_publisher(cmd, **kwargs):
        if cmd[:2] == ["/usr/bin/python3", "-I"]:
            assert cmd[2:] == [str(script.with_name("prepare.py")), str(src), str(job)]
            print(f"invalid ZIP {src}", file=kwargs["stderr"])
            return subprocess.CompletedProcess(cmd, 1)
        if cmd[0] == str(app / "Contents/MacOS/ApxelDesk"):
            if cmd[1] == "--check-publish-now" and cmd[2] in (account, "SecondFixture"):
                output = f"AVAILABLE {day}\n" if records_valid else f"APXEL STOP: {account} 记录不完整\n"
                return subprocess.CompletedProcess(cmd, 0 if records_valid else 1, stdout=output)
            if cmd[1] == "--prepare-publish":
                assert cmd[2:] == [str(job), account, "--classify"]
                if prepare_error is not None:
                    os.write(kwargs["stdout"].fileno(), prepare_error.encode())
                    return subprocess.CompletedProcess(cmd, 1)
                return subprocess.CompletedProcess(cmd, 0)
        expected = (["--schedule", str(job), account] if (inbox / src.name).exists()
                    else ["--publish-now", str(job), account, day])
        assert cmd == [str(app / "Contents/MacOS/ApxelDesk"), *expected]
        launches.append(outcome)
        log = kwargs["stdout"]
        if outcome == "blocked":
            log.write(f"APXEL STOP: {account} 需要辅助功能\n")
        else:
            marker.write_text(job.name)
            saved = dict(before, state="listed")
            if outcome == "accepted":
                saved["state"] = "accepted"
            if outcome == "scheduled":
                saved["scheduledFor"] = day + " 20:00"
            receipt.write_text(json.dumps(saved))
        return subprocess.CompletedProcess(cmd, 0)

    fake_live = mock_publisher

    def cli(args, refusal=None):
        out = io.StringIO()
        with patch.object(subprocess, "run", fake_live), redirect_stdout(out):
            try:
                main(args)
            except SystemExit as error:
                assert refusal and refusal in str(error) and account not in str(error), error
            else:
                assert not refusal, refusal
        assert account not in out.getvalue()
        return out.getvalue()

    agent.write_bytes(plistlib.dumps(dict(config, Label="old")))
    cli(check, "账号")
    agent.write_bytes(plistlib.dumps(config))
    confirmed_day, token = cli(check).split()
    assert confirmed_day == day and len(token) == 64
    with patch.dict(os.environ, APXEL_MENU_PROGRESS="1"):
        assert cli(check).split() == [day, token, digest]
    publish = ["--publish-now", str(src), day, token]
    assert not record.exists() and not job.exists()
    agent.write_bytes(plistlib.dumps(dict(config, ProgramArguments=config["ProgramArguments"][:-1] + ["SecondFixture"])))
    cli(publish, "账号")
    agent.write_bytes(plistlib.dumps(config))
    with (jobs / "queue.lock").open() as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        cli(publish, "队列")
    records_valid = False
    cli(publish, "记录不完整")
    records_valid = True
    cli([*publish[:2], "2026-12-27", token], "日期")
    cli([*publish[:3], "0" * 64], "内容")
    queued = inbox / "renamed.zip"
    shutil.copyfile(src, queued)
    cli(publish, "待发布队列")
    queued.unlink()
    assert not launches and not job.exists()
    print("PASS isolated account, preflight, lock, invalid history, day, digest and queue duplicate")

    cli(publish, "ZIP 解压失败，本次未提交")
    before = dict(sourceDigest=digest, account=account, state="awaiting_accessibility", images=8)
    (job / "input.json").write_text(json.dumps(dict(sourceDigest=digest)))
    prepare_error = "PREPARE STOP: 正文含话题共 1439 个 UTF-16 单元，上限为 1000。\n"
    cli(publish, "本次未提交。正文含话题共 1439 个 UTF-16 单元，上限为 1000")
    held = root / "待核对" / src.name
    shutil.copyfile(src, inbox / src.name)
    with patch("time.time", return_value=time.time() + 10):
        cli(["--run", account])
    assert held.is_file() and "1439" in record.read_text().splitlines()[-1]
    for prepare_error in ("", f"PREPARE ERROR: {account} internal\n", f"PREPARE STOP: {src}\n"):
        cli(publish, "本次未提交。请查看图文准备日志")
    prepare_error = f"PREPARE STOP: {account} 正在处理其他任务。\n"
    cli(publish, "当前账号 正在处理其他任务")
    assert "1439" in (job / "prepare.log").read_text() and str(src) not in record.read_text()
    assert not launches and not marker.exists()
    prepare_error = None
    print("PASS current preparation errors, queue hold, stale log, private data, no submission")
    (job / "infra.json").write_text(json.dumps(dict(infra=True)))
    receipt.write_text(json.dumps(dict(before, state="accepted")))
    cli(publish, "上次任务")
    assert not launches
    receipt.write_text(json.dumps(before))
    cli(publish, "辅助功能")
    shutil.copyfile(src, inbox / src.name)
    with patch("time.time", return_value=time.time() + 10):
        cli(["--run", account])
    assert "当前账号 需要辅助功能" in record.read_text().splitlines()[-1]
    assert launches == ["blocked", "blocked"] and not marker.exists()
    for outcome in ["scheduled", "accepted"]:
        cli(publish, "回执不明确")
        marker.unlink()
        receipt.write_text(json.dumps(before))
    outcome = "listed"
    assert "已接受" in cli(publish).splitlines()[-1]
    assert "已接受" in record.read_text() and account not in record.read_text()
    cli(publish, "已有提交")
    assert launches == ["blocked", "blocked", "scheduled", "accepted", "listed"]
    assert src.read_bytes() == held.read_bytes() and not list(inbox.iterdir())
    print("PASS mock Live, stale receipt, access failure, no replay, scheduled refusal, success and duplicate")

    if sys.platform != "darwin":
        sys.exit(0)

    # Compile a preparation-only executable so the synthetic job cannot reach a browser or a model.
    tool = home / "main.swift"
    tool.write_text("""import Foundation
func logStep(_ message: String) { print(message) }
MainActor.assumeIsolated { ApxelPrepare.run(Array(CommandLine.arguments.dropFirst(2))) }
""")
    binary = home / "prepare"
    subprocess.run(["swiftc", "-swift-version", "5", "-target", "arm64-apple-macosx14.0", "-warnings-as-errors",
                    "Sources/Inference.swift", "Sources/ActionCard.swift", "Publisher/CalendarPlan.swift",
                    "Publisher/Draft.swift", "Publisher/TitleSource.swift", "Publisher/TitleRevision.swift",
                    "Publisher/PublisherBrain.swift", "Publisher/Prepare.swift", str(tool), "-o", str(binary)],
                   cwd=repo, check=True)
    extract = script.with_name("prepare.py")
    shutil.copyfile(repo / "Publisher/prepare.py", extract)
    src = home / "review_cards.zip"
    pic = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")
    with zipfile.ZipFile(src, "w") as archive:
        archive.writestr("card_01.png", pic)
        archive.writestr("copy.txt", "标题：原来的题目\n正文：本机推理。\n#测试")
    digest = hashlib.sha256(src.read_bytes()).hexdigest()
    job = jobs / ("job." + digest)
    marker = jobs / (digest + ".submitted")
    receipt = job / "receipt.json"
    preview = home / "preview"
    title = "MiniCPM 能边听边说吗？"
    run = subprocess.run
    run(["/usr/bin/python3", "-I", str(extract), str(src), str(preview)], check=True)
    data = json.loads((preview / "input.json").read_bytes())
    pin = hashlib.sha256(f"{title}\n{data['body']}\n{digest}".encode() + pic).hexdigest()
    (preview / "draft.json").write_text(json.dumps(dict(data, title=title)))
    (preview / "draft.sha256").write_text(pin)
    decision = dict(sourceDigest=digest, fingerprint=pin, infra=True)
    (preview / "infra.json").write_text(json.dumps(decision))
    before = dict(sourceDigest=digest, account=account, title=title, infra=True, requestedGroup="Agent4Infra")
    def reviewed_runner(cmd, **kwargs):
        if cmd[:3] == ["/usr/bin/python3", "-I", str(extract)]:
            assert Path(cmd[4]).parent == jobs
            return run(cmd, **kwargs)
        if cmd[1] == "--prepare-publish":
            assert cmd[4] == "--reviewed"
            return run([str(binary), *cmd[1:]], **kwargs)
        return mock_publisher(cmd, **kwargs)

    fake_live = reviewed_runner
    launches.clear()
    checked = cli(["--check-now", str(src)]).split()
    reviewed = ["--publish-reviewed", str(src), *checked, title, pin, "1", str(preview)]
    for i, replacement in [(4, "过期标题"), (5, "0" * 64), (6, "0"), (6, "false")]:
        altered = reviewed.copy()
        altered[i] = replacement
        cli(altered, "预览不符")
    (preview / "infra.json").write_text(json.dumps(dict(decision, fingerprint="a" * 64)))
    cli(reviewed, "分类与当前草稿不符")
    (preview / "infra.json").write_text(json.dumps(decision))
    image = Path(data["images"][0])
    image.write_bytes(b"changed")
    cli(reviewed, "无法解码")
    image.write_bytes(pic)
    changed = "被改的正文"
    changed_pin = hashlib.sha256(f"{title}\n{changed}\n{digest}".encode() + pic).hexdigest()
    (preview / "draft.json").write_text(json.dumps(dict(data, title=title, body=changed)))
    (preview / "draft.sha256").write_text(changed_pin)
    (preview / "infra.json").write_text(json.dumps(dict(decision, fingerprint=changed_pin)))
    cli([*reviewed[:5], changed_pin, *reviewed[6:]], "任务内容发生变化")
    cli(reviewed, "预览不符")
    (preview / "draft.json").write_text(json.dumps(dict(data, title=title)))
    (preview / "draft.sha256").write_text(pin)
    (preview / "infra.json").write_text(json.dumps(decision))
    with (jobs / "active.lock").open() as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        cli(reviewed, "已有发布任务")
    assert not launches and not marker.exists() and not job.exists() and not list(jobs.glob(".review-*"))
    print("PASS stale title, pin, classification, content and lock rejected without staging or submission")
    outcome = "blocked"
    cli(reviewed, "辅助功能")
    staged = json.loads((job / "draft.json").read_bytes())
    assert staged["title"] == title and staged["body"] == data["body"]
    assert staged["images"] == [str(job / "images/card_01.png")] and Path(staged["images"][0]).read_bytes() == pic
    assert json.loads((job / "infra.json").read_bytes()) == decision
    assert json.loads(receipt.read_bytes())["account"] == account
    (job / "infra.json").write_text(json.dumps(dict(decision, infra=False)))
    snapshot = {p: p.read_bytes() for p in job.rglob("*") if p.is_file()}
    cli(reviewed, "已有任务与确认的预览不符")
    assert snapshot == {p: p.read_bytes() for p in job.rglob("*") if p.is_file()}
    (job / "infra.json").write_text(json.dumps(decision))
    outcome = "listed"
    assert "已接受" in cli(reviewed)
    cli(reviewed, "已有提交")
    assert launches == ["blocked", "listed"] and marker.read_text() == job.name
    print("PASS real Swift preparation, exact approved title and original image, existing conflict preserved, mock listed once")
