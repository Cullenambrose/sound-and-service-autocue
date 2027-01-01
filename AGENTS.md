# Booth Buddy

Guidance for coding agents and the Codex PR reviewer.

## Review guidelines

Flag these findings when reviewing pull requests:

- **P0** — Committed secrets or tokens, including API keys, credentials, and real `.env` values.
- **P0** — Any change that modifies or deletes the user's music library files or djay Pro data. Library reads and exports must stay read-only or write copies; never mutate originals or native djay Pro data.
- **P0** — Tests that make network calls to production planner endpoints. Tests must use fixtures, mocks, or local servers.
- **P1** — Guest-facing screens that require login. Guest flows must remain usable without signing in.
