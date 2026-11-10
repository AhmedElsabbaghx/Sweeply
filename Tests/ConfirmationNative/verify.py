"""Check recorded sheet lifecycle/ownership. Does not drive or certify arbitrary UI."""
import json, sys
from pathlib import Path
rows = json.loads(Path(sys.argv[1]).read_text())
starts = [i for i, row in enumerate(rows) if row['event'] == 'confirmation-requested']
assert len(starts) == 6, f'Expected six documented manual requests, found {len(starts)}'
summary = []
for ordinal, start in enumerate(starts):
    cycle = rows[start:starts[ordinal + 1] if ordinal + 1 < len(starts) else len(rows)]
    appeared = [row for row in cycle if row['event'] == 'confirmation-content-appeared']
    dismissed = [row for row in cycle if row['event'] == 'confirmation-dismissed']
    def shown(row):
        return any(w['isSheet'] and w['visible'] and (not row['active'] or w['key']) and w['alpha'] > 0
                   and any(p['number'] == w['sheetParent'] and p['attachedSheet'] == w['number'] and p['visible'] for p in row['windows'])
                   for w in row['windows'])
    visible = [row for row in cycle if row['event'] == 'after-request' and shown(row)]
    assert len(appeared) == len(dismissed) == 1 and visible, f'Incomplete cycle {ordinal + 1}'
    summary.append({'cycle': ordinal + 1, 'route': 'simple' if ordinal < 3 else 'ContentView',
                    'contentAppearedSeconds': appeared[0]['uptime'] - rows[start]['uptime'],
                    'firstObservedVisibleSeconds': visible[0]['uptime'] - rows[start]['uptime'],
                    'visibleObservations': len(visible), 'appActiveDuringVisibility': any(row['active'] for row in visible), 'dismissCallback': True})
    print(f'PASS cycle {ordinal + 1}: content appeared, owned visible sheet; key when app active, dismissal callback')
last = rows[-1]
assert last['event'] == 'manual-checkpoint' and all(not w['isSheet'] and w['attachedSheet'] == -1 for w in last['windows']), 'Final orphan sheet'
print('PASS final checkpoint: no orphan or attached sheet')
output = Path(sys.argv[1]).with_name('modal-summary.json')
output.write_text(json.dumps({'cycles': summary, 'passed': True, 'finalNoAttachedSheet': True}, indent=2))
