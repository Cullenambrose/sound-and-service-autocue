# Job result
- Branch: cursor/autocue-review-tests-e7fc
- PR: https://github.com/Cullenambrose/sound-and-service-autocue/pull/14
- Summary: (1) write guard resolves symlinks, verified backup + temp-copy-then-rename before save, default still refuses; (2) Markers2 rewrite preserves COLOR and BPMLOCK, `has_user_markers2` treats colour/lock-only tags as user data.
- Tests: `python -m unittest discover -s tests` in a /tmp venv (mutagen, numpy): 45 OK. `engine/test_rules*.py`: pass. Synthetic temp files only; no real library touched.
- Credits/usage: not shown.
- Skipped: anything needing real audio or Serato; Medium review items remain open (see REVIEW.md).
