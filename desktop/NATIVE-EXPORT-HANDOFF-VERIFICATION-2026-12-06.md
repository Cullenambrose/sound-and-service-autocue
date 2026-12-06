# Native export location and Finder handoff — December 6, 2026

Successful current-crate ZIP, Serato crate and rekordbox/djay XML saves now show a selectable full destination path and an explicit **Show in Finder** action. This closes the gap between saving a file and locating it for import in the DJ app. Nothing automatically opens/imports into a DJ application. A new preview/save attempt or crate identity/revision change clears the receipt; failed/canceled saves cannot retain the previous success action. If the saved file is missing or is now a directory, reveal displays a recovery message and clears the action. Receipts are view-local, not a new database contract or lasting source-verification claim.

## Files changed

- `StudioApp.swift`: destination state, accessible selectable/wrapped path, explicit Finder reveal, stale/missing-location handling and the existing appearance-aware teal background.
- `AutoCueStudioUITests/AutoCueStudioUITests.swift`: both XML flows assert the destination, invoke Finder, restore app focus and prove no stale success action survives overwrite refusal; changed-source refusal also asserts no reveal action.
- `DJ-APP-COMPATIBILITY.md` and `DEVELOPMENT-HANDOFF.md`: current scope/results and remaining acceptance.
- This record.

Backend source/APIs/data contracts, planner, library mutations, XML/crate encoders and no-overwrite/source-byte checks are unchanged. No Metal, competitor assets or real DJ library access. All audio and deliberate mutations stayed in test-owned temporary roots.

## Build and non-UI evidence

Local temporary evidence: `/tmp/booth-buddy-verify.qlvKdO/`.

- Native-model/audition discovery: **81 passed**, 13.135 seconds (`native-model-tests.log`).
- Release-preflight units: **8 passed**, 0.030 seconds; Serato acceptance units: **12 passed**, 0.021 seconds.
- Backend/planner/backup/inventory: **150 passed**, 12.165 seconds (`backend.log`).
- Synthetic Node: **100 passed, 0 failed, 0 skipped**, 147.6395 ms (`node.log`).
- Initial, corrected-test and final teal test builds/analysis succeeded, exit 0. Final: **TEST BUILD SUCCEEDED**, **ANALYZE SUCCEEDED** (`build-teal.log`).
- Final Release: **BUILD SUCCEEDED**, exit 0 (`release-final.log`). Development artifact preflight passed, exit 0 (`preflight-final-teal.json`). App: `FinalReleaseData/Build/Products/Release/AutoCue Studio.app`. Fingerprint: `c05c88a22927c0cf2468f70d34cb3491457d15e958d5e2e61e0974764c2d7d0c`.
- Expected warning: AppIntents metadata extraction skipped because no AppIntents dependency exists.
- Non-UI checks preceded only the UI-test path-assertion correction and one background-color change; no production model/backend logic changed afterward.

## UI results and runner investigation

The initial full-suite attempt failed runner initialization before executing cases: timeout enabling automation mode, exit 65 (`native.log`, `UI.xcresult`). A full-suite retry executed **14 passing cases and 1 failing case** before being interrupted (exit 75): the new djay saved-path assertion compared `/tmp` against `/private/tmp` literally. The file was correctly saved; these paths resolve to the same macOS location. Corrected only the test to compare resolved paths, preserving the exact path returned by the save panel in the product. Evidence: `ui-retry.log`, `UI-retry.xcresult`. Do not count that interrupted run as a full-suite pass.

The first corrected focused attempt also timed out enabling automation mode before any case ran, exit 65 (`ui-corrected.log`, `UI-corrected.xcresult`). Read-only developer-tool diagnosis reported developer mode disabled; no security settings were changed. A fresh launch succeeded without modifying authorization settings.

The corrected focused suite passed **7 tests, 0 failures, 271.449 seconds**, **TEST EXECUTE SUCCEEDED**, exit 0 (`ui-focused-retry.log`, `UI-focused-retry.xcresult`):

| Scenario | Seconds |
|---|---:|
| djay XML save/location/Finder/no-overwrite | 53.741 |
| XML changed-source refusal | 40.077 |
| Light appearance and keyboard navigation | 9.381 |
| Approval/restart/verified ZIP export | 53.011 |
| rekordbox XML save/location/Finder/no-overwrite | 52.721 |
| Serato crate no-overwrite | 53.192 |
| Window resize/navigation | 9.327 |

Screenshot review found the new panel inherited system blue; corrected its background to `BoothBrand.teal`. Final two XML flows then passed again: **2 tests, 0 failures, 106.461 seconds**, **TEST EXECUTE SUCCEEDED**, exit 0 (`ui-teal.log`, `UI-teal.xcresult`); djay 53.169 seconds, rekordbox 53.291 seconds. These reruns overlap coverage, not nine independent scenarios. The December 1 full 44-case pass remains historical; no full-current-source 44-case pass is claimed for this checkpoint.

## Screenshots and boundaries

Exported attachments into `focused-screenshots/` and `teal-screenshots/` beneath the evidence root; each has a filename manifest. Inspected final `native-djay-saved-export-location` and `native-rekordbox-saved-export-location`: full saved location, separate readable Finder control, matching teal background, scrollable content and intact sidebar. Inspected focused light-keyboard and resized-overview screenshots: clear focus, readable controls and intact navigation. No observed overlapping or clipped controls in those states. Final export-location captures are dark appearance; full VoiceOver, light-mode export receipts and every window size remain unverified.

The UI tests invoke the actual Finder action but do not inspect Finder's selected-row identity. Missing/deleted-location handling is implemented but not separately automated. djay/rekordbox remain uninstalled on this Mac as inspected December 4. Actual target import/order/repetitions/playback and Serato all-track playback remain gates. No installed integration or paid-release clearance is claimed. Signing/notarization, dependency rights, clean-machine/device acceptance and commercial operations remain open.
