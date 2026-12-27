# Booth Buddy (native rebuild)

Booth Buddy is the Mac setlist prep app that ties into the booking platform. A client
picks their music in the booking site (must-plays, do-not-plays, songs for each moment
like the first dance). Booth Buddy pulls that plan, finds each song in the DJ's own
library, and builds the crates for the gig. That link to the booking flow is what sets
it apart from other prep tools.

This folder is a self-contained Swift package. It does not need the Python service in
`web/` or the older `desktop/` app.

## Plan

**How it fits together**

| Part | What it does | Builds on |
|---|---|---|
| `PrepCore` | Contract models, same-song matcher, picking the right file, the prep list, exports (Serato crates, rekordbox XML, M3U, CSV) | Linux and macOS |
| `LibraryImport` | Reads the DJ's library: Serato `database V2`, rekordbox XML, djay Pro exports or a music folder. Read only. | Linux and macOS |
| `PrepSync` | Talks to the booking platform: device pairing, the events feed, prep reports | Linux and macOS |
| `BoothBuddyApp` | The SwiftUI window, Keychain storage, AVFoundation tag reading | macOS 14+ only |

**1. Connect to the DJ's account.** No passwords in the app. The DJ types their
booking site's address and presses Connect. Booth Buddy shows an 8-letter code and opens
the site's Connect a Mac page; the signed-in owner checks the code and presses
Connect this Mac. The app receives a connection key once and keeps it in the Keychain.
The key works only for that DJ's business and stops working if it is revoked or the
person is no longer an owner, or after six months without a sync. Contract (2.1):
[`contracts/prep-sync-v2.md`](contracts/prep-sync-v2.md), with the booking platform's example
feed copied byte for byte in `contracts/fixtures/prep-sync-v2-events-response.json`.
Booking side: dj-booking-platform draft PR #74 (2.1 rebuilt on the platform's newer branch).

**Plan changed since your last prep (2.1).** Each gig carries the plan's fingerprint and the
last prep report. When the client changed the plan after that prep, the gig list shows
"Plan changed" and the gig says what changed, do-not-play first. The prep report sends the
fingerprint back; if the plan moved on in between, the site answers `409 plan_changed` and
Booth Buddy refreshes and says so instead of storing a stale report.

**2. Pull each booking's music plan.** `GET /api/autocue/v2/events` returns confirmed
bookings for the next 90 days with must-play, play-if-possible and do-not-play lists,
moments (from the run of show, with the song picked for each), and preferences
(clean edits only, guest request rule, genres, playlist links). Errors are shown and
never treated as "no songs". Formats other than 2.x are refused.

**3. Match against the local library.** The same-song rules are shared with the
booking platform and pinned by `contracts/fixtures/matcher-cases.json`. For each song
Booth Buddy picks the best file: the edit the client asked for, clean edits when the
client wants clean only, lossless before compressed, and never a file Serato marks
missing. Close-but-unsure matches are offered for the DJ to confirm, never picked
automatically. Do-not-play songs found in the library are listed and kept out.

For djay Pro, open **Library → djay Pro / Master Music**. Use the preset
(`~/Music/Master Music`) or choose a different folder. Import a CSV, M3U, M3U8 or
DJ_PLAYLISTS XML to verify its entries against that folder. Booth Buddy checks
paths first, then filenames, then normalized artist and title. Ambiguous entries
stay unresolved. Only matched tracks enter the library.

**4. Export.** One parent list for the whole set plus one per moment (in run-of-show
order), Must play and Play if possible:
- Serato: crates under `Booth Buddy` in `_Serato_/Subcrates`, on each drive that
  holds the files. Written only when the client's plan is confirmed or locked. Only
  `Booth Buddy%%...` crates are ever created, replaced or removed; the database and
  other crates are never touched.
- rekordbox: an import XML (load it under rekordbox xml in rekordbox).
- **Export for djay Pro** saves a whole-set M3U8 with absolute paths and an XML
  file with the set and its groups. Choose a destination without same-named files.
  Prep skips files outside Master Music and unavailable files. If no selected files
  verify, it saves nothing. Check the counts and audition the result before the gig.
- VirtualDJ, Engine DJ and others can use the standalone M3U8 playlist.
- A CSV prep sheet with every pick, its moment, time, status and file.

**5. Report back.** After an export of a confirmed plan, Booth Buddy sends a prep
report (songs found, songs to get, do-not-play hits) so the booking site can show
the DJ what is left.

**Next, not in this PR:** reading Serato cue/BPM data into the set order, transition
suggestions from the existing Python engine, guest request matching on the night,
a signed and notarized `.app` with its own icon.

## Run it on a Mac

1. Open `BoothBuddy/Package.swift` in Xcode 15.3 or later (macOS 14+).
2. Pick the `BoothBuddyApp` scheme and My Mac, then Run.
3. Or in Terminal: `cd BoothBuddy && swift run BoothBuddyApp`.

Tests: `swift test` (Linux or Mac), or Product > Test in Xcode.

The booking site must have PR #74's routes deployed with `MULTI_TENANT_ENABLED=true`.
For local testing use `http://localhost:3000` as the site address.

## What is verified where

- Linux (`swift:6.0` toolchain): the three libraries build in Swift 5 and Swift 6
  language modes, and all tests pass. CI repeats this on every PR.
- macOS CI (`macos-15`): builds the whole package, app included, and runs the tests.
- Needs a person on a Mac: the window and flows, Keychain prompts, reading a real
  Serato library, and whether Serato, rekordbox and djay load the exported files.
