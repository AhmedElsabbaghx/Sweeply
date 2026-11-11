"""Stage only uniquely named, user-owned native fixtures. Does not invoke sudo or launchctl."""
import hashlib,json,os,pathlib,plistlib,shutil
root=pathlib.Path(__file__).resolve().parents[2];qa=root/'.build/system-service-native'
cfg=json.loads((qa/'config.json').read_text())
fixture=pathlib.Path(cfg['fixture']);home=pathlib.Path.home()
assert os.getuid()==cfg['uid'] and str(home)==cfg['home']
assert fixture.parent==home/'Library/Caches' and fixture.name.startswith('Sweeply-System-Service-QA-')
assert fixture.resolve()==fixture
fixture.mkdir(exist_ok=False)
(fixture/'fixture-label.txt').write_text(cfg['label'])
app=pathlib.Path(cfg['app']);program=pathlib.Path(cfg['program'])
program.parent.mkdir(parents=True)
with (app/'Contents/Info.plist').open('wb') as f:
    plistlib.dump(dict(CFBundleIdentifier='test.sweeply.system-removal.fixture',CFBundleShortVersionString='1'),f)
shutil.copy2(qa/'fixture-helper',program)
assert hashlib.sha256(program.read_bytes()).hexdigest()==cfg['programHash']
cache=fixture/'Library/Caches/test.sweeply.system-removal.fixture';cache.mkdir(parents=True);(cache/'data.bin').write_text('synthetic cache only')
shutil.copy2(qa/'service.plist',fixture/'service.plist')
shutil.copytree(qa/'Sweeply System Service QA.app',fixture/'Sweeply System Service QA.app')
print(json.dumps(dict(fixture=str(fixture),program=str(program),service=cfg['service'],host=str(fixture/'Sweeply System Service QA.app')),indent=2))
