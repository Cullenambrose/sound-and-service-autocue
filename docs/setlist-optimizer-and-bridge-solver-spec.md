# Booth Buddy Setlist Optimizer + Bridge Solver Spec

Status: approved direction for Booth Buddy (Mac prep app, `sound-and-service-autocue`).
Step 1 (engine only) is implemented on `feat/setlist-harmonizer-and-bridge-solver`.
Steps 2 and 3 are future work.

## Why

DJ.Studio's Harmonize (formerly Automix) orders a playlist with a path search over
pairwise transition scores built from **BPM and Camelot key only**. Its public docs
say it does not use energy, genre, or crowd context. It offers a BPM-vs-key balance,
a tempo direction, an optional maximum BPM jump, locked opener/closer tracks, and a
bridge "Solver" that finds one library track to sit between two clashing tracks.

Booth Buddy already has a deterministic beam-search planner in
`engine/setlist/planning.py` (`BEAM_WIDTH = 128`, wedding phases, `must_include`,
`pinned`, `exclude`, `clean_only`, `energy_target`, `MAX_ALTERNATIVES = 3`) and
shared Camelot/BPM scoring in `engine/setlist/scoring.py`. This spec upgrades that
engine to match the Harmonize controls and then beats it for open-format and wedding
DJs by using event phases, client must-plays, and (later) AI vibe grouping.

Everything in Step 1 is local, deterministic, and costs $0 in API calls. All new
policy and settings fields are optional with defaults that reproduce today's
behavior exactly.

## 1. Harmonize Controls (Step 1 engine, Step 2 UI)

New optional top-level fields on the planner policy (`validate_policy`):

| Field | Values | Default | Meaning |
|---|---|---|---|
| `bpm_key_balance` | number `0.0` to `1.0` | `0.5` | `0.0` = judge transitions on BPM only, `1.0` = Camelot key only, `0.5` = today's balance. |
| `harmonic_mode` | `"safe"` or `"bold"` | `"safe"` | Safe: same key, +/-1 Camelot step, relative major/minor. Bold: also accepts the +2 "energy boost" step and diagonal moves (number +/-1 and letter change). |
| `tempo_direction` | `"any"`, `"ascending"`, `"descending"`, `"phase_arc"` | `"any"` | Prefer each next track's tempo to rise, fall, or follow the wedding energy arc (build through open dancing, ease off for last dance). |
| `max_bpm_jump` | positive number, or omitted | omitted (no cap) | Soft cap on the BPM change between adjacent tracks, measured against the closest of the same, half-time, and double-time tempos. |

Rules:

- Invalid values (out of range, wrong type, unknown enum, non-positive cap) raise
  `ValueError` like every other policy field.
- Defaults must not change any existing plan, score, or normalized policy output.
  Normalized policies only carry a new field when the caller supplied it.
- The balance re-weights only the BPM and Camelot transition terms. Must-play,
  request, playlist, energy, and genre terms are untouched.
- `max_bpm_jump` and `tempo_direction` adjust transition scores; they never make a
  pinned, must-include, or otherwise required track ineligible, so existing
  feasibility guarantees hold.
- Locked opener/closer/pinned behavior already exists through `pinned`.

### Per-transition match badges

Each adjacent pair in a planned alternative gets metadata:

- `tier`: `"green"` (smooth: same key or relative major/minor, small BPM change),
  `"yellow"` (workable: +/-1 Camelot step, or a moderate BPM change),
  `"blue"` (bold but musical: +2 energy boost or diagonal move, only credited in
  bold mode), or `"clash"` (key clash, BPM jump over the cap, or tempo moving
  against the requested direction).
- `camelot_move`: short label such as `"same"`, `"+1"`, `"-1"`, `"relative"`,
  `"+2 energy boost"`, `"diagonal"`, `"clash"`, or `"unknown"`.
- `bpm_delta`: signed BPM change from the outgoing to the incoming track, using
  half/double-time equivalence when that gives the smaller change; `null` when
  either BPM is unknown.
- `reason`: one concise line, e.g. `"8A -> 9A (+1) · +2 BPM · Energy lift"`.

Badges are additive output (a new `transitions` list per alternative) plus a
helper API, so existing alternative fields stay unchanged.

### "Try Another Order"

`plan_set` already keeps up to `MAX_ALTERNATIVES = 3` feasible orders. Step 2
exposes them in the Mac UI as a one-click "Try Another Order" that cycles the
returned alternatives while pinned opener/closer/locked tracks stay fixed. No new
engine search is required for this.

## 2. One-Click Bridge Track Solver (Step 1)

`solve_bridge(track_a, track_b, library, policy=None, limit=3)` in
`engine/setlist/transitions.py`, exported from `engine/setlist/__init__.py`.

- Scans the caller-supplied local library for a single bridge track that sits
  between `track_a` and `track_b`.
- Excludes `track_a`, `track_b`, other versions of the same song as A or B, and
  any ID in `policy["exclude"]`.
- Honors `clean_only` with the same clean/dirty version rules the planner uses.
- When a phase or `energy_target` is supplied, prefers bridges whose energy fits
  that phase.
- Ranks candidates by `score(A -> Bridge) + score(Bridge -> B)` using the same
  harmonize-aware transition scoring, with a deterministic tie-break by file ID.
- Returns the top `limit` (default 3) bridges, each with its combined score and
  both transition badges/reasons (`A -> Bridge`, `Bridge -> B`).
- Returns an empty list when the library has no usable bridge; never raises for
  "no good bridge". Invalid inputs still raise `ValueError`.
- Inserting a bridge never reorders the rest of the set; the caller inserts it.

## 3. Layer 2: AI Mini-Set Grouping (future Step 3)

Optional "Group by Vibe" pass before beam search:

- Sends track metadata, the event phase (`cocktail`, `dinner`, `open_dancing`,
  ...), and client must-plays / vibe notes to `engine/gemini_assist.py`.
- Uses that module's existing response cache and lifetime spend cap, so repeat
  runs cost nothing and total spend stays bounded. If the assist is unavailable
  or over budget, planning falls back to the deterministic Step 1 order.
- The model only clusters tracks into 3-5 song era/genre/crowd mini-sets. It
  never picks the final order.
- `planning.py` then runs the deterministic Camelot + BPM optimization inside
  each mini-set and scores the pivot tracks between mini-sets (or marks an
  echo-out / quick-cut handoff).
- This prevents harmonic-only trainwrecks, such as 70s disco straight into modern
  hip-hop when both happen to be 8A at 120 BPM.

## Implementation order

1. **Step 1 (this branch):** slider balance, Safe/Bold Camelot table, tempo
   direction, half/double-time aware `max_bpm_jump`, transition badges, and
   `solve_bridge()` in `engine/setlist/`, with unit tests.
2. **Step 2:** Harmonize bar, transition badges, "Try Another Order", and the
   "Solve" bridge popover in the Booth Buddy Mac UI.
3. **Step 3:** optional cached, cost-capped AI Mini-Set Grouping.

## Guardrails

- Pure functions only: no filesystem, network, crate, or tag writes.
- Existing Serato crates are never modified by this feature.
- Backwards compatible: all existing engine, planner, studio, and Swift tests
  must pass unchanged.
