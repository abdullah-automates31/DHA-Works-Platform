// Anonymous-attacker probe: what can someone with ONLY the public anon key see through the API of a hosted project?
//
//   node scripts/audit/anon-probe.cjs apps/worker/.env
//
// The file must hold EXPO_PUBLIC_SUPABASE_URL and EXPO_PUBLIC_SUPABASE_ANON_KEY (or NEXT_PUBLIC_SUPABASE_URL and
// NEXT_PUBLIC_SUPABASE_ANON_KEY, as in apps/admin/.env.local). A byte-order mark at the start of the file is fine.
// Read-only: it lists the API schema, reads one row per table or view, lists storage buckets, and calls three admin
// functions with a bogus argument (they refuse before doing anything). It never prints a key.
//
// Expected result on a healthy project (5 Dec 2026, hosted DEV): 0 tables, 0 functions visible to anon, no table returns a
// row, every bucket listing is empty, the admin functions answer 404 (not visible to anon). Anything else is a finding.
// Part of the 5 Dec 2026 security audit, docs/SECURITY.md section 22.
const fs = require('fs');

const file = process.argv[2];
if (!file) {
  console.log('usage: node scripts/audit/anon-probe.cjs <env file>');
  process.exit(2);
}
const env = Object.fromEntries(
  fs.readFileSync(file, 'utf8').replace(/^﻿/, '').split(/\r?\n/)
    .filter((l) => /^[A-Z_]+=/.test(l))
    .map((l) => {
      const i = l.indexOf('=');
      return [l.slice(0, i), l.slice(i + 1).trim().replace(/^["']|["']$/g, '')];
    }),
);
const URL_ = env.EXPO_PUBLIC_SUPABASE_URL || env.NEXT_PUBLIC_SUPABASE_URL;
const KEY = env.EXPO_PUBLIC_SUPABASE_ANON_KEY || env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
if (!URL_ || !KEY) {
  console.log('the env file has no Supabase URL and anon key');
  process.exit(2);
}
const H = { apikey: KEY, Authorization: 'Bearer ' + KEY };

(async () => {
  let findings = 0;
  const spec = await (await fetch(URL_ + '/rest/v1/', { headers: H })).json();
  const paths = Object.keys(spec.paths || {});
  const tables = paths.filter((p) => !p.startsWith('/rpc/') && p !== '/');
  const rpcs = paths.filter((p) => p.startsWith('/rpc/')).map((p) => p.slice(5));
  console.log(`anon can see in the API schema: ${tables.length} tables or views, ${rpcs.length} functions`);
  if (tables.length || rpcs.length) {
    findings++;
    console.log('  FINDING: visible to anon ->', [...tables, ...rpcs.map((r) => 'rpc/' + r)].join(', '));
  }
  for (const t of tables) {
    const r = await fetch(`${URL_}/rest/v1${t}?select=*&limit=1`, { headers: H });
    const rows = r.status === 200 ? (await r.json()).length : 0;
    if (rows > 0) {
      findings++;
      console.log(`  FINDING: ${t} returns rows to anon`);
    }
  }
  const b = await fetch(URL_ + '/storage/v1/bucket', { headers: H });
  const bucketsText = await b.text();
  console.log('storage bucket list as anon:', b.status, bucketsText.slice(0, 80));
  if (b.status === 200 && bucketsText.trim() !== '[]') findings++;
  for (const bucket of ['identity', 'job-media', 'worker-media', 'report-media', 'dues-proof']) {
    const r = await fetch(`${URL_}/storage/v1/object/list/${bucket}`, {
      method: 'POST',
      headers: { ...H, 'Content-Type': 'application/json' },
      body: JSON.stringify({ prefix: '', limit: 1 }),
    });
    const body = await r.text();
    const open = r.status === 200 && body.trim() !== '[]';
    if (open) findings++;
    console.log(`list ${bucket.padEnd(13)} ${r.status} ${open ? 'FINDING: files listed' : 'empty or refused'}`);
  }
  for (const fn of ['admin_dashboard', 'admin_jobs_list', 'is_admin']) {
    const r = await fetch(`${URL_}/rest/v1/rpc/${fn}`, {
      method: 'POST',
      headers: { ...H, 'Content-Type': 'application/json' },
      body: '{"p_bogus":1}',
    });
    const ok = r.status === 404 || r.status === 401 || r.status === 403;
    if (!ok) findings++;
    console.log(`rpc ${fn.padEnd(16)} ${r.status} ${ok ? 'not available to anon' : 'FINDING: answered'}`);
  }
  console.log(findings === 0 ? '\nNo findings: an anonymous caller sees nothing.' : `\n${findings} finding(s).`);
  process.exit(findings === 0 ? 0 : 1);
})().catch((e) => {
  console.log('probe failed:', e.message);
  process.exit(2);
});
