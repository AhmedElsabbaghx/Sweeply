# Confirmation sheet trial

Checks that the confirmation sheet appears once, belongs to the right window and closes cleanly, both in a simple window and in the real one. Opt-in, with three files of its own and no background services. Only the generated copy of the sources records when the sheet opens and closes.

```sh
python3 Tests/ConfirmationNative/build.py
open ".build/confirmation-native/Sweeply Confirmation QA.app"
```

`verify.py` expects exactly six requests:

1. Scan, open the sheet in System Junk, Cancel.
2. Switch to the overview, open the sheet, Escape.
3. Clear the selection, select again, switch back to System Junk, open the sheet, Cancel.
4. Switch to the real window, open the sheet in the overview, Cancel.
5. Go to System Junk from the sidebar, open the sheet, Escape.
6. Open the same sheet again, Cancel. Log a checkpoint.

Never press the button that moves the files.

```sh
python3 Tests/ConfirmationNative/verify.py .build/confirmation-native/modal-events.json
```
