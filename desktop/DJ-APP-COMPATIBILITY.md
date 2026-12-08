# Required DJ app compatibility — priority 0

Serato DJ Pro, djay Pro on macOS and rekordbox on macOS are required BOOTH BUDDY v1 targets. The user's December 1 instruction makes this the next product priority ahead of optional assistant/provider features. A valid export file is not installed-app acceptance, and none of these targets should be advertised as fully accepted until its matrix passes on recorded versions.

## Current delivery

| Target | Native handoff | Current boundary |
|---|---|---|
| Serato | Export to Serato… → new `.crate` | Existing strict encoder, exact source verification and private no-overwrite save. Historical installed test crate appeared; visible row-order/all-track playback acceptance remains open. |
| rekordbox | Export to rekordbox… → new `DJ_PLAYLISTS` XML | Ordered membership, collection references, local file URIs and filename labels. Installed import/order/playback acceptance pending. |
| djay | Export for djay (XML)… → same supported-format XML for its External Apps/Rekordbox source | Requires djay Pro with that source/configuration available. Installed XML-source/order/playback acceptance pending; this is not a claimed generic direct M3U import or native djay-database writer. |

All three native save paths reverify the existing approved export preview through the same backend ZIP/manifest/source-byte proof. XML output uses UTF-8, XML 1.0 escaping and `file://localhost/` URI encoding. Collection IDs are local deterministic integers; playlist entries preserve declared order and repetitions. Distinct UTF-8 path spellings are not silently combined. File basenames supply display labels; source tags are not read or invented by the encoder. Cues, beatgrids, streaming tracks, DRM conversion and audio copying are not part of this handoff. Target applications may interpret repeated playlist references differently; that is an explicit acceptance check, not permission to drop memberships.

The file save is explicit, private and atomic with no overwrite, even if a save panel offers replacement. Exporting does not edit an external database, existing playlist, audio/tag/cue file or live DJ library. Imports happen deliberately inside each DJ app. Regenerate exports after paths change; a portable XML/crate file does not make referenced audio portable.

The December 1 native macOS UI suite passed all **44 tests, zero failures**, including all three target export paths, no-overwrite protection and changed-source refusal. See `DJ-COMPATIBILITY-VERIFICATION-2026-12-01.md` for exact build/test results and screenshot findings. These app-side checks do not close installed-target acceptance below.

Successful current-crate exports now show a selectable full saved path and explicit **Show in Finder**, with no automatic DJ-app launch or import. A failed/canceled new attempt clears the old success action. The export-location milestone passed seven focused UI scenarios, followed by both XML flows after a teal-color correction; see `NATIVE-EXPORT-HANDOFF-VERIFICATION-2026-12-06.md`. That checkpoint had focused-only coverage; the full-suite follow-up below supersedes that limit.

Current follow-up: the **full 45-case native macOS UI suite passed, zero failures, 1606.007 seconds**, including all target export flows and new light-mode cancellation/missing-location recovery. See `NATIVE-EXPORT-RECOVERY-VERIFICATION-2026-12-08.md`. This closes the older milestone's focused-only UI scope; installed-target import/playback acceptance below is still open.

Incoming-file review is now available for an explicitly selected rekordbox-format XML (track-ID playlists only), including files used for the djay XML-source handoff. It displays source path/hash, folders and ordered/repeated memberships; no media or DJ database is opened and no catalog adoption occurs. See `NATIVE-DJ-XML-REVIEW-2026-12-08.md` for limits, manual proof and current blocked UI-automation scope. The previous full 45-case pass predates this new review; the 46-case suite still needs a successful run.

## Acceptance required for each target

1. Record exact app/macOS versions in an isolated test account; import only generated or explicitly authorized disposable fixture audio.
2. Import/configure the saved handoff using the target's supported UI. Check Unicode/space/percent/hash paths, XML names, exact track count/order, repeated memberships and two playlists without unintended collisions.
3. Load and play every exported track. Check missing/changed-file refusal and external-drive path behavior; do not confuse file generation with successful playback.
4. Reopen the DJ app and verify persistence, then repeat an export to a new file. Prove existing native databases/playlists and fixture bytes were not changed by BOOTH BUDDY.
5. Separately scope selected-library import/read-only provenance and reviewed cue/grid interchange. The existing engine rekordbox adapter is still a stub; these exports do not complete it. Any later native database or cue/grid integration needs its own contract and acceptance.

No djay or rekordbox application was installed on this development Mac when inspected December 1. Installing/configuring them and testing real GUI imports remains a gate. Do not use the DJ laptop's production account or libraries as acceptance fixtures.

## Primary references checked December 1, 2026

- [rekordbox developer playlist interface](https://rekordbox.com/en/support/developer/) and [official XML format list](https://cdn.rekordbox.com/files/20200410160904/xml_format_list.pdf): playlist/collection structure, local file URI convention and XML encoding. UI menu placement varies by version.
- [Algoriddim's supported library-transfer guidance](https://help.algoriddim.com/topic/using-djay/move-playlists-cues-between-devices): recommends External Apps for desktop access to other DJ software rather than direct third-party writes into djay's media library.
- [Algoriddim External Apps manual](https://help.algoriddim.com/user-manual/djay-pro-windows/music-library/advanced/adding-external-apps): source selection/configuration workflow. This Windows reference is supporting documentation, not macOS acceptance.
- [Algoriddim support investigation of the macOS rekordbox XML source](https://community.algoriddim.com/t/rb-external-apps-collection-not-loading/40399): staff-confirmed XML parsing is additional evidence for the candidate djay route; it is not a formal guarantee for every version.

OneLibrary is a separate vendor-supported transfer path; BOOTH BUDDY does not currently generate a OneLibrary USB database. No compatibility badge, automatic sync or successful cue/grid migration is implied.
