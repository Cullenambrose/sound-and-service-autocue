# Trying Booth Buddy without a real site or music library

- `stand-in-site.mjs`: a pretend booking site on `http://localhost:4010` that speaks prep sync 2.1 with the
  example feed in `../contracts/fixtures` (two made-up gigs). Pairing, the feed, prep reports and
  `409 plan_changed` work; everything is in memory. `curl -X POST localhost:4010/_client-changes-plan` makes the
  client put a song on do not play.
- `make-test-folder.sh`: makes "Booth Buddy test music" on the Desktop with 8 empty files named like songs on the
  example gig. Booth Buddy reads the names only.

Use them with Library > A folder and Save a File. Don't press Send to Serato or pick Serato or rekordbox for a try:
those read or write your real library.
