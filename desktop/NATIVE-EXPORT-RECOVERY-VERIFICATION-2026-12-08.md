# Export recovery and full native verification — December 8, 2026

If a saved export disappears or is replaced by a directory, **Show in Finder** now clears the old saved-success message along with its location/action and presents recovery guidance. Previously the action cleared but the old success text remained. The new temporary-data UI scenario covers canceled save, light-mode receipt, deleted export, directory replacement, unchanged audio and resetting the error through a new preview.

The verification runner now retries exactly once for xcodebuild exit 65 with the exact automation-mode initialization timeout and no started/completed test-case evidence. Test failures, generic launch failures, interrupted runs and repeated initialization failure remain failures. Both logs/result bundles and screenshot exports are retained under separate names. This handles the observed intermittent pre-case failure; it does not repair macOS authorization or modify security settings.

## Files changed

- `StudioApp.swift`: clear the stale success message in missing-location recovery.
- `AutoCueStudioUITests/AutoCueStudioUITests.swift`: light/cancel/missing/directory recovery test; suite now has 45 cases.
- `verify_native_ui.sh`: bounded initialization-only retry; first evidence `native.log`/`UI.xcresult`, retry `native-retry.log`/`UI-retry.xcresult`.
- `verify_native.sh`: call the helper and export screenshots separately for both attempts into `UI-screenshots/` and `UI-retry-screenshots/`.
- `test_native_ui_runner.py`: isolated fake-xcodebuild tests for success, retry success/evidence/paths, repeated timeout, started-case failure, completed-suite failure, interruption and unrelated failure. Never launches GUI apps or uses real libraries.
- `DEVELOPMENT-HANDOFF.md`, `DJ-APP-COMPATIBILITY.md` and this record: current evidence and remaining gates.

Backend source/APIs/data contracts, planner, library operations, source verification, export formats and no-overwrite behavior are unchanged. Teal/green branding remains; no Metal or competitor assets. All generated audio, exports and deliberate mutations were in test-owned temporary directories. Real DJ libraries were not accessed or changed.

## Exact verification results

Local evidence root: `/tmp/booth-buddy-verify.5FfkQD/`. Tests/builds ran December 6–8; full UI completion was December 7.

| Check | Result | Evidence |
|---|---|---|
| Native model/audition tests | 81 passed, 13.724 seconds | native-model-tests.log |
| New runner-policy tests | 7 passed, 0.904 seconds | ui-runner-policy.log |
| Preflight units | 8 passed, 0.032 seconds | preflight-tests.log |
| Serato acceptance units | 12 passed, 0.022 seconds | serato-acceptance-tests.log |
| Backend/planner/backup/inventory | 150 passed, 12.131 seconds | backend.log |
| Synthetic Node | 100 passed, 0 failed, 0 skipped, 152.617541 ms | node.log |
| Test build | TEST BUILD SUCCEEDED, exit 0 | native-build.log |
| Xcode static analysis | ANALYZE SUCCEEDED, exit 0 | native-build.log |
| Full current-source macOS UI suite | 45 passed, 0 failures (0 unexpected), 1606.007 seconds; TEST EXECUTE SUCCEEDED, exit 0 | native-retry.log / UI-retry.xcresult |
| Release build | BUILD SUCCEEDED, exit 0 | release.log |
| Development artifact preflight | passed, exit 0 | release-preflight.json |

The new UI test passed in **59.166 seconds**. Existing Serato/rekordbox/djay exports, XML source-change refusal, folder reconnect/hash/recovery, inbox/monitor restart handling, planner, audition, backup/restore, light keyboard focus, navigation and resize cases all passed in the same full run. This supersedes the previous checkpoint's focused-only current-source UI scope. The 81 native tests ran before the seven runner tests were added; these are separate results, not a claim that discovery already ran 88 cases. Future discovery includes the runner-policy tests.

The initial verification script stopped at runner initialization: zero test cases, timeout enabling automation mode, exit 65 (`native.log`, `UI.xcresult`). The explicit full-suite retry passed. The helper was added while that retry ran and its policy was tested with disposable subprocess fixtures; it was not used to initiate this already-running real retry. No permanent OS fix or single uninterrupted verification-script success is claimed. Release/preflight ran separately after the initial script stopped. Shell syntax checks and `git diff --check` passed.

Release app: `ReleaseData/Build/Products/Release/AutoCue Studio.app` under the evidence root. Development fingerprint: `3d47fdacebf7f5a6cf2156ea3647731524a9e83cf5ea2a2e8ac9852d25dfa359`. Expected build warning: AppIntents metadata extraction skipped because no AppIntents dependency exists.

## Visual evidence and remaining gates

Exported full-run attachments to `UI-retry-screenshots/`; names map through its `manifest.json`. Inspected `native-export-location-light` and `native-export-location-recovery`: readable full saved path, teal panel/Finder control, preserved navigation, explicit missing-location guidance and no old saved-success text/action. No overlap or clipped controls in those captured states. The full suite also captured/resolved its keyboard and resize assertions. Full VoiceOver, measured contrast at every state, physical external drives and every window size remain open; screenshots do not certify those.

Actual installed Serato/djay/rekordbox import/order/repetitions/all-track playback is still a required gate. Exporting valid files and passing BOOTH BUDDY UI tests do not close it. Selected-library import/provenance and cue/grid interchange remain separate required work. Clean-machine/upgrade/device acceptance, production signing/notarization, dependency rights and commercial operations also remain open. Use a separate test account on the DJ laptop and never merge fixtures into production libraries.
