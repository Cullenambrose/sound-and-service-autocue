# Read-only DJ XML review — December 8, 2026

Library overview and detail now offer **Review DJ playlist XML…**. An explicit native file picker reads one selected XML snapshot and shows its path, SHA-256, collection/playlist counts, folder context, declared title/artist, and ordered/repeated memberships. The first 100 memberships of the selected playlist are rendered with an explicit displayed/total count. Clear file review discards the view-local snapshot. Starting another selection clears old evidence; cancellation and refusal are explicit.

This is a review, not catalog adoption or native DJ-database access. Referenced media is never opened, scanned or claimed available by this feature. Titles/artists remain XML declarations. Cues, grids and other metadata are not imported. It does not implement the existing engine rekordbox adapter, read a native djay database or inspect Serato crates. Existing export workflows and backend APIs/contracts are unchanged.

## Supported subset and bounds

- UTF-8 `DJ_PLAYLISTS Version="1.0.0"`, one COLLECTION and one playlist root folder; track-ID playlists (`KeyType="0"`) only. Other encodings, versions and location-key playlists fail explicitly.
- Absolute `file://localhost/` URIs, percent-decoded without filesystem resolution. Remote hosts, credentials, query/fragment, invalid escaped URIs, relative locations and control-character paths are rejected. Paths and Unicode spelling are preserved as declared; path identity is not certified.
- Signed 32-bit track IDs are resolved as integer identities; ambiguous duplicates, missing references, inconsistent counts and duplicate sibling names are rejected.
- Maximum 8 MiB input, 10,000 collection records, 2,000 playlist-tree nodes, depth 16, 1,000 playlists and 20,000 ordered memberships. Limits reject rather than silently truncate parser results. Only UI rendering is capped to its declared first 100 rows.
- DOCTYPE/entity declarations are rejected; XML external-entity loading is disabled. File reads and parsing run off the main actor. Source bytes are hashed from the same bounded snapshot that was parsed.
- Supported fields are reviewed rather than a promise of complete vendor-schema validation. Other track metadata is ignored. This milestone does not certify every target version or large production library.

Primary format references rechecked December 8: [rekordbox developer interface](https://rekordbox.com/en/support/developer/) and [official XML format list](https://cdn.rekordbox.com/files/20200410160904/xml_format_list.pdf). The latter defines folder/playlist nodes, track references, UTF-8 fields and local file URIs. The existing djay XML-source route and its installed-app acceptance limits remain in `DJ-APP-COMPATIBILITY.md`.

## Files changed

- `StudioApp.swift`: Foundation-only bounded review model/parser and native Library review card/file picker, snapshot provenance and ordered display.
- `test_native_workflow.py`: production-parser harness and seven review scenarios: exact Unicode/path/order/repetition, nested/empty playlists, production exporter round-trip without invented tags, entities/encoding/size/malformed refusal, identity/count/version/key-type refusal, URI refusal and depth/duplicate-name refusal.
- `AutoCueStudioUITests/AutoCueStudioUITests.swift`: file selection/order/source-preservation/no-crate-adoption/clear scenario. Assertions were adjusted to the accessibility grouping actually observed during manual review.
- `DEVELOPMENT-HANDOFF.md`, `DJ-APP-COMPATIBILITY.md` and this record: scope, evidence and remaining gates.

No backend source, schema, planner, library-operation contract, audio/tag/cue writer or export encoder changed. Teal/green branding remains. No Metal or competitor assets. Real DJ libraries were not opened or changed.

## Exact build and test evidence

Evidence root: `/tmp/booth-buddy-verify.gL8jhM/`.

| Check | Result | Log |
|---|---|---|
| Final native/model/audition/runner tests | 95 passed, 14.202 seconds, exit 0 | native-model-final-unrestricted.log |
| Preflight units | 8 passed, 0.032 seconds | preflight-tests.log |
| Serato acceptance units | 12 passed, 0.021 seconds | serato-acceptance-tests.log |
| Backend/planner/backup/inventory | 150 passed, 12.114 seconds | backend.log |
| Synthetic Node | 100 passed, 0 failed, 0 skipped, 161.958667 ms | node.log |
| Final test build / analysis | TEST BUILD SUCCEEDED / ANALYZE SUCCEEDED, exit 0 | build-final.log |
| Final Release | BUILD SUCCEEDED, exit 0 | release-final.log |
| Final development preflight | passed, exit 0 | preflight-final.json |

App: `FinalReleaseData/Build/Products/Release/AutoCue Studio.app` under the evidence root. Fingerprint: `e00f3396ddf62399689986a51e6ff5e228468782e4aa8b20faad6699c77c03da`. Expected AppIntents metadata-skip warning only. Final model tests include the last encoding-only production change; backend/Node code was unchanged afterward.

Early test development caught two test-fixture errors: attempting to write an ElementTree object instead of its XML bytes, and expecting one track from the existing two-track exporter fixture. Both corrected. An earlier script stopped on that fixture assertion (`/tmp/booth-buddy-verify.hqXm2s/`). A final sandboxed discovery attempt could not bind the audition test's localhost server (90 cases executed with one setup error); the permitted unrestricted rerun above passed all 95. A preliminary Release preflight ran before packaging completed and failed; completed builds and final preflight passed. No bundle was patched.

Automated UI remains blocked for this checkpoint. The initial 46-case suite attempt and its single bounded retry both timed out enabling automation mode **before any case ran**, exit 65 (`native.log`/`UI.xcresult`, `native-retry.log`/`UI-retry.xcresult`). The helper preserved both and stopped as designed. A later focused attempt after manual UI inspection also failed initialization, **zero cases**, exit 65 (`ui-focused.log`, `UI-focused.xcresult`). Final 46-case test build compiles; no passing current-source XCTest case or full-suite pass is claimed. Read-only developer-tool status reported disabled; no authorization/security settings were changed. The previous full 45-case pass is historical after this feature addition.

## Manual native UI and visual findings

Launched the completed earlier Release app explicitly with `--ui-testing --synthetic-data` and `AUTOCUE_DESKTOP_DATA=/tmp/booth-xml-manual.3YZMoj`. Only generated `DJ review.xml` and `Invalid.xml` were selected. The initial background window did not open its picker; File → New BOOTH BUDDY Window produced a focused test window and normal controls worked. This is a launch/focus observation, not a claimed fix.

Observed valid XML selection → source/hash/counts → both repeated ordered memberships with Unicode and decoded local paths → unsupported-version refusal clearing old evidence → explicit cancellation. The referenced path was deliberately nonexistent. Snapshot hash displayed by the app matched the file after the flow: `f34a4fd407693fd1ef211f82e57bbe45366b34f8cee294778bcb39b0780282bb`. Read-only audit found **zero personal crates** afterward. Evidence: `manual-audit.json` under the manual root. The app was closed and confirmed absent from running apps.

Captured and inspected the live native review screen in the tool conversation: readable wrapped source/hash, numbered repeated entries, playlist selection, clear action, preserved sidebar/navigation and teal branding. The capture is not a filesystem PNG or XCTest attachment. Manual review preceded only the final parser encoding check and UI assertion changes; final builds/unit tests verify those changes. Light review state, resize/VoiceOver/contrast at every state, and the new XCTest workflow remain unverified. SwiftUI groups adjacent summary/entry text in accessibility output; test assertions now use that observed grouped text rather than nonexistent individual labels.

## Next acceptance gates

Restore normal local XCTest automation and run all 46 cases, including the new file-picker/no-adoption scenario. Actual selected-playlist adoption needs its own source/revision/durable-review contract; this snapshot must never silently become catalog data. Location-key playlists/native djay/Serato import, cue/grid interchange, installed target import/order/repetitions/all-track playback, physical drives and clean-machine behavior remain separate work. Production signing/notarization, shipped-dependency rights and commercial operations remain open. No paid-release or fully accepted three-target integration claim.
