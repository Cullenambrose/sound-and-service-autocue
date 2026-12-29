#!/bin/bash
# Retry only XCTest's pre-case automation initialization timeout, at most once.
set -euo pipefail
project_dir="${1:?Project directory required}"
results_dir="${2:?Existing verification results directory required}"
run_ui() {
  xcodebuild -project "$project_dir/AutoCueStudio.xcodeproj" -scheme AutoCueStudio \
    -destination 'platform=macOS' -derivedDataPath "$results_dir/DerivedData" \
    -resultBundlePath "$results_dir/$1.xcresult" -parallel-testing-enabled NO \
    test-without-building > "$results_dir/$2.log" 2>&1
}
if run_ui UI native; then
  exit 0
else
  first_status=$?
fi
if [[ "$first_status" -eq 65 ]] && grep -Fq 'Timed out while enabling automation mode.' "$results_dir/native.log" \
    && ! grep -Eq "Test Case .* started|Executed [0-9]+ tests?" "$results_dir/native.log"; then
  printf 'UI runner timed out before executing cases (exit %s). Retrying once; preserving UI.xcresult/native.log.\n' "$first_status"
  run_ui UI-retry native-retry
else
  exit "$first_status"
fi
