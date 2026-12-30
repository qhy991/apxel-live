"""Apxel Live. Accept explicit ZIPs and service the user's drop folder."""
from datetime import datetime
import fcntl
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
from xml.parsers.expat import ExpatError

HERE = Path(__file__).resolve().parent
APP = HERE.parent.parent if HERE.name == "Resources" else Path.home() / "Applications/Apxel Live.app"
EXTRACT = ["/usr/bin/python3", "-I", str(APP / "Contents/Resources/prepare.py")]
LIVE = str(APP / "Contents/MacOS/ApxelDesk")
JOBS = Path.home() / "Library/Application Support/Apxel Publisher/Jobs"
ROOT = Path.home() / "Apxel"
INBOX = ROOT / "待发布"
LABEL = "com.apxel.Desk.Publisher.Queue"
AGENT = Path.home() / "Library/LaunchAgents" / (LABEL + ".plist")
SERVICE = ["/usr/bin/python3", "-I", "-u", str(APP / "Contents/Resources/inbox.py"), "--run"]


def archives(folder):
    files = (item for item in folder.iterdir()
             if not item.name.startswith(".") and item.suffix.lower() == ".zip"
             and not item.is_symlink() and item.is_file())
    return sorted(files, key=lambda p: (p.stat().st_birthtime, p.name))


def discover():
    for path in archives(Path.home() / "Downloads"):
        since = datetime.fromtimestamp(path.stat().st_birthtime)
        if since.date() == datetime.now().date() and "cards" in path.stem.lower():
            print(since.isoformat(timespec="seconds"), path.name)


def digest(path):
    if path.suffix.lower() != ".zip" or path.is_symlink() or not path.is_file():
        raise ValueError("请选择 ZIP 文件")
    if not 0 < path.stat().st_size <= 256 * 1024 * 1024:
        raise ValueError("压缩包大小无效")
    return hashlib.sha256(path.read_bytes()).hexdigest()


def eligible(path):
    if path.name.startswith("."):
        raise ValueError("请先把隐藏的 ZIP 文件改成普通文件名")
    source = digest(path)
    if (JOBS / (source + ".submitted")).exists():
        raise ValueError("本素材已有提交记录")
    if (INBOX / path.name).exists():
        raise ValueError("待发布队列中已有同名文件")
    size = path.stat().st_size
    if any(item.stat().st_size == size and digest(item) == source for item in archives(INBOX)):
        raise ValueError("本素材已在待发布队列中")
    return source


def add(path):
    source = eligible(path)
    dest = INBOX / path.name
    with tempfile.TemporaryDirectory(dir=INBOX) as temp:
        copy = Path(temp) / path.name
        shutil.copyfile(path, copy)
        if digest(copy) != source:
            raise ValueError("复制期间压缩包发生变化")
        os.link(copy, dest)
    print("已投递", dest.name, flush=True)


def retry(name):
    if name != Path(name).name:
        raise ValueError("只能重试待核对目录中的文件")
    held = ROOT / "待核对" / name
    source = digest(held)
    job = JOBS / ("job." + source)
    receipt = json.loads((job / "receipt.json").read_bytes())
    if ((JOBS / (source + ".submitted")).exists() or receipt["sourceDigest"] != source or
            receipt["state"] not in ("configuring", "checking_preview", "starting_browser",
                                     "choosing_images", "uploading", "verified", "awaiting_accessibility")):
        raise ValueError("无法确认上次任务未提交")
    os.link(held, INBOX / name)
    held.unlink()
    print("重新投递", name)


def reviewed_job(path, source, account, review):
    job = JOBS / ("job." + source)
    if job.is_symlink():
        raise ValueError("任务路径异常")
    with tempfile.TemporaryDirectory(prefix=".review-", dir=JOBS) as temp:
        extracted = subprocess.run([*EXTRACT, str(path), temp], capture_output=True)
        if extracted.returncode or json.loads((Path(temp) / "input.json").read_bytes())["sourceDigest"] != source:
            raise ValueError("无法核对原 ZIP，请重新预览。")
        result = subprocess.run([LIVE, "--prepare-publish", str(job), account, "--reviewed", temp, *review],
                                capture_output=True, text=True)
        if result.returncode:
            raise ValueError(stop_reason(result.stderr, account, "无法核对已确认的图文，请重新预览。", "PREPARE STOP: "))
    return job


def stage(path, source, account):
    job = JOBS / ("job." + source)
    if job.is_symlink() or (JOBS / (source + ".submitted")).exists():
        raise ValueError("已提交或任务路径异常")
    try:
        job.mkdir(mode=0o700, exist_ok=True)
        manifest = job / "input.json"
        with (job / "prepare.log").open("a+", encoding="utf-8", errors="replace") as log:
            if not manifest.exists():
                extraction = subprocess.run([*EXTRACT, str(path), str(job)], stderr=log)
                if extraction.returncode:
                    raise ValueError("ZIP 解压失败，本次未提交。请检查图片编号和文案文件。")
            if json.loads(manifest.read_bytes())["sourceDigest"] != source:
                raise ValueError("压缩包在准备期间发生变化，本次未提交。")
            start = log.seek(0, os.SEEK_END)
            result = subprocess.run([LIVE, "--prepare-publish", str(job), account, "--classify"],
                                    stdout=log, stderr=subprocess.STDOUT)
            if result.returncode:
                log.seek(start)
                reason = stop_reason(log.read(), account, "请查看图文准备日志。", "PREPARE STOP: ")
                raise ValueError("图文准备失败，本次未提交。" + reason)
        info = json.loads((job / "infra.json").read_bytes())
        record = json.loads((job / "receipt.json").read_bytes())
        print(path.name, job.name, "images", record["images"], "infra", info["infra"], flush=True)
    except (OSError, KeyError, TypeError, json.JSONDecodeError, UnicodeError):
        raise ValueError("图文准备失败，本次未提交。请检查本机任务文件。") from None
    return job


def propose_title(name):
    if Path(name).name != name or not name.startswith("job."):
        raise ValueError("请指定原发布任务")
    job = JOBS / name
    if job.is_symlink():
        raise ValueError("无效的任务目录")
    record = json.loads((job / "receipt.json").read_bytes())
    filename = record["archive"]
    if Path(filename).name != filename:
        raise ValueError("无效的归档文件名")
    source = ROOT / "已排期" / filename
    if digest(source) != record["sourceDigest"]:
        raise ValueError("已排期的 ZIP 与原始素材不符")
    with tempfile.TemporaryDirectory(dir=job) as temp:
        subprocess.run([*EXTRACT, str(source), temp], check=True)
        subprocess.run([LIVE, "--prepare-publish", str(job), record["account"], "--propose-title",
                        str(Path(temp) / "input.json")], check=True)


def archive(path, folder, message):
    target = ROOT / folder
    target.mkdir(mode=0o700, exist_ok=True)
    dest = target / path.name
    if dest.exists():
        dest = target / (str(time.time_ns()) + "-" + path.name)
    os.link(path, dest)
    path.unlink()
    log_delivery(folder, dest.name, message)
    print(folder, dest.name, message, flush=True)


def log_delivery(action, name, message):
    with (ROOT / "投递记录.txt").open("a", encoding="utf-8") as f:
        print(datetime.now().isoformat(timespec="seconds"), action, name, message, file=f)


def launch(job, mode, account, *args):
    log = job / ("session-" + str(time.time_ns()) + ".log")
    # Run the bundle executable itself. macOS hands an app started through /usr/bin/open the
    # accessibility grant of the process that started it, so publishing then stops in
    # awaiting_accessibility however the app is authorized in System Settings.
    with log.open("x", encoding="utf-8") as out, log.with_suffix(".err").open("x", encoding="utf-8") as err:
        subprocess.run([str(APP / "Contents/MacOS/ApxelDesk"), mode, str(job), account, *args],
                       stdout=out, stderr=err, check=True)
    return log


def configured_account():
    try:
        config = plistlib.loads(AGENT.read_bytes())
        args = config["ProgramArguments"]
        if (config["Label"] == LABEL and isinstance(args, list) and args[:-1] == SERVICE
                and isinstance(args[-1], str) and args[-1].strip()):
            return args[-1]
    except (OSError, ValueError, KeyError, TypeError, plistlib.InvalidFileException, ExpatError):
        pass
    raise ValueError("未找到匹配的 Apxel Live 发布账号，请检查后台队列配置。")


def stop_reason(output, account, fallback, prefix="APXEL STOP: "):
    for line in reversed(output.splitlines()):
        if line.startswith(prefix):
            reason = line.removeprefix(prefix).replace(account, "当前账号")
            return fallback if "/" in reason or "\\" in reason else reason
    return fallback


def immediate(path, confirmation, review=None):
    source = eligible(path)
    account = configured_account()
    check = subprocess.run([LIVE, "--check-publish-now", account], capture_output=True, text=True)
    available = re.fullmatch(r"AVAILABLE (\d{4}-\d{2}-\d{2})", check.stdout.strip())
    if check.returncode or not available:
        raise ValueError(stop_reason(check.stdout, account, "无法核实发布日期或提交记录，尚未提交。"))
    day = available[1]
    token = hashlib.sha256(f"{day}\0{account}\0{source}".encode()).hexdigest()
    if not confirmation:
        if os.environ.get("APXEL_MENU_PROGRESS") == "1":
            print(day, token, source)
        else:
            print(day, token)
        return
    if confirmation != [day, token]:
        raise ValueError("日期、账号或 ZIP 内容已变化，请重新确认。")
    job = reviewed_job(path, source, account, review) if review else stage(path, source, account)
    receipt = job / "receipt.json"
    before = json.loads(receipt.read_bytes())
    if (before["sourceDigest"] != source or before["account"] != account
            or (review and before.get("title") != review[0])
            or before["state"] in ("submitting", "accepted", "listed", "scheduled")):
        raise ValueError("无法确认上次任务未提交，请先核对笔记管理。")
    if digest(path) != source:
        raise ValueError("准备期间 ZIP 已变化，请重新确认。")
    log = launch(job, "--publish-now", account, day)
    marker = JOBS / (source + ".submitted")
    if not marker.exists():
        raise ValueError(stop_reason(log.read_text() if log.exists() else "", account,
                                     "未取得提交记录，请核对发布日志。"))
    record = json.loads(receipt.read_bytes())
    if (marker.read_text() != job.name or not isinstance(record, dict) or record.get("sourceDigest") != source
            or record.get("account") != account or "scheduledFor" in record
            or (review and (record.get("title") != review[0] or record.get("infra") is not (review[2] == "1")))
            or record.get("state") != "listed"):
        raise ValueError("已尝试提交，回执不明确。请核对笔记管理，切勿重发。")
    return "小红书已接受本次即时提交，已在笔记管理中找到笔记。"


def run(account):
    for path in archives(INBOX):
        stamp = path.stat()
        if time.time() - max(stamp.st_mtime, stamp.st_ctime) < 5:
            continue
        try:
            source = digest(path)
            marker = JOBS / (source + ".submitted")
            if marker.exists():
                archive(path, "待核对", "已有提交标记，不重发")
                continue
            job = stage(path, source, account)
            if digest(path) != source:
                raise ValueError("已投递压缩包发生变化")
            log = launch(job, "--schedule", account)
            record = json.loads((job / "receipt.json").read_bytes())
            state = record["state"]
            if state in ("waiting_slot", "waiting_unlock") and not marker.exists():
                return
            if digest(path) != source:
                raise ValueError("运行期间压缩包发生变化")
            if marker.exists() and marker.read_text() == job.name and state in ("listed", "scheduled", "accepted"):
                group = record.get("requestedGroup", "未关联群聊")
                archive(path, "已排期", f'{record["scheduledFor"]} {group} {state}')
                continue
            reason = stop_reason(log.read_text() if log.exists() else "", account, "请核对回执。")
            archive(path, "待核对", reason)
            return
        except (ValueError, OSError, KeyError, TypeError, subprocess.CalledProcessError) as error:
            if path.exists():
                archive(path, "待核对", str(error) if type(error) is ValueError else "无法确认提交结果，请核对发布日志和笔记管理。")
            print("QUEUE STOP", type(error).__name__, flush=True)
            return


def install(account):
    AGENT.parent.mkdir(exist_ok=True)
    script = APP / "Contents/Resources/inbox.py"
    if not script.is_file() or not account.strip():
        raise ValueError("请先安装 Apxel Live 并指定账号")
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(APP)], check=True)
    config = dict(Label=LABEL, RunAtLoad=True, StartInterval=60, WatchPaths=[str(INBOX)],
                  ProgramArguments=[*SERVICE, account],
                  StandardOutPath=str(JOBS.parent / "queue.log"), StandardErrorPath=str(JOBS.parent / "queue.err"))
    domain = "gui/" + str(os.getuid())
    if AGENT.exists():
        if plistlib.loads(AGENT.read_bytes()) != config:
            raise ValueError("已有其他队列配置")
        if subprocess.run(["/bin/launchctl", "print", domain + "/" + LABEL], stdout=subprocess.DEVNULL,
                          stderr=subprocess.DEVNULL).returncode == 0:
            return
    else:
        with AGENT.open("xb") as f:
            plistlib.dump(config, f)
    subprocess.run(["/bin/launchctl", "bootstrap", domain, str(AGENT)], check=True)


def main(argv):
    os.umask(0o077)
    if argv == ["--discover"]:
        discover()
        return
    INBOX.mkdir(mode=0o700, exist_ok=True, parents=True)
    JOBS.mkdir(mode=0o700, exist_ok=True, parents=True)
    if argv[:1] == ["--install"] and len(argv) == 2:
        install(argv[1])
        return
    with (JOBS / "queue.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            if argv[:1] == ["--run"]:
                return
            sys.exit("队列正在处理任务，请稍后再试。")
        if (len(argv) == 2 and argv[0] == "--check-now") or (len(argv) == 4 and argv[0] == "--publish-now") or (
                len(argv) == 8 and argv[0] == "--publish-reviewed"):
            path = Path(argv[1]).absolute()
            try:
                result = immediate(path, argv[2:4], argv[4:])
            except (ValueError, OSError, KeyError, TypeError, subprocess.CalledProcessError) as error:
                message = str(error) if type(error) is ValueError else "无法确认提交结果，请查看发布日志和笔记管理。"
                if argv[0] != "--check-now":
                    log_delivery("立即发布", path.name, message)
                sys.exit(message)
            if result:
                log_delivery("立即发布", path.name, result)
                print(result)
        elif argv[:1] == ["--add"] and len(argv) > 1:
            for filename in argv[1:]:
                try:
                    add(Path(filename).absolute())
                except (ValueError, OSError) as error:
                    sys.exit(str(error))
        elif len(argv) == 2 and argv[0] == "--retry":
            retry(argv[1])
        elif len(argv) == 2 and argv[0] == "--propose-title":
            propose_title(argv[1])
        elif len(argv) == 2 and argv[0] == "--prepare":
            for path in archives(INBOX):
                stage(path, digest(path), argv[1])
        elif len(argv) == 2 and argv[0] == "--run":
            run(argv[1])
        else:
            sys.exit("Usage: inbox.py --check-now ZIP | --publish-now ZIP DAY TOKEN | --publish-reviewed ZIP DAY TOKEN TITLE PIN INFRA PREVIEW_DIR | --discover | --add ZIP ... | --retry NAME | --propose-title JOB | --install ACCOUNT | --prepare ACCOUNT | --run ACCOUNT")


if __name__ == "__main__":
    main(sys.argv[1:])
