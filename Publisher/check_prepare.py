from pathlib import Path
import tempfile,zipfile,subprocess,base64,json,hashlib,fcntl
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
    def draft(j,*args):
        return subprocess.run(['build/publisher/ApxelPrepare',str(j),'Synthetic',*args],capture_output=True,text=True,timeout=15)
    job=base/'first'
    data=prep(job)
    assert data['sourceDigest']==hashlib.sha256(path.read_bytes()).hexdigest()
    assert [Path(p).name for p in data['images']]==['card_01.png','card_02.png']
    r=draft(job)
    print(r.stdout,r.stderr)
    assert r.returncode==0
    assert json.loads((job/'receipt.json').read_text())['topics']==2
    decision=job/'infra.json'
    assert not decision.exists()
    pin=(job/'draft.sha256').read_text()
    for infra in [True,False]:
        saved=dict(sourceDigest=data['sourceDigest'],fingerprint=pin,infra=infra)
        decision.write_text(json.dumps(saved))
        result=draft(job,'--classify')
        assert result.returncode==0 and not result.stderr and f'infra={str(infra).lower()}' in result.stdout,result
    for invalid in [dict(fingerprint='0'*64),dict(sourceDigest='f'*64),dict(infra='false')]:
        decision.write_text(json.dumps({**saved,**invalid}))
        assert draft(job,'--classify').returncode!=0
    decision.write_text(json.dumps(saved))
    with (base/'active.lock').open('rb') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX)
        assert '正在进行' in draft(job,'--classify').stderr
    (job/'draft.sha256').write_text('0'*64)
    assert draft(job,'--classify').returncode!=0 and (job/'draft.sha256').read_text()=='0'*64
    (job/'draft.sha256').write_text(pin)
    (base/(data['sourceDigest']+'.submitted')).write_text('first')
    receipt=job/'receipt.json'
    receipt.write_text(json.dumps(dict(state='listed')))
    assert '禁止重复' in draft(job,'--classify').stderr and json.loads(receipt.read_text())==dict(state='listed')
    j2=base/'other'
    prep(j2)
    repeat=draft(j2)
    assert repeat.returncode!=0 and '禁止重复' in repeat.stderr,repeat
    (job/'images'/'extra.png').write_bytes(pic)
    invalid=draft(job)
    assert invalid.returncode!=0 and '目录' in invalid.stderr,invalid
    print('PASS paired ordering, extraction, image checks, 2 tags, cached classification, invalid decisions, active lock, pin, submission receipt, duplicate lock, changed directory refusal')
