#!/bin/zsh
# The whole regression suite: core safety checks here, then every suite in Scripts/checks side by side.
# Checks work on their own fixtures. Nothing here empties the Trash or moves user files.
set -euo pipefail
cd "$(dirname "$0")"
source Scripts/sdk.sh
export CLANG_MODULE_CACHE_PATH="$PWD/.build/check-module-cache"
run_suite() {
  if [[ $1 == core ]]; then .build/checks/safety-checks; else zsh Scripts/checks/test-$1.sh; fi > .build/check-logs/$1.log 2>&1
  local code=$?
  if (( code == 0 )); then echo "PASS $1  $(tail -1 .build/check-logs/$1.log)"
  else echo "FAIL $1  see .build/check-logs/$1.log"; grep -E "^FAIL|error:" .build/check-logs/$1.log | head -5; fi
  return $code
}
if [[ "${1:-}" == "--suite" ]]; then set +e; run_suite $2; exit $?; fi

logs=.build/check-logs
rm -rf $logs && mkdir -p $logs

# The other suites read their source list from this command.
mkdir -p .build/checks
swiftc Sources/Sweeply/Core/AppLanguage.swift -sdk "$SDKROOT" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
  Sources/Sweeply/Core/AdminTrash.swift Sources/Sweeply/Core/BrowserFileIO.swift Sources/Sweeply/Core/PremiereCacheScanner.swift Sources/Sweeply/Core/BrowserCacheScanner.swift Sources/Sweeply/Core/LoginItemsService.swift Sources/Sweeply/Core/SpaceScanner.swift Sources/Sweeply/Core/UninstallOwnership.swift Sources/Sweeply/Core/AppUninstaller.swift Sources/Sweeply/Core/AppRemovalPlan.swift Sources/Sweeply/Core/SystemServiceCapability.swift Sources/Sweeply/Core/ScanExclusions.swift Sources/Sweeply/Core/ScanCache.swift Sources/Sweeply/Core/PerformanceMemoryPressure.swift Sources/Sweeply/Core/PerformanceProcesses.swift Sources/Sweeply/Core/PerformanceCapture.swift Sources/Sweeply/Core/PerformanceEvidence.swift Sources/Sweeply/Core/FileSnapshot.swift Sources/Sweeply/Core/OperationJournal.swift Sources/Sweeply/Core/SessionRestore.swift Sources/Sweeply/Core/DiagnosisEngine.swift Sources/Sweeply/Core/TrashService.swift \
  Sources/Sweeply/Core/ScanSession.swift Sources/Sweeply/Core/FS.swift Sources/Sweeply/Core/Models.swift \
  Sources/Sweeply/Core/SafetyGuard.swift Sources/Sweeply/Core/Scanners.swift Sources/Sweeply/Core/JunkSources.swift Sources/Sweeply/Core/FolderUse.swift Sources/Sweeply/Core/SystemCare.swift Sources/Sweeply/Core/ProgramSigner.swift \
  Tests/SweeplyChecks/main.swift -o .build/checks/safety-checks

suites=(space-map space-engine junk-sources system-care performance-capture browser-startup browser-io browser-review-ui visual-foundation
  fan-health advisor-ui trash-result-presentation recovery checklist-expansion finder-fallback admin-trash
  runaway-processes cache-health app-lifetime manual-processes trash-confirmation uninstall-services
  system-service-capability hosts-comparison cleanup-sessions session-restore app-language)
if [[ "${SWEEPLY_TEST_PRESERVE_PERMISSIONS:-0}" == "1" ]]; then
  echo "SKIP space-engine, junk-sources, browser-startup, browser-io: they change permissions on their own fixtures."
  suites=(${suites:#(space-engine|junk-sources|browser-startup|browser-io)})
fi

# A few at a time: every suite compiles its own sources.
if print -l core $suites | xargs -P ${SWEEPLY_TEST_JOBS:-4} -n 1 zsh test.sh --suite; then
  echo "All $(( ${#suites} + 1 )) suites passed."
else
  echo "Some suites failed."; exit 1
fi
