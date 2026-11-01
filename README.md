# Sweeply

An Arabic-first native macOS utility for inspecting storage, reviewing cleanup candidates, managing application leftovers and investigating slowdown with local measurements.

Current development version: **0.11.0**. This is a development build, not a notarized release. Feature parity or superiority against commercial cleaners has not been established.

## What is implemented

- Junk, large-file and content-verified duplicate scans with progress, cancellation, explicit partial-read errors and persistent exclusions.
- Historical scan snapshots with dates and scope; restored reports are review-only until rescanned.
- Bounded folder-space scanning with responsive drill-in, display-only previews, Quick Look, map/list views and explicit omitted/partial measurements.
- Conservative application-leftover matching with manual data selection and execution-time ownership checks, plus launch-agent inspection.
- Review before moving files to macOS Trash, execution-time identity/surviving-duplicate checks, a persistent operation journal and verified non-overwriting restore where available.
- Short local performance captures with time-weighted CPU, interval-based process usage, thermal state, swap-size changes and OS memory-pressure notifications. Missing evidence stays unknown. Before/after comparisons do not claim causal improvement.
- A local rules-based advisor linking the user's goal to available evidence and tools.

Moving files to Trash does not immediately reclaim their space. Emptying Trash is a separately confirmed permanent action. The advisor is not a general-purpose AI model, malware engine, network diagnostic or boot repair tool.

## Build and checks

Requirements: macOS 14 or later and a compatible Swift toolchain. This machine uses Command Line Tools with the macOS 26.5 SDK because the installed 27 SDK requires unavailable SwiftUI macro plugins.

```sh
./test.sh
./build.sh
open build/Sweeply.app
```

The build script selects the compatible SDK when full Xcode is not available. Build output is ad hoc signed; it is not notarized.

Optional live performance checks only read OS counters and generate a bounded CPU workload in the test process:

```sh
SWEEPLY_TEST_LIVE_PERFORMANCE=1 ./test.sh
```

The optional real-Trash test uses only an owned fixture and does not empty the user's Trash:

```sh
SWEEPLY_TEST_REAL_TRASH=1 ./test.sh
```

## Project layout

- `Sources/Sweeply/Core`: scanners, safety, execution/restore, monitoring and diagnosis.
- `Sources/Sweeply/Views`: SwiftUI screens and controls.
- `Sources/Sweeply/App`: app lifecycle, shared model and navigation.
- `Resources` and `Scripts`: bundle metadata and icon generation.
- `Tests/SweeplyChecks`: standalone regression and optional live checks.
