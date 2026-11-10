"""Build a fixture-only native host; never modifies production sources/install."""
import pathlib, shutil, subprocess, plistlib
root = pathlib.Path(__file__).resolve().parents[2]
qa = root / '.build/confirmation-native'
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
host = (root/'Tests/FreshScanNative/main.swift').read_text()
host = host.replace('@State private var dashboard = false', '@State private var dashboard = false\n    @State private var fullRouting = false')
host = host.replace('Button(dashboard ? "اعرض الملفات" : "اعرض النظرة العامة")', 'Button(fullRouting ? "اعرض تجربة التبديل البسيطة" : "اعرض واجهة التطبيق الكاملة") { fullRouting.toggle(); ConfirmationProbe.record("host-routing-switch") }\n                    Button(dashboard ? "اعرض الملفات" : "اعرض النظرة العامة")')
host = host.replace('if dashboard { SmartScanView() } else { JunkView() }', 'if fullRouting { ContentView() } else if dashboard { SmartScanView() } else { JunkView() }')
host = host.replace('FreshScanQA.record("manual-checkpoint", model: model)', 'FreshScanQA.record("manual-checkpoint", model: model); ConfirmationProbe.record("manual-checkpoint")')
host = host.replace('synthetic scan journey', 'confirmation investigation')
(project/'Sources/Sweeply/FreshScanNativeQA.swift').write_text(host)
shutil.copy2(root/'Tests/ConfirmationNative/Probe.swift', project/'Sources/Sweeply/ConfirmationProbe.swift')
components = project/'Sources/Sweeply/Views/Components.swift'
code = components.read_text()
old = '.sheet(isPresented: $showConfirm) {'
assert code.count(old) == 1
code = code.replace(old, '.sheet(isPresented: $showConfirm, onDismiss: { ConfirmationProbe.record("confirmation-dismissed") }) {')
old = 'ConfirmTrashSheet(items: reviewedItems) { run() }'
assert code.count(old) == 1
code = code.replace(old, old + '\n                .onAppear { ConfirmationProbe.record("confirmation-content-appeared") }')
old = 'else { showConfirm = true }'
assert code.count(old) == 1
code = code.replace(old, 'else { ConfirmationProbe.requested(); showConfirm = true }')
components.write_text(code)
args = ['swift','build','-c','release','--product','Sweeply','-j','2','--disable-sandbox','--cache-path',str(qa/'cache')]
subprocess.run(args, cwd=project, check=True)
binpath = subprocess.check_output(['swift','build','-c','release','--show-bin-path','--disable-sandbox'],cwd=project,text=True).strip()
bundle = qa/'Sweeply Confirmation QA.app'
(bundle/'Contents/MacOS').mkdir(parents=True, exist_ok=True)
shutil.copy2(pathlib.Path(binpath)/'Sweeply', bundle/'Contents/MacOS/ScanQA')
with (bundle/'Contents/Info.plist').open('wb') as f:
 plistlib.dump({'CFBundleExecutable':'ScanQA','CFBundleIdentifier':'app.sweeply.confirmationqa','CFBundleName':'Sweeply Confirmation QA','CFBundlePackageType':'APPL','NSHighResolutionCapable':True},f)
subprocess.run(['codesign','--force','--deep','--sign','-',str(bundle)],check=True)
print(bundle)
