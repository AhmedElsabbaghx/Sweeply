#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
export SDKROOT="${SDKROOT:-/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/check-module-cache"
mkdir -p .build/checks
swiftc Sources/Sweeply/Core/AppLanguage.swift -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  Sources/Sweeply/Core/AdminTrash.swift Sources/Sweeply/Core/BrowserFileIO.swift Sources/Sweeply/Core/PremiereCacheScanner.swift Sources/Sweeply/Core/BrowserCacheScanner.swift Sources/Sweeply/Core/LoginItemsService.swift Sources/Sweeply/Core/SpaceScanner.swift Sources/Sweeply/Core/UninstallOwnership.swift Sources/Sweeply/Core/AppUninstaller.swift Sources/Sweeply/Core/AppRemovalPlan.swift Sources/Sweeply/Core/SystemServiceCapability.swift Sources/Sweeply/Core/ScanExclusions.swift Sources/Sweeply/Core/ScanCache.swift Sources/Sweeply/Core/PerformanceMemoryPressure.swift Sources/Sweeply/Core/PerformanceProcesses.swift Sources/Sweeply/Core/PerformanceCapture.swift Sources/Sweeply/Core/PerformanceEvidence.swift Sources/Sweeply/Core/FileSnapshot.swift Sources/Sweeply/Core/OperationJournal.swift Sources/Sweeply/Core/SessionRestore.swift Sources/Sweeply/Core/DiagnosisEngine.swift Sources/Sweeply/Core/TrashService.swift \
  Sources/Sweeply/Core/ScanSession.swift Sources/Sweeply/Core/FS.swift Sources/Sweeply/Core/Models.swift \
  Sources/Sweeply/Core/SafetyGuard.swift Sources/Sweeply/Core/Scanners.swift \
  Tests/SweeplyChecks/main.swift -o .build/checks/safety-checks
.build/checks/safety-checks

# Keep the independent map geometry checks in the standard validation path.
zsh test-space-map.sh

# Engine safety, bounded work and display-only cache regressions.
if [[ "${SWEEPLY_TEST_PRESERVE_PERMISSIONS:-0}" == "1" ]]; then
  echo "SKIP Space engine suite: contains permission-changing fixtures (65 checks)."
else
  zsh test-space-engine.sh
fi

# Performance capture windows, including cancel and restart.
zsh test-performance-capture.sh

# Browser cache discovery and startup items.
if [[ "${SWEEPLY_TEST_PRESERVE_PERMISSIONS:-0}" == "1" ]]; then
  echo "SKIP Browser/startup suite: contains permission-changing fixtures (145 checks)."
else
  zsh test-browser-startup.sh
fi

# Anchored browser metadata I/O, bounds, cancellation and replacement races.
if [[ "${SWEEPLY_TEST_PRESERVE_PERMISSIONS:-0}" == "1" ]]; then
  echo "SKIP Browser I/O suite: contains permission-changing fixtures (33 checks)."
else
  zsh test-browser-io.sh
fi

# Browser review presentation and selection rules.
zsh test-browser-review-ui.sh

# Adaptive palette contrast and dashboard evidence states.
zsh test-visual-foundation.sh

# Fan command limits and health alert rules.
zsh test-fan-health.sh

# Advisor presentation rules.
zsh test-advisor-ui.sh

# Accurate success, partial, refusal and permission-pending result titles.
zsh test-trash-result-presentation.sh

# Bounded killed-subprocess/restart recovery with fixture write confinement; no real Trash.
zsh test-recovery.sh

# Independent duplicate-group disclosure and stable refreshed group identity.
zsh test-checklist-expansion.sh

# External Finder replies can fail after the filesystem action.
zsh test-finder-fallback.sh

# One-shot administrator transfer: fixture-only exclusive rename and negative gates.
zsh test-admin-trash.sh

# Background process detection and stop gates; the real burner trial stays explicitly opt-in.
zsh test-runaway-processes.sh

# Fresh post-cleanup cache health evidence and stale-read ordering.
zsh test-cache-health.sh

# Resident app lifetime and explicit/system quit authorization.
zsh test-app-lifetime.sh

# Manual own-process identity, classification, action and outcome checks.
zsh test-manual-processes.sh

# Confirm actual Trash identity before reporting success or enabling History restore.
zsh test-trash-confirmation.sh

# Ownership-proven application services and fail-closed removal. Fixtures only.
zsh test-uninstall-services.sh

# Narrow root-owned third-party daemon capability; no real root actions.
zsh test-system-service-capability.sh

# Read-only comparison of synthetic hosts snapshots.
zsh test-hosts-comparison.sh

# Persistent per-operation summaries; isolated file moves and journal fixtures only.
zsh test-cleanup-sessions.sh

# Whole-session restore review, checkpoints, cancellation and partial outcomes. Fixtures only.
zsh test-session-restore.sh

# App-wide language switching and retained-message interpolation.
zsh test-app-language.sh
