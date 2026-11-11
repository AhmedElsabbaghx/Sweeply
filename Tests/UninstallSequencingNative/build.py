"""Build a fixture-only native host; never modifies production sources/install."""
import pathlib, shutil, subprocess, plistlib
root = pathlib.Path(__file__).resolve().parents[2]
qa = root / '.build/uninstall-sequencing-native'
project = qa / 'project'
project.mkdir(parents=True, exist_ok=True)
shutil.copy2(root/'Package.swift', project/'Package.swift')
shutil.copytree(root/'Sources', project/'Sources', dirs_exist_ok=True)
app = project/'Sources/Sweeply/App/SweeplyApp.swift'
s = app.read_text(); assert s.count('@main') == 1
app.write_text(s.replace('@main', '', 1))
fs = project/'Sources/Sweeply/Core/FS.swift'
s = fs.read_text(); old = 'AdminTrash.workerHome ?? fm.homeDirectoryForCurrentUser'; assert old in s
fs.write_text(s.replace(old, 'URL(fileURLWithPath: '+ '"'+str(qa/'home')+'"'+')', 1))
shutil.copy2(root/'Tests/UninstallSequencingNative/Host.swift', project/'Sources/Sweeply/UninstallSequencingQA.swift')
def replace_once(relative, old, new):
    path = project / relative
    code = path.read_text()
    assert code.count(old) == 1, old
    path.write_text(code.replace(old, new))
replace_once('Sources/Sweeply/Views/AppsAndSystemViews.swift',
             'AppUninstaller.listApps(context: $0)', 'AppUninstaller.listApps(context: $0, roots: UninstallSequencingQA.roots)')
replace_once('Sources/Sweeply/Views/AppsAndSystemViews.swift',
             'AppUninstaller.leftovers(for: app, context: $0)', 'AppUninstaller.leftovers(for: app, context: $0, applicationRoots: UninstallSequencingQA.roots)')
replace_once('Sources/Sweeply/Views/Components.swift',
             'return TrashService.moveToTrash(snapshot, before: before)', 'return UninstallSequencingQA.ordinary(snapshot)')
replace_once('Sources/Sweeply/Views/Components.swift',
             'await TrashService.moveToTrashAsAdministrator(pending.needsAdmin)', 'await UninstallSequencingQA.retry(pending.needsAdmin)')
args = ['swift','build','-c','release','--product','Sweeply','-j','2','--disable-sandbox','--cache-path',str(qa/'cache')]
subprocess.run(args, cwd=project, check=True)
binpath = subprocess.check_output(['swift','build','-c','release','--show-bin-path','--disable-sandbox'],cwd=project,text=True).strip()
bundle = qa/'Sweeply Uninstall Sequencing QA.app'
(bundle/'Contents/MacOS').mkdir(parents=True, exist_ok=True)
shutil.copy2(pathlib.Path(binpath)/'Sweeply', bundle/'Contents/MacOS/ScanQA')
with (bundle/'Contents/Info.plist').open('wb') as f:
 plistlib.dump({'CFBundleExecutable':'ScanQA','CFBundleIdentifier':'app.sweeply.uninstallsequenceqa','CFBundleName':'Sweeply Uninstall Sequencing QA','CFBundlePackageType':'APPL','NSHighResolutionCapable':True},f)
subprocess.run(['codesign','--force','--deep','--sign','-',str(bundle)],check=True)
print(bundle)
