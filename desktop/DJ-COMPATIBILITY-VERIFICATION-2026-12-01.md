# Three-target export and folder-recovery checkpoint — December 1, 2026

Serato DJ Pro, djay Pro and rekordbox are required v1 compatibility targets. This checkpoint delivers the first native rekordbox/djay XML handoff alongside the existing Serato crate path, and finishes the pending offline-folder reconnection implementation. Installed-app acceptance remains a separate gate.

## Files changed

- `StudioApp.swift`: explicit offline-folder reconnection and exact admission recovery; typed scan publication evidence; wrapped/locked replacement path; native rekordbox/djay XML export actions, strict UTF-8/XML/URI serialization, private atomic no-overwrite saves after the existing backend source/manifest recheck. Existing Serato behavior, backend APIs, planner and library-operation contracts remain intact.
- `test_native_workflow.py`: root admission/proof/recovery tests; independent XML parser checks for Unicode, entities, raw UTF-8 path spellings, repeated membership order, exact references, malformed/partial refusal and the existing 1000-entry bound. A real-backend generated-audio approval/export → production Swift XML conversion test checks exact order/source bytes and changed-source blocking. It uses the prepared backend Python environment and skips explicitly if that prerequisite is absent.
- `AutoCueStudioUITests/AutoCueStudioUITests.swift`: three temporary moved-folder/hash/replay scenarios and three new XML save/no-overwrite/changed-source scenarios. Source fixtures and any deliberate mutations stay inside each test-owned workspace.
- `NATIVE-LIBRARY-INDEX.md`: native reconnection availability.
- `NATIVE-FOLDER-RECONNECTION.md`: workflow, admission-versus-completion distinction and recovery/monitoring boundaries.
- `DJ-APP-COMPATIBILITY.md`: priority-zero target matrix, primary format references and acceptance requirements.
- `DEVELOPMENT-HANDOFF.md`: latest results, permissions blocker, real-library protections and replacement synthetic transfer pack.
- This record.

No backend source/schema/API, planner algorithm, source tag/audio/cue writer, live DJ database, Metal dependency or competitor asset was changed. The original teal/green branding is retained. XML exports contain filename display labels and memberships, with no claimed cue/grid migration. A new file can be deliberately imported/configured in the target application; BOOTH BUDDY does not silently sync its database.

## Current build and non-UI results

Fresh evidence: `/tmp/booth-buddy-verify.fbUSNK/` (local, not in Git).

- Final combined native/path/save/preflight/Serato unit suite: **96 passed**, 8.321 seconds (`xml-unit-complete.log`). Includes the real backend-to-XML proof/changed-audio scenario, with no skipped prerequisite on this machine. Earlier tests exposed Foundation filename normalization and a test expectation using a noncanonical temporary path; the serializer now preserves scalar spelling and byte-keyed path identity, and the expected backend path uses its canonical resolved location.
- Fresh verification-script native-model/audition tests before the XML addition: **71 passed**, 12.803 seconds; preflight units **8 passed**, 0.031 seconds; Serato acceptance units **12 passed**, 0.021 seconds. These overlap the later combined suite and must not be added as independent coverage totals.
- Broader backend/planner/backup/inventory suite: **150 passed**, 12.071 seconds (`backend.log`).
- Additional catalog/scan/reassociation/hash/cancellation regressions: **58 passed**, 1.547 seconds (`reconnect-backend-current.log`).
- Synthetic Node: **100 passed, 0 failed**, 148.290 ms (`node.log`). Backend/Node production code was unchanged by the XML UI addition.
- Final test build: **TEST BUILD SUCCEEDED**; Xcode analysis: **ANALYZE SUCCEEDED** (`dj-target-build.log`), exit 0. All 44 UI cases compile.
- Release build: **BUILD SUCCEEDED** (`dj-release.log`), exit 0. Development preflight **passed**, exit 0 (`dj-release-preflight.json`). App: `DJReleaseData/Build/Products/Release/AutoCue Studio.app` under the evidence root. SHA-256 fingerprint: `559563455977e1064c416319e398ec9a318c109fbf257ef0698ab92946424a63`.
- Build warnings: expected AppIntents metadata extraction skip because the app has no AppIntents dependency.
- A previous reused temporary Release artifact was missing Info.plist when inspected after a long pause. Its preflight correctly failed. Cause of removal was not established; a fresh DerivedData build passed preflight, and the final build/preflight ran together in a new directory. No bundle metadata was manually patched to bypass checks.
- `git diff --check` passed.

## Automated UI results and authorization retry

The reconnection implementation had a historical full **41-case pass, zero failures, 1372.260 seconds** on November 25 before the final wrapped-path/locking and XML additions. Its three reconnect cases passed in 45.936, 37.957 and 48.761 seconds. Old temporary evidence was partly removed during the long pause; this is not a current-source pass.

The fresh December 1 script attempted 41 UI cases before the XML addition: **41 executed, 38 failed**, 175.199 seconds, exit 65 (`native.log`, `UI.xcresult`). Failures included a missing save sheet, a detail-toggle assertion and lost AX helper connection, followed by explicit “Not authorized for performing UI testing actions” errors. Three cases passed. These failures required the clean rerun recorded below; they are not counted as successes or all presumed product defects.

A one-case launch retry failed before executing its test: runner timed out enabling automation mode (`ui-authorization-check.log`, `UI-authorization-check.xcresult`), exit 65. Read-only diagnosis found an on-console session, the intended unsandboxed UI-runner entitlements, developer-tool authorization disabled and System Settings → Privacy & Security → Developer Tools → Terminal Off. Xcode and the relevant Settings pane were opened for inspection. No permission, security protection or authentication setting was changed. The user was asked to authorize normal local developer-tool testing. That was the state before the user requested another retry; the passing current-source run below supersedes that pending status.

The subsequent full current-source retry **passed all 44 UI tests, 0 failures (0 unexpected), in 1516.988 seconds**, with `TEST EXECUTE SUCCEEDED` and xcodebuild exit 0. Evidence: `ui-retry-current.log` and `UI-retry-current.xcresult` under the evidence root. This clears the automation blocker for this run; no security settings were changed by the assistant, and no permanent OS repair is claimed. No source changes or rebuild were needed for the retry. It supersedes the older focused/historical UI scope for the current implementation.

Specific new coverage: djay XML no-overwrite save **49.787 seconds**; rekordbox XML no-overwrite save **49.627 seconds**; shared XML changed-source refusal **40.452 seconds**. Folder reconnect lost-admission recovery **48.290 seconds**, changed-replacement refusal **39.172 seconds**, identical-byte/identity preservation **51.538 seconds**. The full suite also passed existing Serato export protection, planner, backup/restore, audition, inbox/monitor recovery, light keyboard navigation and window resizing. All fixtures were temporary; no real DJ library was used.

Exported XCTest attachments to `retry-current-screenshots/` under the evidence root. Inspected `native-djay-xml-export`, `native-rekordbox-xml-export`, `native-folder-reconnection-review`, `native-light-appearance` and `native-workspace-resized`: separate readable target controls, full replacement path visible beneath the single-line editor, clear keyboard focus, retained sidebar navigation and teal/green branding. No overlap or clipped controls appeared in these captured states. This is screenshot/state coverage, not a full VoiceOver or every-window-size certification. Screenshot filenames are mapped in the exported `manifest.json`; artifacts remain local temporary evidence rather than Git assets.

## Manual native UI and visual verification

Using the already-authorized native computer-control channel, launched the exact final Release app with `--ui-testing --synthetic-data` and `AUTOCUE_DESKTOP_DATA=/tmp/booth-buddy-manual.IT53p1`. No production workspace was selected.

Observed successful generated-WAV scan → one-minute plan → exact proposal approval → verified preview → rekordbox XML save → djay XML save. A second save to the existing export was rejected by the app even after the save panel's Replace action. Both saved XML files independently parsed with the expected source URI and one membership, had mode 0600 and identical SHA-256 `ee574597aa0444280fdfd1a2862eab3a934709715a9715c9d3034b2aaa263022`.

Files: `New planned set.xml` and `New planned setdjay test.xml` in the manual root. The second name reflects manual synthesized typing appending the requested label; it is not a product filename assertion. Source SHA-256 remained `ee94848050d676292a0a6ba0b0ecd4808b9f5b328c7ad67358c366e711f7c95b` through both exports. Then deliberately appended bytes to that generated fixture only: the next export displayed a stale-preview error and `blocked test.xml` was not created. Audit: `manual-export-audit.json` in the manual root. The verification app was closed afterward.

Captured and inspected the live native export screen in the tool conversation: separate Serato/rekordbox/djay controls, readable wrapped boundary text and collision error, intact navigation and teal branding. The screenshot was not written into Git or claimed as an XCTest attachment. This does not certify all window sizes, light appearance or VoiceOver for the new controls. The earlier reconnect screenshot review prompted the added wrapped replacement path and selection lock; the current full XCTest follow-up and screenshot review above now pass.

## Transfer fixtures and remaining gates

The historical three-song archive is no longer present at its old temporary path. A new generated-only technical acceptance pack was created and ZIP/member hashes verified: `/tmp/BOOTH-BUDDY-machine-transfer-20261201/BOOTH-BUDDY-synthetic-DJ-audio.zip`, **32,881 bytes**, mode 0600, SHA-256 `aa1d46986b308b50c84f8adb8d9020e06fbb53f2d53c623b1dd507725a79714a`. It contains three distinct tagged 60-second silent stereo 44.1 kHz/16-bit WAVs, README and hash manifest, and no DJ database, credentials or personal music. Transfer separately before temporary cleanup; regenerate absolute-path exports after extraction. It does not recover the original archive or provide audible-output/musical-quality acceptance.

Highest priorities: install/configure isolated djay/rekordbox acceptance environments and verify import/configuration, exact order/count/repetitions, every-track playback and unchanged original libraries on recorded versions. Neither target app was installed here when inspected. Complete selected-library import/provenance and reviewed cue/grid interchange separately; the existing engine rekordbox adapter remains a stub. Serato installed row-order/all-track playback remains pending too.

Physical-drive/sleep/wake/scale testing, clean-machine upgrade/recovery, signing/notarization, shipped-dependency rights and commercial operations remain release gates. This checkpoint is not paid-distribution clearance. The real DJ libraries were not accessed or modified. Keep all three targets' development/acceptance work inside the separate test account on the DJ laptop.
