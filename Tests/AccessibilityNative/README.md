# Keyboard trial

Checks that a scan can be reviewed from the keyboard alone. It is the test app of `Tests/FreshScanNative` under a separate identity and home folder, so the same limits apply: opt-in, its own three files, no background services.

```sh
python3 Tests/AccessibilityNative/build.py
open ".build/accessibility-native/Sweeply Accessibility QA.app"
```

`verify.py` expects exactly these steps:

1. In the restored report, expand a group and select a file row. Space changes nothing because the result is locked. Return opens the details, Escape closes them. Log a checkpoint.
2. Scan again, expand a group and select a file row. Space off, Space on, Return for the details, Escape, Space off.
3. Command-A on, Command-A off, Down to the next row. Log a checkpoint.
4. Command-A on, then change the test scope. Space and Command-A stay locked. Log a checkpoint.

Never confirm the move to the Trash.

```sh
python3 Tests/AccessibilityNative/verify.py .build/accessibility-native/evidence.json
```

VoiceOver speech and the system-wide keyboard access setting are not covered.
