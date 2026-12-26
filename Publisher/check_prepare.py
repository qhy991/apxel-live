from pathlib import Path
import tempfile,zipfile,subprocess,base64,json,hashlib
pic=base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=')
with tempfile.TemporaryDirectory(dir=Path.cwd()/"build"/"publisher") as root:
    base=Path(root).resolve()
    path=base/'fixture.zip'
    with zipfile.ZipFile(path,'w') as z:
        z.writestr('card_02.png',pic)
        z.writestr('card_01.png',pic)
        z.writestr('xiaohongshu_copywriting.txt','标题：本机测试笔记\n正文：合成检查。\n\n#卡片 #图片')
    def prep(j):
        r=subprocess.run(['/usr/bin/python3','-I','Publisher/prepare.py',str(path),str(j)],capture_output=True,text=True)
        assert r.returncode==0,r
        return json.loads((j/'input.json').read_text())
    def draft(j):
        return subprocess.run(['build/publisher/ApxelPrepare',str(j),'Synthetic'],capture_output=True,text=True,timeout=15)
    job=base/'first'
    data=prep(job)
    assert data['sourceDigest']==hashlib.sha256(path.read_bytes()).hexdigest()
    assert [Path(p).name for p in data['images']]==['card_01.png','card_02.png']
    r=draft(job)
    print(r.stdout,r.stderr)
    assert r.returncode==0
    assert json.loads((job/'receipt.json').read_text())['topics']==2
    (base/(data['sourceDigest']+'.submitted')).write_text('first')
    j2=base/'other'
    prep(j2)
    repeat=draft(j2)
    assert repeat.returncode!=0 and '禁止重复' in repeat.stderr,repeat
    (job/'images'/'extra.png').write_bytes(pic)
    invalid=draft(job)
    assert invalid.returncode!=0 and '目录' in invalid.stderr,invalid
    print('PASS paired ordering, extraction, image checks, 2 tags, duplicate lock, changed directory refusal')
