"""Check fixture model evidence from the documented native keyboard sequence."""
import json,sys
from pathlib import Path
rows=json.loads(Path(sys.argv[1]).read_text())
changes=[r['selected'] for r in rows if r['action']=='selection-change' and not r['scopeChanged']]
checks={
 'restored manual checkpoint remains unselected':any(r['action']=='manual-checkpoint' and r['restored'] and r['selected']==0 for r in rows),
 'native fresh/Space/Cmd-A sequence matches expected selections':changes==[2,1,2,1,2,0,2],
 'changed-scope final checkpoint remains unselected':rows[-1]['action']=='manual-checkpoint' and rows[-1]['scopeChanged'] and rows[-1]['selected']==0,
 'manual-only installer never automatically selected':all(r['selectedInstallers']==0 for r in rows),
 'fixture contents remain unchanged':len({tuple(r['fileHashes']) for r in rows})==1 and all('MISSING' not in r['fileHashes'] for r in rows),
 'no file actions journalled':all(r['journalFiles']==0 for r in rows),
}
for name,passed in checks.items():print(('PASS ' if passed else 'FAIL ')+name)
print(f'{len(checks)} checks, {sum(not x for x in checks.values())} failures')
sys.exit(0 if all(checks.values()) else 1)
