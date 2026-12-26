"""Prepare one Apxel image post in a caller-owned job directory."""
import hashlib
import io
import json
import os
from pathlib import Path, PurePosixPath
import re
import stat
import sys
import tempfile
import zipfile

MIB = 1024 * 1024


class InvalidPost(Exception):
    pass


def pick_members(archive):
    files = archive.infolist()
    if len(files) > 256 or sum(f.file_size for f in files) > 256 * MIB:
        raise InvalidPost("archive_limit")
    images, copies = {}, []
    for member in files:
        name = member.orig_filename
        path = PurePosixPath(name)
        kind = stat.S_IFMT(member.external_attr >> 16)
        if (not path.parts or path.is_absolute() or ".." in path.parts or "\\" in name
                or "\x00" in name or ":" in name or member.flag_bits & 1
                or kind not in (0, stat.S_IFDIR if member.is_dir() else stat.S_IFREG)):
            raise InvalidPost("unsafe_entry")
        if member.is_dir() or any(part.startswith(".") or part == "__MACOSX" for part in path.parts):
            continue
        ext = path.suffix.lower()
        if ext in (".txt", ".md"):
            copies.append(member)
        elif ext in (".png", ".jpg", ".jpeg"):
            if not 0 < member.file_size <= 32 * MIB:
                raise InvalidPost("image_limit")
            number = re.search(r"(?:^|[_ -]|card|slide|page)([0-9]{1,3})(?=$|[_ -])", path.stem, re.I)
            if not number or int(number[1]) in images:
                raise InvalidPost("ambiguous_image_order")
            images[int(number[1])] = member
    if not 1 <= len(images) <= 18 or sorted(images) != list(range(1, len(images) + 1)):
        raise InvalidPost("missing_or_excess_images")
    if len(copies) > 1:
        copies = [f for f in copies if re.search(
            r"copywriting|文案|(?:^|[-_ ])(?:copy|caption|post)$", PurePosixPath(f.filename).stem, re.I)]
    if len(copies) != 1 or copies[0].file_size > 65536:
        raise InvalidPost("ambiguous_or_missing_copy")
    return [images[i] for i in sorted(images)], copies[0]


def caption(raw):
    text = raw.decode("utf-8-sig").strip()
    if "\x00" in text:
        raise InvalidPost("invalid_text")
    header = re.compile(
        r"^[ \t]*(?:#{1,3}[ \t]+)?(?:【([^】]+)】[ \t]*[:：]?|([^\s:：]+)[ \t]*(?:[:：]|$))[ \t]*"
    )
    title = ""
    lines = text.splitlines(keepends=True)
    out = []
    seen = set()
    for i, line in enumerate(lines):
        match = header.match(line.rstrip("\r\n"))
        label = (match[1] or match[2]).lower() if match else ""
        value = line[match.end():] if match else line
        if label in ("标题", "小红书标题", "title"):
            if "title" in seen or "body" in seen or out:
                raise InvalidPost("ambiguous_title")
            seen.add("title")
            title = value.strip()
        elif label in ("正文", "笔记正文", "小红书正文", "body"):
            if "body" in seen or out or ("title" in seen and not title):
                raise InvalidPost("ambiguous_copy")
            seen.add("body")
            out.append(value)
        elif label in ("标签", "话题", "话题标签", "hashtags", "tags") and (
                value + "".join(lines[i + 1:])).lstrip().startswith("#"):
            if value.strip():
                out.append(value)
        elif "title" in seen and not out and not title:
            title = line.strip()
        elif out or line.strip():
            out.append(line)
    body = "".join(out).strip()
    if not body:
        raise InvalidPost("missing_body")
    return title if len(title) <= 20 else "", body


def prepare(source, job):
    if not source.is_absolute() or source.suffix.lower() != ".zip" or not source.is_file() or source.is_symlink():
        raise InvalidPost("missing_archive")
    if source.stat().st_size > 256 * MIB:
        raise InvalidPost("archive_limit")
    data = source.read_bytes()
    job.mkdir(mode=0o700, exist_ok=True)
    if job.is_symlink() or job.stat().st_uid != os.getuid() or job.stat().st_mode & 0o022:
        raise InvalidPost("unsafe_job")
    job = job.resolve()
    images = job / "images"
    manifest = job / "input.json"
    if manifest.exists() or manifest.is_symlink():
        raise InvalidPost("job_exists")
    with zipfile.ZipFile(io.BytesIO(data)) as archive, tempfile.TemporaryDirectory(dir=job) as temp:
        cards, copy = pick_members(archive)
        title, body = caption(archive.read(copy))
        paths = []
        for n, card in enumerate(cards, 1):
            content = archive.read(card)
            if content.startswith(b"\x89PNG\r\n\x1a\n"):
                extension = "png"
            elif content.startswith(b"\xff\xd8\xff"):
                extension = "jpg"
            else:
                raise InvalidPost("invalid_image")
            filename = f"card_{n:02d}.{extension}"
            (Path(temp) / filename).write_bytes(content)
            paths.append(str(images / filename))
        result = dict(images=paths, title=title, body=body, archive=source.name,
                      sourceDigest=hashlib.sha256(data).hexdigest())
        images.mkdir(mode=0o700)
        for filename in paths:
            os.link(Path(temp) / Path(filename).name, filename)
        staged = Path(temp) / "input.json"
        staged.write_text(json.dumps(result, ensure_ascii=False), encoding="utf-8")
        os.link(staged, manifest)
    print("prepared", len(cards))


if __name__ == "__main__":
    os.umask(0o077)
    if len(sys.argv) != 3:
        sys.exit("usage: prepare.py /absolute/archive.zip /private/job")
    try:
        prepare(Path(sys.argv[1]), Path(sys.argv[2]))
    except InvalidPost as error:
        sys.exit(str(error))
    except Exception as error:
        sys.exit("preparation_failed_" + type(error).__name__)
