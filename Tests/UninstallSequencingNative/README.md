# Native uninstaller sequencing check

An opt-in test app, built with `python3 Tests/UninstallSequencingNative/build.py` in a separate checkout. Start each run with a fresh generated home. The host creates two app bundles, redirects the scanner and history to its own home, and does not start background services. Only the generated source copy replaces the ordinary and administrator transfer calls. The ordinary fixture path waits ten seconds and returns a permission error for the first app. The retry waits three seconds and moves only the fixture to a directory within the generated home using the production move validation and journal. The second app moves normally to that directory. The host never calls system authorization or uses the user's Trash as a destination.

1. Select the first app and confirm only that app. During the wait, verify the busy message and disabled actions, and attempt to select the second app. The first review remains in place.
2. Check that the permission alert names the first app. Cancel to verify both apps remain, or choose retry to verify the success alert stays mounted and the first app leaves the list.
3. After closing the first result, review and confirm the second app. Check that the second success alert remains visible even when the list is empty.
4. Check that both bundles arrived at the fixture destination, neither remains at source, and the isolated journal identifies the failed first attempt and the two confirmed moves.

The simulated retry exercises the review and result lifecycle. Existing administrator tests cover backend protections separately. This host does not test a live administrator prompt or real Trash.
