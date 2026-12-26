from pathlib import Path
import tempfile,zipfile,subprocess,base64,json,hashlib,fcntl,os
pic=base64.b64decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=')
app=Path.cwd()/"build"/"release.noindex"/"Apxel Live.app"/"Contents"
with tempfile.TemporaryDirectory(dir=Path.cwd()/"build") as root:
    base=Path(root).resolve()
    path=base/'fixture.zip'
    with zipfile.ZipFile(path,'w') as z:
        z.writestr('card_02.png',pic)
        z.writestr('card_01.png',pic)
        z.writestr('xiaohongshu_copywriting.txt','标题：本机测试笔记\n正文：合成检查。\n\n#卡片 #图片')
    def enqueue(source):
        return subprocess.run(['/usr/bin/python3','-I',str(app/'Resources/inbox.py'),'--add',str(source)],
                              env=dict(os.environ,HOME=str(base)),capture_output=True,text=True,timeout=15)
    inbox=base/'Apxel'/'待发布'
    hidden=base/'.hidden.zip'
    hidden.write_bytes(path.read_bytes())
    assert enqueue(hidden).returncode!=0
    assert enqueue(path).returncode==0 and (inbox/path.name).read_bytes()==path.read_bytes()
    assert enqueue(path).returncode!=0
    renamed=base/'renamed.zip'
    renamed.write_bytes(path.read_bytes())
    assert enqueue(renamed).returncode!=0 and list(inbox.iterdir())==[inbox/path.name]
    print('PASS isolated inbox, hidden ZIP, duplicate name and duplicate content')
    def prep(j):
        r=subprocess.run(['/usr/bin/python3','-I',str(app/'Resources/prepare.py'),str(path),str(j)],capture_output=True,text=True)
        assert r.returncode==0,r
        return json.loads((j/'input.json').read_text())
    def draft(j,*args):
        return subprocess.run([str(app/'MacOS/ApxelDesk'),'--prepare-publish',str(j),'Synthetic',*args],capture_output=True,text=True,timeout=15)
    job=base/'first'
    for mode in ['--schedule','--revise-title']:
        refusal=subprocess.run([str(app/'MacOS/ApxelDesk'),mode,str(job),'Synthetic'],
                               capture_output=True,text=True,timeout=15)
        assert refusal.returncode!=0 and '非本机任务' in refusal.stdout+refusal.stderr,refusal
    print('PASS Live routes rejected foreign jobs before browser access')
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
    original = dict(sourceDigest=data['sourceDigest'], title=data['title'], account="Synthetic",
                    scheduledFor="2026-12-27 20:00", state="listed", infra=True, requestedGroup="Agent4Infra")
    receipt.write_text(json.dumps(original))
    recovered=base/'recovered.json'
    recovered.write_text(json.dumps({**data,'title':'批量推理性能实测','body':'不匹配的正文'}))
    command=('--propose-title',str(recovered))
    change=job/'title-revision.json'
    assert draft(job,*command).returncode!=0 and not change.exists()
    recovered.write_text(json.dumps({**data,'title':'批量推理性能实测'}))
    assert draft(job,*command).returncode==0
    proposed=json.loads(change.read_text())
    assert proposed['stage']=='proposed' and proposed['newTitle']=='批量推理性能实测'
    assert proposed['oldTitle']==original['title'] and proposed['scheduledFor']==original['scheduledFor']
    assert draft(job,*command).returncode!=0 and json.loads(change.read_text())==proposed
    assert json.loads(receipt.read_text())==original and (base/(data['sourceDigest']+'.submitted')).read_text()=='first'
    print('PASS title-only proposal, unchanged original, refusal on different body or repeated proposal')
    (job/'images'/'extra.png').write_bytes(pic)
    invalid=draft(job)
    assert invalid.returncode!=0 and '目录' in invalid.stderr,invalid
    long_title='LocalEngine 在统一内存上的批量推理和显存占用实测'
    with zipfile.ZipFile(path,'w') as z:
        z.writestr('card_01.png',pic)
        z.writestr('copy.txt','标题：'+long_title+'\n正文：测试笔记')
    assert prep(base/'long')['title']==long_title
    print('PASS paired ordering, extraction, image checks, 2 tags, cached classification, invalid decisions, active lock, pin, submission receipt, duplicate lock, changed directory refusal')
    print('PASS retained complete long author title for compression')
