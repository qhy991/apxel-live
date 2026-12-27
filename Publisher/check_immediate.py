from contextlib import redirect_stdout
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
import tempfile
import time
from unittest.mock import patch


with tempfile.TemporaryDirectory() as tmp, patch.dict(os.environ, HOME=str(Path(tmp).resolve())):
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

    def fake_live(cmd, **kwargs):
        if cmd[:2] == ["/usr/bin/python3", "-I"]:
            assert cmd[2:] == [str(script.with_name("prepare.py")), str(src), str(job)]
            print(f"invalid ZIP {src}", file=kwargs["stderr"])
            return subprocess.CompletedProcess(cmd, 1)
        if cmd[0] == str(app / "Contents/MacOS/ApxelDesk"):
            if cmd[1] == "--check-publish-now" and cmd[2] in (account, "SecondFixture"):
                output = f"AVAILABLE {day}\n" if records_valid else f"APXEL STOP: {account} 记录不完整\n"
                return subprocess.CompletedProcess(cmd, 0 if records_valid else 1, stdout=output)
            assert cmd[1:] == ["--prepare-publish", str(job), account, "--classify"]
            if prepare_error is not None:
                os.write(kwargs["stdout"].fileno(), prepare_error.encode())
                return subprocess.CompletedProcess(cmd, 1)
            return subprocess.CompletedProcess(cmd, 0)
        expected = (["--schedule", str(job), account] if (inbox / src.name).exists()
                    else ["--publish-now", str(job), account, day])
        assert cmd[0] == "/usr/bin/open" and cmd[cmd.index("--args")-1:] == [str(app), "--args", *expected]
        launches.append(outcome)
        log = Path(cmd[cmd.index("--stdout")+1])
        if outcome == "blocked":
            log.write_text(f"APXEL STOP: {account} 需要辅助功能\n")
        else:
            marker.write_text(job.name)
            saved = dict(before, state="listed")
            if outcome == "accepted":
                saved["state"] = "accepted"
            if outcome == "scheduled":
                saved["scheduledFor"] = day + " 20:00"
            receipt.write_text(json.dumps(saved))
        return subprocess.CompletedProcess(cmd, 0)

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
