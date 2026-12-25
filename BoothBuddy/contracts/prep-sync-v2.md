# Prep sync contract v2 (Booth Buddy Mac app <-> DJ booking platform)

Version: **2.1.0** (draft, Dec 25 2026; 2.0.0 was Dec 22). 2.1 only adds fields and one
error code, so a 2.0 app keeps working. Replaces event sync v1 for the multi-DJ
platform (`cullenambrose/dj-booking-platform`). v1 (`/api/autocue/events`) stays as
it is for the single-business site and returns 503 in multi-DJ mode.

The booking platform is the source of truth. Every response carries
`contract_version`; the app refuses any major version other than `2`.

## 1. Connecting the app to a DJ's account (device pairing)

No passwords in the app. The DJ approves the Mac from their signed-in admin.

1. `POST /api/autocue/v2/pair/start` (no auth, rate limited)
   body `{ "device_name": "Cullen's MacBook Pro" }` (1-80 chars)
   -> `200 { "contract_version", "device_code", "user_code", "verification_url",
   "expires_in": 600, "interval": 5 }`.
   `user_code` is 8 letters shown as `ABCD-EFGH` (no vowels or look-alike letters).
   `device_code` is a 32+ byte random secret; only its SHA-256 hash is stored.
2. The app shows the code and opens `verification_url`
   (`/admin/connect-mac?code=ABCD-EFGH`). The signed-in organization owner sees
   the device name and code and presses **Connect this Mac**
   (`POST /api/admin/autocue/pairing/approve { user_code }`), or **Cancel**.
3. `POST /api/autocue/v2/pair/poll { "device_code" }` every `interval` seconds:
   - `202 { "status": "pending" }`
   - `200 { "status": "approved", "token": "ack_...", "organization": { "id", "name" } }`
     The token is returned exactly once; a second poll returns `410`.
   - `410 { "error", "code": "expired" | "denied" | "consumed" }`
   - `429` when polled faster than `interval` (`code: "slow_down"`).
4. The token is an `admin_device_tokens` row with `kind='autocue'`,
   `organization_id` and `user_id` of the approving owner. The app stores it in the
   macOS Keychain. Owners see each connected Mac (name, when connected, last sync) on
   `/admin/connect-mac` and disconnect it there; a disconnected Mac gets `401`.
   A Mac that goes **180 days** without a call (or was never used in 180 days since it
   was connected) also gets `401` and has to be connected again.

A paste-in fallback stays: an owner can create a token in admin and paste it.

## 2. Authenticated calls

`Authorization: Bearer ack_...`. Every call re-checks that the token is not revoked
**and** that its user is still an owner of the token's organization. All reads and
writes are filtered by that organization. Errors are JSON
`{ "error": "plain words", "code": "..." }`; codes: `unauthorized` (401),
`forbidden` (403), `not_found` (404), `invalid_request` (400), `rate_limited` (429),
`unavailable` (503), `plan_changed` (409, see prep-status).

### GET /api/autocue/v2/events?days_ahead=30&include_past_days=0

Upcoming bookings for the token's organization that the DJ's own bookings list shows as
**confirmed** or **completed** (the same reading as the admin booking page), whose `event_date` (a local date in the event's `timezone`) falls
between today and today + `days_ahead` (1-120) **in that time zone**.
`include_past_days` (0-14) also returns recent past events.
Sorted by date then start time. See `fixtures/prep-sync-v2-events-response.json`.

```jsonc
{
  "contract_version": "2.1.0",
  "generated_at": "2026-12-22T20:00:00.000Z",
  "organization": { "id": "uuid", "name": "Business name" },
  "events": [ Event ]
}
```

`Event`:

| key | type | notes |
|---|---|---|
| `booking_id` | uuid | the inquiry id |
| `event_date` | `YYYY-MM-DD` | local calendar date in `timezone` |
| `timezone` | IANA | default `America/Los_Angeles` |
| `start_time` | `HH:mm` or null | local |
| `duration_hours` | number or null | |
| `event_type` | string or null | e.g. `wedding` |
| `client_first_name` | string | first name only, never full name/email/phone |
| `planner_status` | `draft`, `in_progress`, `submitted`, `confirmed`, `locked` or null | null = no planner yet |
| `plan_updated_at` | ISO or null | latest update across lists, timeline, preferences |
| `music` | `Music` | |
| `preferences` | `Preferences` or null | |
| `plan_fingerprint` | 16 lowercase hex | **2.1.** Fingerprint of what the DJ preps from: every song with its list, plus `clean_edits_only`. Reordering doesn't change it. Send it back with prep-status. |
| `last_prep` | `LastPrep` or null | **2.1.** The last prep report stored for this booking, from any of the DJ's Macs |
| `changed_since_last_prep` | bool | **2.1.** True when the plan's fingerprint differs from the one sent with the last prep report. An old report sent without a fingerprint counts as changed only when the song lists differ. False when never prepped. |
| `changes_since_last_prep` | `Changes` or null | **2.1.** What changed since the last prep; null when never prepped or the report carried no song list |

`LastPrep`: `{ "prepared_at": ISO|null, "matched_count", "missing_count",
"export_name": string|null, "device_name": string|null }`.

`Changes`: `{ "added": Change[], "removed": Change[], "moved": (Change & { "from" })[] }`,
`Change` = `{ "list", "label" }`. `list` and `from` are one of `do_not_play`, `moment`,
`timeline`, `must_play`, `maybe`. `label` is `Artist - Title` (or the title alone), worded
like the plan page's song download, which uses the same change rules. Guest requests are
never counted: they arrive on the night.

`Music`:
- `must_play`, `play_if_possible`, `do_not_play`: `Song[]` in the client's order.
- `moments`: `Moment[]`, ordered by `order` then `time`.

`Song`: `{ "id", "title", "artist", "version"?, "moment"?, "notes"?, "explicit"? }`.
`title` is non-empty. `artist` may be `""`.

`Moment` (2.1: built by the same run-of-show builder as the DJ's plan page and the song
download). In order: every big moment of the event type's planner (wedding: entrance,
first dance, parent dances, cake, last dance, ...), each joined to the timeline row of the
same kind or title for its time, cue and notes; then other moment songs the client added
(`sm-<id>`); then timeline rows with a song that match no big moment. `order` is 1..n.

| key | type | notes |
|---|---|---|
| `id` | string | stable per booking: the big moment's id, `sm-<song id>`, or the timeline row's id. Treat as opaque. |
| `kind` | string or null | `First Dance`, `Entrance`, `Parent Dances`, `Cake`, `Last Dance`, `Processional`, ... |
| `title` | string | e.g. `First dance` |
| `time` | string or null | local text as the client typed it |
| `order` | integer | |
| `song` | `Song` or null | the song the client picked for this moment |
| `song_text` | string or null | when there is no `song`: what the client typed, or the timeline row's song, unparsed |
| `cue` | `{ version?, fade?: "full" \| "fade" \| "cut", seconds? }` or null | |
| `notes` | string or null | |

`Preferences`: `{ "clean_edits_only": bool, "guest_request_policy":
"dj_discretion" | "only_from_list" | "no_requests", "genres": { "<genre>": "never" |
"some" | "lots" }, "playlist_links": [{ "url", "label"? }], "notes": string|null }`.
`playlist_links` are normalized to objects server-side.

### POST /api/autocue/v2/prep-status

```jsonc
{
  "booking_id": "uuid",
  "matched_count": 12,
  "missing": [{ "title": "...", "artist": "...", "list": "must_play" | "play_if_possible" | "moment" }],
  "do_not_play_hits": [{ "title": "...", "artist": "...", "reason": "In your library" }],
  "export_name": "2027-03-14 Sarah wedding",
  "export_targets": ["serato", "rekordbox", "m3u"],
  "prepared_at": "ISO",
  "plan_fingerprint": "489470a1b8abbd72"
}
```
`plan_fingerprint` (**2.1**, optional, 16 lowercase hex) is the one from the feed the Mac
prepped from. When it no longer matches the plan, the report is refused with
`409 { "error", "code": "plan_changed" }`: refresh, prep again, send again. When it
matches, the server keeps it with the plan's song list, so the next feed can say what
changed. A 2.0 app that sends no fingerprint is never refused, and its report carries no
song list.
-> `200 { "ok": true, "status": { ...stored row } }`. `404` when the booking is not in
the token's organization. Stored in `event_prep_status` (one row per booking).
`missing_count` is `missing.length`.

## 3. App rules
1. Refuse `contract_version` whose major is not `2`; show the error. Ignore unknown keys.
2. A non-2xx response or an invalid feed stops exports and is shown. Never treat an
   error as "no songs".
3. Write Serato crates and send prep status only when `planner_status` is
   `confirmed` or `locked`. Anything else is a preview (files can still be saved to a
   folder the DJ picks, never into `_Serato_`).
4. `event_date` is a local date. Never compare it to a UTC date.
5. Same-song rules: `fixtures/matcher-cases.json` (14 cases) on both sides.
6. (2.1) When `changed_since_last_prep` is true, show it on the gig before the DJ preps,
   with `changes_since_last_prep`, do-not-play first. On `409 plan_changed`, refresh and
   say the client changed the plan; never drop the prep silently.
7. Both sides test against the same files: `fixtures/prep-sync-v2-events-response.json`
   (the booking platform regenerates it from its mapper and fails if it drifts) and
   `fixtures/matcher-cases.json`. The Mac app keeps byte-for-byte copies.
