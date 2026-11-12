"""Build a separate identity for a future, explicitly user-operated root fixture trial."""
import hashlib,json,os,pathlib,plistlib,shutil,subprocess,sys,uuid
root=pathlib.Path(__file__).resolve().parents[2]
qa=root/'.build/system-service-native'
qa.mkdir(parents=True,exist_ok=True)
config=qa/'config.json'
rebuild_host = sys.argv[1:] == ['--host-only']
assert not sys.argv[1:] or rebuild_host
if rebuild_host:
    assert config.is_file(), 'Host-only build requires existing fixture configuration'
if config.exists():
    cfg=json.loads(config.read_text())
else:
    token=str(uuid.uuid4()).lower()
    home=pathlib.Path.home()
    fixture=home/'Library/Caches'/('Sweeply-System-Service-QA-'+token)
    cfg=dict(uid=os.getuid(),home=str(home),fixture=str(fixture),label='test.sweeply.system-removal.qa.'+token)
    config.write_text(json.dumps(cfg,indent=2))
fixture=pathlib.Path(cfg['fixture'])
app=fixture/'Applications/SystemServiceFixture.app'
program=app/'Contents/MacOS/helper'
service=pathlib.Path('/Library/LaunchDaemons')/(cfg['label']+'.plist')
project=qa/'project';project.mkdir(parents=True,exist_ok=True)
shutil.copy2(root/'Package.swift',project/'Package.swift')
shutil.copytree(root/'Sources',project/'Sources',dirs_exist_ok=True)
src=project/'Sources/Sweeply'
def swift_url(path): return 'URL(fileURLWithPath: '+json.dumps(str(path))+')'
p=src/'App/SweeplyApp.swift';s=p.read_text();assert s.count('@main')==1;p.write_text(s.replace('@main','',1))
p=src/'Core/UninstallOwnership.swift';s=p.read_text();needle='[URL(fileURLWithPath: "/Applications"), FS.home.appendingPathComponent("Applications")]';assert needle in s
p.write_text(s.replace(needle,'['+swift_url(fixture/'Applications')+']',1))
p=src/'Core/AppRemovalPlan.swift';s=p.read_text()
s=s.replace('library: URL = FS.library,','library: URL = '+swift_url(fixture/'Library')+',',1)
s=s.replace('URL(fileURLWithPath: "/Library/LaunchAgents")',swift_url(fixture/'AllUsersAgents'))
p.write_text(s)
p=src/'Core/SystemServiceCapability.swift';s=p.read_text();needle='"Library/Application Support/Sweeply/ServiceRecovery"';assert needle in s
p.write_text(s.replace(needle,json.dumps(str((fixture/'ServiceRecovery').relative_to(pathlib.Path(cfg['home'])))),1))
p=src/'Core/OperationJournal.swift';s=p.read_text();needle='FS.library.appendingPathComponent("Application Support/Sweeply/History")';assert needle in s
p.write_text(s.replace(needle,swift_url(fixture/'History'),1))
p=src/'Core/RunawayProcesses.swift';s=p.read_text();needle='FS.library.appendingPathComponent("Application Support/Sweeply/ProcessHistory")';assert needle in s
p.write_text(s.replace(needle,swift_url(fixture/'ProcessHistory'),1))
shutil.copy2(root/'Tests/SystemServiceNative/main.swift',src/'SystemServiceNativeQA.swift')
if not rebuild_host:
    binary=qa/'fixture-helper'
    subprocess.run(['/usr/bin/clang',str(root/'Tests/UninstallServiceNative/burner.c'),'-o',str(binary)],check=True)
    subprocess.run(['codesign','--force','--sign','-',str(binary)],check=True)
    cfg['programHash']=hashlib.sha256(binary.read_bytes()).hexdigest()
    cfg['app']=str(app);cfg['program']=str(program);cfg['service']=str(service)
    config.write_text(json.dumps(cfg,indent=2))
    payload=qa/'service.plist'
    with payload.open('wb') as f:
        plistlib.dump(dict(Label=cfg['label'],ProgramArguments=[str(program)],AssociatedBundleIdentifiers=['test.sweeply.system-removal.fixture'],RunAtLoad=True,KeepAlive=True),f)
env=dict(os.environ,SDKROOT='/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk',
         CLANG_MODULE_CACHE_PATH=str(qa/'ModuleCache'),SWIFTPM_MODULECACHE_OVERRIDE=str(qa/'ModuleCache'))
args=['swift','build','--product','Sweeply','-j','2','--disable-sandbox','--cache-path',str(qa/'cache')]
subprocess.run(args,cwd=project,env=env,check=True)
binpath=subprocess.check_output(args+['--show-bin-path'],cwd=project,env=env,text=True).strip()
bundle=qa/'Sweeply System Service QA.app'
(bundle/'Contents/MacOS').mkdir(parents=True,exist_ok=True)
shutil.copy2(pathlib.Path(binpath)/'Sweeply',bundle/'Contents/MacOS/SystemServiceQA')
with (bundle/'Contents/Info.plist').open('wb') as f:
    plistlib.dump(dict(CFBundleExecutable='SystemServiceQA',CFBundleIdentifier='app.sweeply.systemserviceqa',CFBundleName='Sweeply System Service QA',CFBundlePackageType='APPL',NSHighResolutionCapable=True),f)
subprocess.run(['codesign','--force','--deep','--sign','-',str(bundle)],check=True)
print(json.dumps(cfg,indent=2));print(bundle)
