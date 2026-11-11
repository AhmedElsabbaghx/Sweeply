"""Production review view, separate identity and generated home; no real file mover."""
import os,pathlib,shutil,subprocess,plistlib
root=pathlib.Path(__file__).resolve().parents[2]
qa=root/'.build/uninstall-service-native'
project=qa/'project';project.mkdir(parents=True,exist_ok=True)
shutil.copy2(root/'Package.swift',project/'Package.swift')
shutil.copytree(root/'Sources',project/'Sources',dirs_exist_ok=True)
src=project/'Sources/Sweeply'
p=src/'App/SweeplyApp.swift';s=p.read_text();assert s.count('@main')==1;p.write_text(s.replace('@main','',1))
p=src/'Core/FS.swift';s=p.read_text();needle='AdminTrash.workerHome ?? fm.homeDirectoryForCurrentUser';assert needle in s
p.write_text(s.replace(needle,'URL(fileURLWithPath: '+repr(str(qa/'home')).replace("'",'"')+')',1))
p=src/'Core/UninstallOwnership.swift';s=p.read_text();needle='[URL(fileURLWithPath: "/Applications"), FS.home.appendingPathComponent("Applications")]';assert needle in s
p.write_text(s.replace(needle,'[FS.home.appendingPathComponent("Applications")]',1))
p=src/'Core/AppRemovalPlan.swift';s=p.read_text()
s=s.replace('URL(fileURLWithPath: "/Library/LaunchAgents")','FS.home.appendingPathComponent("SystemFixture/LaunchAgents")')
s=s.replace('URL(fileURLWithPath: "/Library/LaunchDaemons")','FS.home.appendingPathComponent("SystemFixture/LaunchDaemons")')
s=s.replace('let systemLibrary = URL(fileURLWithPath: "/Library")','let systemLibrary = FS.home.appendingPathComponent("SystemFixture")')
p.write_text(s)
p=src/'Core/TrashService.swift';s=p.read_text();needle='try FS.fm.trashItem(at: item.url, resultingItemURL: &trashedURL)';assert needle in s
p.write_text(s.replace(needle,'throw JournalError(text: "QA transfer disabled")',1))
shutil.copy2(root/'Tests/UninstallServiceNative/main.swift',src/'UninstallServicesNativeQA.swift')
home=qa/'home'
def write_plist(path,data):
    path.parent.mkdir(parents=True,exist_ok=True)
    with path.open('wb') as f: plistlib.dump(data,f)
for name,bundleid,scope in [('User Fixture','test.sweeply.userfixture','Library/LaunchAgents'),('System Fixture','test.sweeply.systemfixture','SystemFixture/LaunchDaemons')]:
    app=home/'Applications'/(name+'.app')
    write_plist(app/'Contents/Info.plist',dict(CFBundleIdentifier=bundleid,CFBundleShortVersionString='1'))
    program=app/'Contents/MacOS/helper';program.parent.mkdir(parents=True,exist_ok=True);program.write_text('fixture, not a real service executable')
    write_plist(home/scope/(bundleid+'.plist'),dict(Label=bundleid+'.agent',ProgramArguments=[str(program)],AssociatedBundleIdentifiers=[bundleid]))
    for place,folder in [('Caches',bundleid),('Caches',name),('Application Support',bundleid)]:
        dest=home/'Library'/place/folder;dest.mkdir(parents=True,exist_ok=True);(dest/'fixture-data').write_text('synthetic')
    (home/'Library/Application Support'/bundleid/'project.prproj').write_text('personal project fixture')
env=dict(os.environ,SDKROOT='/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk', CLANG_MODULE_CACHE_PATH=str(qa/'ModuleCache'),SWIFTPM_MODULECACHE_OVERRIDE=str(qa/'ModuleCache'))
args=['swift','build','--product','Sweeply','-j','2','--disable-sandbox','--cache-path',str(qa/'cache')]
subprocess.run(args,cwd=project,env=env,check=True)
binpath=subprocess.check_output(args+['--show-bin-path'],cwd=project,env=env,text=True).strip()
bundle=qa/'Sweeply Uninstall Services QA.app'
(bundle/'Contents/MacOS').mkdir(parents=True,exist_ok=True)
shutil.copy2(pathlib.Path(binpath)/'Sweeply',bundle/'Contents/MacOS/UninstallQA')
write_plist(bundle/'Contents/Info.plist',dict(CFBundleExecutable='UninstallQA',CFBundleIdentifier='app.sweeply.uninstallservices.qa',CFBundleName='Sweeply Uninstall Services QA',CFBundlePackageType='APPL',NSHighResolutionCapable=True))
subprocess.run(['codesign','--force','--deep','--sign','-',str(bundle)],check=True)
print(bundle)
