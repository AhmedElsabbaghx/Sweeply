"""Manual-only root preparation/cleanup of exactly the generated service in config.json.
Never run through an agent tool. No shell strings, rm, permanent deletion, or broad permissions.
"""
import ctypes,errno,hashlib,json,os,pathlib,plistlib,pwd,re,stat,subprocess,sys,time
qa=pathlib.Path(__file__).resolve().parents[2]/'.build/system-service-native'
cfg=json.loads((qa/'config.json').read_text())
fixture=pathlib.Path(cfg['fixture']);service=pathlib.Path(cfg['service']);program=pathlib.Path(cfg['program'])
assert os.geteuid()==0 and len(sys.argv)==2 and sys.argv[1] in ('prepare','cleanup')
account=pwd.getpwuid(cfg['uid'])
assert cfg['uid']!=0 and cfg['home']==account.pw_dir
assert fixture.parent==pathlib.Path(cfg['home'])/'Library/Caches' and fixture.name.startswith('Sweeply-System-Service-QA-')
assert service.parent==pathlib.Path('/Library/LaunchDaemons') and service.name==cfg['label']+'.plist'
assert re.fullmatch(r'test\.sweeply\.system-removal\.qa\.[a-f0-9-]{36}',cfg['label'])
assert program==fixture/'Applications/SystemServiceFixture.app/Contents/MacOS/helper'
assert fixture.resolve()==fixture and program.resolve()==program
assert (fixture/'fixture-label.txt').read_text()==cfg['label']
assert hashlib.sha256(program.read_bytes()).hexdigest()==cfg['programHash']
def directory(path):
    fd=os.open('/',os.O_SEARCH)
    try:
        for part in pathlib.Path(path).parts[1:]:
            nextfd=os.open(part,os.O_SEARCH|os.O_NOFOLLOW,dir_fd=fd)
            os.close(fd);fd=nextfd
        return fd
    except:
        os.close(fd);raise
def command(args):
    return subprocess.run(['/bin/launchctl']+args,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
def field(text,key):
    values=[line.strip()[len(key)+3:] for line in text.splitlines() if line.strip().startswith(key+' = ')]
    return values[0] if len(values)==1 else None
target='system/'+cfg['label']
fixturefd=directory(fixture);systemfd=directory(service.parent)
try:
    fixtureStat=os.fstat(fixturefd)
    assert fixtureStat.st_uid==cfg['uid']
    payload=(fixture/'service.plist').read_bytes()
    info=plistlib.loads(payload)
    assert info['Label']==cfg['label'] and info['ProgramArguments']==[str(program)]
    assert info['AssociatedBundleIdentifiers']==['test.sweeply.system-removal.fixture']
    job=command(['print',target])
    if sys.argv[1]=='prepare':
        assert job.returncode==113, 'Unique fixture label is already registered or unknown'
        assert not service.exists(), 'Unique destination already exists'
        fd=os.open(service.name,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o644,dir_fd=systemfd)
        try:
            os.fchmod(fd,0o644)
            data=memoryview(payload)
            while data:
                n=os.write(fd,data);assert n>0;data=data[n:]
            os.fsync(fd);created=os.fstat(fd)
        finally:os.close(fd)
        record=dict(device=created.st_dev,inode=created.st_ino,fixtureDevice=fixtureStat.st_dev,fixtureInode=fixtureStat.st_ino,
                    payloadHash=hashlib.sha256(payload).hexdigest(),label=cfg['label'],programHash=cfg['programHash'])
        fd=os.open('fixture-setup.json',os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o644,dir_fd=fixturefd)
        try:os.write(fd,json.dumps(record,indent=2).encode());os.fchmod(fd,0o644)
        finally:os.close(fd)
        result=command(['bootstrap','system',str(service)])
        print('bootstrap status:',result.returncode)
        if result.returncode: print(result.stderr[:1000])
        assert result.returncode==0, 'Preparation failed; use cleanup on this exact fixture'
        actual=os.stat(service,follow_symlinks=False)
        print('fixture owner:',actual.st_uid,'mode:',oct(stat.S_IMODE(actual.st_mode)),'path:',service)
        print('Only the synthetic service was registered.')
    else:
        fd=os.open('fixture-setup.json',os.O_RDONLY|os.O_NOFOLLOW,dir_fd=fixturefd)
        try:
            evidenceStat=os.fstat(fd);assert evidenceStat.st_uid==0 and evidenceStat.st_mode&0o022==0
            record=json.loads(os.read(fd,8192))
        finally:os.close(fd)
        assert record['label']==cfg['label'] and record['programHash']==cfg['programHash']
        assert (fixtureStat.st_dev,fixtureStat.st_ino)==(record['fixtureDevice'],record['fixtureInode'])
        pid=None
        if job.returncode==0:
            assert field(job.stdout,'path')==str(service) and field(job.stdout,'program')==str(program)
            raw=field(job.stdout,'pid');pid=int(raw) if raw else None
            stopped=command(['bootout',target]);assert stopped.returncode==0
        else:assert job.returncode==113, 'Unknown registration state; do not proceed'
        assert command(['print',target]).returncode==113
        if pid:
            libproc=ctypes.CDLL('/usr/lib/libproc.dylib')
            def still_same():
                buffer=ctypes.create_string_buffer(4096)
                n=libproc.proc_pidpath(pid,buffer,len(buffer))
                return n>0 and buffer.value.decode()==str(program)
            for _ in range(60):
                if not still_same():break
                time.sleep(.05)
            assert not still_same(), 'Synthetic process remains; files left in place'
        source=service
        if not service.exists():
            candidates=[]
            history=fixture/'History'
            if history.exists():
                for file in history.glob('*.json'):
                    entry=json.loads(file.read_text())
                    if entry.get('originalURL')!=service.as_uri():continue
                    value=entry.get('trashURL')
                    if not value:continue
                    from urllib.parse import urlparse,unquote
                    parsed=urlparse(value);assert parsed.scheme=='file' and not parsed.netloc
                    candidate=pathlib.Path(unquote(parsed.path))
                    if candidate.parent!=pathlib.Path(cfg['home'])/'.Trash' or not candidate.name.endswith(service.name):
                        continue
                    entry_id = entry.get('id', '')
                    assert re.fullmatch(r'[A-F0-9-]{36}', entry_id)
                    recovery = fixture/'ServiceRecovery'/entry_id/candidate.name
                    for location in (candidate, fixture/candidate.name, recovery):
                        if location.exists():candidates.append(location)
            candidates=list(dict.fromkeys(candidates))
            assert len(candidates)==1, 'Cannot identify the exact synthetic Trash item or Finder-staged copy'
            source=candidates[0]
        sourcefd=directory(source.parent)
        try:
            current=os.stat(source.name,dir_fd=sourcefd,follow_symlinks=False)
            assert stat.S_ISREG(current.st_mode) and current.st_uid==0 and current.st_nlink==1
            assert current.st_size==len(payload) and (current.st_dev,current.st_ino)==(record['device'],record['inode'])
            libc=ctypes.CDLL(None,use_errno=True)
            rename=libc.renameatx_np;rename.argtypes=[ctypes.c_int,ctypes.c_char_p,ctypes.c_int,ctypes.c_char_p,ctypes.c_uint]
            # RENAME_EXCL, anchored descriptors: never overwrite or copy/delete.
            if rename(sourcefd,source.name.encode(),fixturefd,b'RecoveredService.plist',4)!=0:
                raise OSError(ctypes.get_errno(),'fixture recovery rename refused')
            fd=os.open('RecoveredService.plist',os.O_RDONLY|os.O_NOFOLLOW,dir_fd=fixturefd)
            try:
                moved=os.fstat(fd)
                assert (moved.st_dev,moved.st_ino)==(record['device'],record['inode']) and moved.st_uid==0
                # Inspect bytes outside the protected Trash. Never restore registration.
                assert hashlib.sha256(os.read(fd,1048576)).hexdigest()==record['payloadHash']
                os.fchown(fd,cfg['uid'],account.pw_gid);os.fchmod(fd,0o600)
                restored=os.fstat(fd)
            finally:os.close(fd)
        finally:os.close(sourcefd)
        assert not service.exists() and command(['print',target]).returncode==113
        print('recovered fixture owner:',restored.st_uid,'mode:',oct(stat.S_IMODE(restored.st_mode)))
        print('Synthetic service absent from /Library and launchd; no Trash was emptied.')
finally:
    os.close(fixturefd);os.close(systemfd)
