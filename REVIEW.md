# Auto-Cue review

Reviewed the cue engines and the Serato tag writer. Tests use synthetic envelopes, word lists, grids, and tag bytes. They do not open, create, or modify audio files, Serato crates, or a Serato database.

Run the new suite with `python3 -m unittest discover -s tests -v`. `engine/test_rules.py` and `engine/test_rules_v2.py` still cover the v1 and v2 rule fixtures.

## Fixed here

- `docs/google-handover/serato_io.py` and `models_and_rules.py` were not valid Python (methods and dataclass fields sat at column 0), so the writer could not be imported.
- Markers2 `COLOR` was written as `COLOR\0\0\0\0\xff\xff\xff`. The length field is big-endian, so that is length 255, and `engine/read_serato.py` then swallowed the cue entries that followed. The tag also omitted the inner `01 01`, the newline every 72 base64 characters, and the pad to 470 bytes. `engine/serato_tags.py` now builds a payload that round-trips through `read_serato.markers2`.
- There was no Markers_ writer. The new one encodes the fixed 5-cue / 9-loop block with serato32. It refuses a cue index above 4 or a loop index above 8, because Serato prefers Markers_ and a short tag would hide the other hot cues.
- The file writer refused nothing and called `audio.save()`. It now refuses unless `allow_file_write=True`, refuses `.crate`, `database V2`, `master.sqlite`, and any `_Serato_` path, and refuses when Markers2 already has a cue, loop, or flip, or when a Markers_ tag is present and the caller is not replacing it. Tests never set the flag.
- `Track.vocal_onset_near` could not report an onset at frame 0 (`on[i]` was compared with itself) and the search interval was open at `t + win`. A bar with no samples before it is treated as quiet.
- `lyrics.vocal_drop_bar` mapped every negative bar onto `v[0:1]` via `max(0, start)` / `max(1, end)`, so a loud first sample could look like a vocal drop. Bars outside the stem are silence. `first_sung` now orders words by time.
- `rules_v2` required `jA >= 0` on top of "first full bar inside the track". When downbeat 0 is after t=0, bar -1 can still start at t=0, and the extra check picked a shorter lead-in (4BS instead of 8BS). A placed name longer than 10 characters is flagged; "Last Chorus" is 11. C and D stay suggestions.
- `classify_mix_out_character(-1, ...)` used Python's negative slice and classified the end of the energy list.
- Importing `read_serato.py` executed the file scan (`sys.argv` plus every `*.mp3`). The scan is now under `__main__`. `stress5/post.py` still execs the source above `res = {}`.

## Remaining issues

1. **v5 still clamps the first bar at 0.** `rules_v5.Song.first` is `max(0, ceil(-t1 / bar_s))`, and `bar_frac` / `lead_frac` return `None` for every negative index. That is the same grid case as the v2 fix, but cold-start and the loop search treat "no stem data" differently from "bar 0". Changing it without a v5 fixture that does not load real `npz` files would move START. Left as is.

2. **The same stem-slice alias is still in other tools.** `engine/stress5/post.py` builds a vocal fraction with `max(0, start):max(1, end)`. `rules_v5.frames` clamps with `max(0, t)` too. `lyrics.vocal_drop_bar` is the one the v2 EXIT check calls, and that one is fixed. These copies only run on the box paths.

3. **The handover profile does not drive the layout.** `snap_vocal_to_downbeat`, `mix_out_target`, `chorus_first_mode`, `include_outro_type_in_label`, `vocal_tease_loop_bars`, and `confidence_review_threshold` are stored and never read. The handover slots (INTRO, PRE-VOC, VOCAL START, …) are not the approved A–H layout in `docs/cue-logic.md`. Filling those fields in would be new behavior.

4. **Colors do not agree.** SPEC 3.7 stores H as `00CC00` (bright green, when H meant "go"). `rules_v2` stores H as `#CC0000` and G as `#CC00CC`. `rules.py` stores the Serato *display* colors (`#006838`, `#1FAD26`) rather than the bytes written into Markers2. The Oct 15 layout renamed the slots. Left unchanged.

5. **Markers_ on Cullen's Serato is still an open pilot.** Holzhaus says Serato prefers Markers_ when it is present; serato-tools says newer Serato ignores it (`docs/RESEARCH-SPEC.md`). This change will not write a 5-cue legacy tag over an 8-cue layout, and it will not delete an existing Markers_ tag. Empty Markers_ cue slots are type `1` with the set-flag cleared. The published sample had all five cues filled, so that type byte is inferred from the entry-type table.

6. **Markers_ offset 0x0a is an undocumented constant** (`00 7f 7f 7f 7f 7f`), copied from the published sample. A wrong value would only show up inside Serato.

7. **Containers other than MP3 GEOB are not written.** No AIFF, FLAC, WAV, or M4A (`----:com.serato.dj:markers` / `markersv2`). The opt-in writer is `MP3()` plus a GEOB frame.

8. **(Partly fixed) Backup and symlinks.** FIXED: `assert_write_allowed` now resolves symlinks and checks both the given and real path; the writer takes a verified byte-identical backup (`make_verified_backup`), edits a temp copy, and renames it over the real file. STILL OPEN: no sidecar of GEOBs separate from the full-file copy, no snapping to a beatgrid, no decoder offset; `allow_file_write=True` can still modify an MP3 with no cues. Original note: The writer does not snap to a beatgrid, apply a decoder offset, or save a sidecar.** SPEC wanted every existing `Serato *` GEOB copied aside before a write. Positions are the milliseconds the caller passes. `allow_file_write=True` can still modify an MP3 that has no cues. Nothing in the tests sets that flag. mutagen is not installed in this environment, so the save path was not exercised.

9. **(Fixed) BPMLOCK and track colour are preserved.** `write_markers2_cues_and_loops` carries over COLOR and BPMLOCK from the old Markers2 (an explicit `track_color` overrides colour). `has_user_markers2` is now True for a non-default colour or a set BPMLOCK; cue/loop/flip refusal uses `has_user_cues_markers2`. Unknown non-cue Markers2 entries are still not carried over. Original note: BPMLOCK is dropped unless the caller passes it.** `build_markers2(..., beatgrid_locked=True)` can emit it. `write_markers2_cues_and_loops` does not copy a BPMLOCK out of the old tag before replacing Markers2. A file whose only Serato marker data is COLOR + BPMLOCK would lose the lock.

10. **`read_serato.markers2` is still a partial parser.** It does not read Markers_, loop color, or the locked flag, and it does not apply the spec's "base64 string one byte too long, append `A`" repair. It does accept the newline and the null pad.

11. **Vocal level is a whole-stem 95th percentile.** `vocal_onset_near` and `vocal_drop_bar` use `0.2 * percentile(x, 95)`. A quiet first vocal under a louder chorus can miss the gate. The threshold is the one the engines already used; retuning it needs real stems, which these tests do not touch.

12. **v1 and v2 layouts both still ship.** `engine/rules.py` places A 16 bars back, C on the last chorus, and H 16 bars before D. `engine/rules_v2.py` is the Oct 15 A–H layout (8BS…1BS, START, suggest C/D, GO, EXIT, E/F empty). `engine/test_rules.py` locks the v1 behavior on purpose.

13. **"Last Chorus" is 11 characters.** SPEC 3.4 says written labels should be flagged over 10. v2 now adds that flag and still uses the name from `docs/cue-logic.md`. C/D are suggestions, so the flag does not change their status. Serato's on-screen truncation was not checked.

14. **`pick_start` still moves an engine START at bar 4 or earlier to bar 8** and caps confidence at 0.7. That is the v2 no-intro rule. v5's `fix_start` is off by default because turning it on scored worse. Do not "fix" it again without a new score against review marks.

15. **`clean_beat` returns False when the window runs past the stem array,** so a 4-bar outro loop at the end of a short stem is rejected instead of measured on the frames that exist.

16. **A negative downbeat becomes a negative millisecond** in `generate_cues_and_loops` (`int(round(sec * 1000))`). The tag builder then raises. The plan is not flagged before that.

17. **Payloads were not loaded in Serato DJ**, and serato-tools / triseratops are not in this repo. Checks are the Holzhaus byte layout plus this repo's Markers2 reader. Loop bytes `FF FF FF FF` and alpha `00` match the published sample, not a deck.
