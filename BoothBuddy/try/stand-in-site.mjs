// A stand-in booking site for one try of Booth Buddy on a Mac. It speaks prep sync 2.1 with the
// booking platform's own example feed (../contracts/fixtures/prep-sync-v2-events-response.json, two
// made-up gigs), so no real site, account, database or client data is involved. Node 20+, no packages.
//
//   node try/stand-in-site.mjs          (from BoothBuddy) then use http://localhost:4010 as the site address
//   curl -X POST localhost:4010/_client-changes-plan    the client puts a song on do not play
//
// Everything lives in memory and is gone when you press Ctrl-C.
import { createServer } from 'node:http';
import { randomBytes } from 'node:crypto';
import { readFileSync } from 'node:fs';

const PORT = Number(process.env.PORT ?? 4010);
const SITE = `http://localhost:${PORT}`;
const feed = JSON.parse(readFileSync(new URL('../contracts/fixtures/prep-sync-v2-events-response.json', import.meta.url), 'utf8'));
const pairings = new Map(); // device_code -> { userCode, approved, issued, deviceName }
const tokens = new Set();
const reports = new Map(); // booking_id -> { report, fingerprint }
const state = new Map(feed.events.map((e) => [e.booking_id, { fingerprint: e.plan_fingerprint, changes: null, doNotPlayExtra: [] }]));

const send = (res, status, body, type = 'application/json') => {
  res.writeHead(status, { 'content-type': type, 'cache-control': 'no-store' });
  res.end(type === 'application/json' ? JSON.stringify(body) : body);
};
const fail = (res, status, code, error) => send(res, status, { error, code });
const readJson = (req) => new Promise((resolve) => {
  let raw = ''; req.on('data', (c) => { raw += c; if (raw.length > 1e6) req.destroy(); });
  req.on('end', () => { try { resolve(JSON.parse(raw || '{}')); } catch { resolve(null); } });
});
const authorized = (req) => {
  const m = /^Bearer (ack_[A-Za-z0-9_-]+)$/.exec(req.headers.authorization ?? '');
  return !!m && tokens.has(m[1]);
};
const userCode = () => Array.from(randomBytes(8), (b) => 'BCDFGHJKMNPQRSTVWXZ'[b % 19]).join('');

function eventsNow() {
  return feed.events.map((e) => {
    const s = state.get(e.booking_id);
    const last = reports.get(e.booking_id);
    const changed = !!last && last.fingerprint !== s.fingerprint;
    return {
      ...e,
      music: { ...e.music, do_not_play: [...e.music.do_not_play, ...s.doNotPlayExtra] },
      plan_fingerprint: s.fingerprint,
      last_prep: last ? {
        prepared_at: last.report.prepared_at ?? null,
        matched_count: last.report.matched_count,
        missing_count: (last.report.missing ?? []).length,
        export_name: last.report.export_name ?? null,
        device_name: last.deviceName,
      } : null,
      changed_since_last_prep: changed,
      changes_since_last_prep: last ? (changed ? s.changes : { added: [], removed: [], moved: [] }) : null,
    };
  });
}

createServer(async (req, res) => {
  const url = new URL(req.url, SITE);
  const route = `${req.method} ${url.pathname}`;
  console.log(new Date().toLocaleTimeString(), route);
  if (route === 'POST /api/autocue/v2/pair/start') {
    const body = await readJson(req);
    const deviceCode = randomBytes(32).toString('base64url');
    const code = userCode();
    pairings.set(deviceCode, { userCode: code, approved: false, issued: false, deviceName: String(body?.device_name ?? 'Mac').slice(0, 80) });
    return send(res, 200, { contract_version: feed.contract_version, device_code: deviceCode, user_code: `${code.slice(0, 4)}-${code.slice(4)}`,
      verification_url: `${SITE}/admin/connect-mac?code=${code.slice(0, 4)}-${code.slice(4)}`, expires_in: 600, interval: 2 });
  }
  if (route === 'GET /admin/connect-mac') {
    const code = String(url.searchParams.get('code') ?? '').replace(/[^A-Z]/gi, '').toUpperCase();
    const pairing = [...pairings.values()].find((p) => p.userCode === code);
    return send(res, 200, `<!doctype html><meta name=viewport content="width=device-width"><title>Connect a Mac (stand-in)</title>
<body style="font:16px system-ui;max-width:36rem;margin:3rem auto"><p>STAND-IN SITE, NOT THE REAL ONE</p><h1>Connect a Mac</h1>
${pairing ? `<p>${pairing.deviceName.replace(/[<&]/g, '')} is asking to connect with code <b>${code.slice(0, 4)}-${code.slice(4)}</b>.</p>
<form method=post action="/admin/connect-mac/approve"><input type=hidden name=code value="${code}"><button style="font-size:18px;padding:.6rem 1.2rem">Connect this Mac</button></form>`
    : '<p>No Mac is waiting with that code. Press Connect in Booth Buddy again.</p>'}</body>`, 'text/html; charset=utf-8');
  }
  if (route === 'POST /admin/connect-mac/approve') {
    let raw = ''; for await (const c of req) raw += c;
    const code = new URLSearchParams(raw).get('code');
    const pairing = [...pairings.values()].find((p) => p.userCode === code);
    if (pairing) pairing.approved = true;
    return send(res, 200, `<!doctype html><body style="font:16px system-ui;max-width:36rem;margin:3rem auto"><h1>${pairing ? 'Mac connected' : 'Code not found'}</h1><p>Go back to Booth Buddy.</p></body>`, 'text/html; charset=utf-8');
  }
  if (route === 'POST /api/autocue/v2/pair/poll') {
    const body = await readJson(req);
    const pairing = pairings.get(body?.device_code);
    if (!pairing) return fail(res, 410, 'expired', 'This connection code expired.');
    if (pairing.issued) return fail(res, 410, 'consumed', 'This connection code was already used.');
    if (!pairing.approved) return send(res, 202, { status: 'pending' });
    pairing.issued = true;
    const token = `ack_${randomBytes(24).toString('base64url')}`;
    tokens.add(token);
    tokens.deviceName = pairing.deviceName;
    return send(res, 200, { status: 'approved', token, organization: feed.organization });
  }
  if (route === 'GET /api/autocue/v2/events') {
    if (!authorized(req)) return fail(res, 401, 'unauthorized', 'This Mac is not connected.');
    return send(res, 200, { ...feed, generated_at: new Date().toISOString(), events: eventsNow() });
  }
  if (route === 'POST /api/autocue/v2/prep-status') {
    if (!authorized(req)) return fail(res, 401, 'unauthorized', 'This Mac is not connected.');
    const body = await readJson(req);
    const s = body && state.get(body.booking_id);
    if (!s) return fail(res, 404, 'not_found', 'That booking is not in this business.');
    if (body.plan_fingerprint && body.plan_fingerprint !== s.fingerprint) {
      console.log('  -> 409 plan_changed (the Mac prepped an older plan)');
      return fail(res, 409, 'plan_changed', 'The client changed the plan since this refresh. Refresh and prep again.');
    }
    reports.set(body.booking_id, { report: body, fingerprint: body.plan_fingerprint ?? s.fingerprint, deviceName: tokens.deviceName ?? null });
    s.changes = null;
    console.log(`  -> kept: ${body.matched_count} found, ${(body.missing ?? []).length} to get, ${(body.do_not_play_hits ?? []).length} do-not-play in library`);
    return send(res, 200, { ok: true, status: { booking_id: body.booking_id } });
  }
  if (route === 'POST /_client-changes-plan') {
    const first = feed.events[0];
    const s = state.get(first.booking_id);
    s.doNotPlayExtra = [{ id: 'try-dnp', title: 'Macarena', artist: 'Los Del Rio' }];
    s.fingerprint = 'f00dfeedf00dfeed';
    s.changes = { added: [{ list: 'do_not_play', label: 'Los Del Rio - Macarena' }], removed: [], moved: [] };
    console.log(`  -> ${first.client_first_name} put Macarena on do not play`);
    return send(res, 200, { ok: true });
  }
  fail(res, 404, 'not_found', 'Not on the stand-in site.');
}).listen(PORT, '127.0.0.1', () => console.log(`Stand-in booking site on ${SITE}. Use that address in Booth Buddy. Ctrl-C stops it.`));
