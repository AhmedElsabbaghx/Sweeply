"""Verify recorded native model state; UI actions and AX outcomes are reported separately."""
import json, sys
from pathlib import Path
rows = json.loads(Path(sys.argv[1]).read_text())
checks = {
    'restored report starts without selected files': any(r['restored'] and r['selected'] == 0 for r in rows),
    'fresh report selects two recommended fixtures, not installer': any(not r['restored'] and r['outcome'] == 'completed' and r['selected'] == 2 and r['selectedRecommended'] == 2 and r['selectedInstallers'] == 0 for r in rows),
    'bulk selection can clear a fresh result': any(not r['restored'] and not r['running'] and r['outcome'] == 'completed' and not r['scopeChanged'] and r['action'] == 'manual-checkpoint' and r['selected'] == 0 and r['items'] == 3 for r in rows),
    'mixed manual selection is not complete bulk selection': any(r['selected'] == 2 and r['selectedRecommended'] == 1 and r['selectedInstallers'] == 1 and not r['bulkComplete'] for r in rows),
    'changed scope clears the selection': any(r['scopeChanged'] and r['selected'] == 0 and r['action'] == 'manual-checkpoint' for r in rows),
    'accepted cancellation clears results and selection': any(r['action'] == 'cancel-finished' and r['outcome'] == 'cancelled' and r['items'] == 0 and r['selected'] == 0 for r in rows),
    'all three fixture contents remain unchanged': len({tuple(r['fileHashes']) for r in rows}) == 1 and all('MISSING' not in r['fileHashes'] for r in rows),
    'no file action was journalled': all(r['journalFiles'] == 0 for r in rows),
}
for name, passed in checks.items():
    print(('PASS ' if passed else 'FAIL ') + name)
print(f'{len(checks)} checks, {sum(not v for v in checks.values())} failures')
sys.exit(0 if all(checks.values()) else 1)
