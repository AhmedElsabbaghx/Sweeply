# Scan journey trial

An opt-in test app. It is not part of `test.sh` and never part of Sweeply itself. It runs the real scan and review screens on three files it creates in its own home folder, `.build/fresh-scan-native/home`, under its own app identity, and starts no background services.

Build it outside Desktop, then open it:

```sh
python3 Tests/FreshScanNative/build.py
open ".build/fresh-scan-native/Sweeply Scan QA.app"
```

If the default SDK does not work, set `SDKROOT` first, as `Scripts/sdk.sh` does.

Go through these steps, and use the test toolbar to log a checkpoint after each one:

1. Open the restored report. Nothing is selected.
2. Scan again. The two recommended files are selected and the installer is not.
3. Clear the whole selection.
4. Select one recommended file and the installer.
5. Add the log folder as an exclusion. The scope changes and the selection is cleared.
6. Start a scan and cancel it.

Open the confirmation sheet and cancel it. Never confirm the move.

```sh
python3 Tests/FreshScanNative/verify.py .build/fresh-scan-native/evidence.json
```
