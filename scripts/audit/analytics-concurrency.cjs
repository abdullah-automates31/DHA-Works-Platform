// Several fake admins using the portal at once, through the real API (PostgREST) of the TEST project only.
// Needs the load seed (analytics-load-seed.sql) and the fake admin (supabase/dev/seed_local_admin.sql) on TEST.
//   node scripts/audit/analytics-concurrency.cjs            each simulated admin opens 9 pages twice, no pause (1, 5, 10, 20 at once)
//   node scripts/audit/analytics-concurrency.cjs --pause    one round with a 3 to 8 s pause between pages (10 and 20 at once)
// Results of 10 and 11 Dec 2026: docs/ANALYTICS.md section 10a.
const PAUSE = process.argv.includes('--pause');
const { execSync } = require('child_process');
const fs = require('fs'); const os = require('os'); const path = require('path');
const TESTDIR = 'C:/Users/Abdullah Ali/dha-works-testdb';
const ref = fs.readFileSync(TESTDIR + '/supabase/.temp/project-ref', 'utf8').trim();
if (ref !== 'bqjzzjhwcxvomcabpyfm') throw new Error('refusing: not the TEST project ' + ref);
const keysOut = execSync('npx supabase projects api-keys --project-ref ' + ref + ' -o json', { cwd: TESTDIR, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
const keys = JSON.parse(keysOut.slice(keysOut.indexOf('[')));
const ANON = keys.find((k) => k.name === 'anon').api_key;
const URL = 'https://' + ref + '.supabase.co';
const sql = (q) => { const f = path.join(os.tmpdir(), 'perf-' + process.pid + '.sql'); fs.writeFileSync(f, q); const o = execSync('npx supabase db query --linked --output-format json -f "' + f + '"', { cwd: TESTDIR, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }); fs.rmSync(f); return o; };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function call(p, token, body) {
  const t0 = performance.now();
  const r = await fetch(URL + p, { method: 'POST', headers: { apikey: ANON, authorization: 'Bearer ' + token, 'content-type': 'application/json' }, body: JSON.stringify(body || {}) });
  const t = await r.text();
  return { ms: performance.now() - t0, status: r.status, text: t };
}

const PAGES = [
  ['dashboard 30d', 'admin_dashboard', { p_range: '30d' }],
  ['jobs list', 'admin_jobs_list', {}],
  ['workers list', 'admin_users_list', { p_role: 'worker' }],
  ['dues list', 'admin_dues_list', {}],
  ['reports list', 'admin_reports_list', {}],
  ['analytics overview 30d', 'admin_analytics', { p_section: 'overview', p_range: '30d' }],
  ['analytics jobs 6m', 'admin_analytics', { p_section: 'jobs', p_range: '6m' }],
  ['analytics money 12m', 'admin_analytics', { p_section: 'money', p_range: '12m' }],
  ['job page', 'admin_job_detail', null],
];

(async () => {
  const STAFF = 10;
  const tokens = [];
  for (let i = 0; i < STAFF; i++) {
    const r = await call('/auth/v1/token?grant_type=password', ANON, { email: 'admin@dha-local.test', password: 'LocalAdmin#2026' });
    if (r.status !== 200) throw new Error('sign-in failed ' + r.status + ' ' + r.text.slice(0, 200));
    tokens.push(JSON.parse(r.text).access_token);
    await sleep(300);
  }
  const sessions = tokens.map((t) => JSON.parse(Buffer.from(t.split('.')[1], 'base64url').toString()).session_id);
  sql('insert into public.admin_verified_sessions (session_id, user_id, verified_at) select s::uuid, \'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaa1\', now() from unnest(array[' + sessions.map((s) => "'" + s + "'").join(',') + ']) s on conflict do nothing;');
  const jobs = JSON.parse(sql("select json_agg(id) j from (select id from public.jobs order by random() limit 50) x;").replace(/^[^{[]*/, '')).rows[0].j;
  console.log('signed in', STAFF, 'admin sessions; verified');

  for (const level of (PAUSE ? [10, 20] : [1, 5, 10, 20])) {
    const results = {}; let errors = 0; let errSample = '';
    const t0 = performance.now();
    const ROUNDS = PAUSE ? 1 : 2; // each simulated staff member opens every page twice
    await Promise.all(Array.from({ length: level }, async (_, u) => {
      const token = tokens[u % STAFF];
      for (let r = 0; r < ROUNDS; r++) {
        for (const [name, fn, args] of PAGES) {
          const body = args || { p_job: jobs[(u * 7 + r) % jobs.length] };
          const res = await call('/rest/v1/rpc/' + fn, token, body);
          if (res.status !== 200) { errors++; errSample = name + ' ' + res.status + ' ' + res.text.slice(0, 120); }
          (results[name] ||= []).push(res.ms); if (PAUSE) await sleep(3000 + Math.random() * 5000);
        }
      }
    }));
    const wall = (performance.now() - t0) / 1000;
    const all = Object.values(results).flat().sort((a, b) => a - b);
    const pct = (a, p) => Math.round(a[Math.min(a.length - 1, Math.floor(p * a.length))]);
    console.log(`\n=== ${level} staff at once: ${all.length} calls in ${wall.toFixed(1)} s, errors ${errors}${errSample ? ' (' + errSample + ')' : ''}; all calls p50 ${pct(all, 0.5)} ms, p95 ${pct(all, 0.95)} ms, max ${Math.round(all[all.length - 1])} ms`);
    for (const [name, v] of Object.entries(results)) { v.sort((a, b) => a - b); console.log(`  ${name.padEnd(24)} p50 ${String(pct(v, 0.5)).padStart(5)}  p95 ${String(pct(v, 0.95)).padStart(5)}  max ${String(Math.round(v[v.length - 1])).padStart(5)} ms`); }
  }
})().catch((e) => { console.error(e); process.exit(1); });
