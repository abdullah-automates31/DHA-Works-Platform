// Compares the STRUCTURE of a hosted project with the rules of this repository, and two projects with each other. Metadata only: it reads the
// Postgres catalogue in a read-only transaction, never a row of app data, and it changes nothing.
//
//   node scripts/audit/check-db-parity.cjs --test --save test.json          check TEST, keep its snapshot
//   node scripts/audit/check-db-parity.cjs --dev --against test.json        check DEV and list every difference from TEST (owner's OK first)
//
// The rules (they fail the run): every public view has an explicit security_invoker=false; quotes hides only dha_fee from authenticated; anon
// has no table, column or callable function except check_staff_invite; no app role can enter the private schema; every admin_* function is security definer with a search_path; every dw-* job is
// on; every migration file is applied and nothing else is. The comparison also covers functions, policies, triggers, columns and grants.
// Exit code: 0 fine, 1 findings, 2 could not check.
const { execFileSync } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

const REPO = path.resolve(__dirname, '..', '..');
const TESTDB = process.env.TESTDB_DIR || 'C:/Users/Abdullah Ali/dha-works-testdb';
const REFS = { test: 'bqjzzjhwcxvomcabpyfm', dev: 'xiozwoocisesgmegewww' };
const args = process.argv.slice(2);
const value = (flag) => (args.includes(flag) ? args[args.indexOf(flag) + 1] : null);

const SQL = `
begin transaction read only;
select jsonb_build_object(
  'views', (select jsonb_object_agg(c.relname, coalesce((select option_value from pg_options_to_table(c.reloptions) where option_name = 'security_invoker'), 'not set'))
              from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('v', 'm')),
  'view_text', (select jsonb_object_agg(c.relname, md5(pg_get_viewdef(c.oid))) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('v', 'm')),
  'quotes_hidden', (select jsonb_agg(attname order by attname) from pg_attribute where attrelid = 'public.quotes'::regclass and attnum > 0 and not attisdropped
                      and not has_column_privilege('authenticated', 'public.quotes', attname, 'SELECT')),
  'anon_tables', (select coalesce(jsonb_agg(c.relname order by c.relname), '[]') from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'v', 'm', 'p', 'f')
                    and (has_table_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, DELETE') or has_any_column_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE'))),
  'open_sequences', (select coalesce(jsonb_agg(r || ' can use sequence ' || c.relname order by r, c.relname), '[]') from unnest(array['anon', 'authenticated', 'service_role']) r, pg_class c
     where c.relnamespace = 'public'::regnamespace and c.relkind = 'S' and not (r = 'authenticated' and c.relname = 'categories_id_seq') and has_sequence_privilege(r, c.oid::regclass::text, 'USAGE, SELECT, UPDATE')),
  'private_open_to', (select coalesce(jsonb_agg(r order by r), '[]') from unnest(array['anon', 'authenticated', 'service_role']) r where has_schema_privilege(r, 'private', 'usage')),
  'functions', (select jsonb_object_agg(p.oid::regprocedure::text, jsonb_build_object('body', md5(replace(p.prosrc, chr(13), '')), 'definer', p.prosecdef, 'config', p.proconfig, 'trigger', p.prorettype = 'trigger'::regtype,
                    'anon', has_function_privilege('anon', p.oid, 'execute'), 'authenticated', has_function_privilege('authenticated', p.oid, 'execute'),
                    'service_role', has_function_privilege('service_role', p.oid, 'execute')))
                  from pg_proc p where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace)
                   and not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')),
  'columns', (select jsonb_object_agg(k, v) from (select c.relname || '.' || a.attname as k, format_type(a.atttypid, a.atttypmod) || case when a.attnotnull then ' not null' else '' end
                    || ' ' || coalesce((select string_agg(r || ':' || p, ',' order by r, p) from unnest(array['authenticated', 'service_role']) r, unnest(array['SELECT', 'INSERT', 'UPDATE']) p
                                         where has_column_privilege(r, c.oid, a.attnum, p)), '') as v
                from pg_class c join pg_attribute a on a.attrelid = c.oid where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'v', 'm', 'p') and a.attnum > 0 and not a.attisdropped) t),
  'rls', (select jsonb_object_agg(c.relname, c.relrowsecurity) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p')),
  'policies', (select jsonb_object_agg(schemaname || '.' || tablename || ' ' || policyname, md5(concat_ws('|', permissive, roles::text, cmd, qual, with_check)))
                 from pg_policies where schemaname in ('public', 'storage')),
  'triggers', (select jsonb_object_agg(tgrelid::regclass || ' ' || tgname, md5(pg_get_triggerdef(oid)) || tgenabled::text) from pg_trigger
                where not tgisinternal and tgrelid in (select oid from pg_class where relnamespace = 'public'::regnamespace)),
  'cron', (select jsonb_object_agg(jobname, schedule || ' | ' || md5(replace(command, chr(13), '')) || case when active then '' else ' | OFF' end) from cron.job where jobname like 'dw-%'),
  'migrations', (select jsonb_agg(version order by version) from supabase_migrations.schema_migrations)
) as snapshot;
`;

function read(target) {
  const dir = target === 'dev' ? REPO : TESTDB;
  const ref = fs.readFileSync(path.join(dir, 'supabase', '.temp', 'project-ref'), 'utf8').trim();
  if (ref !== REFS[target]) throw new Error(`refusing: ${dir} is linked to ${ref}, not to ${target.toUpperCase()}`);
  const file = path.join(os.tmpdir(), `dha-parity-${process.pid}.sql`);
  fs.writeFileSync(file, SQL);
  try {
    const win = process.platform === 'win32';
    const out = execFileSync(win ? 'npx.cmd' : 'npx', ['supabase', 'db', 'query', '--linked', '--output-format', 'json', '-f', file],
      { cwd: dir, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], shell: win, timeout: 90000, maxBuffer: 64 * 1024 * 1024 });
    const at = out.search(/[[{]/);
    const j = JSON.parse(out.slice(at, Math.max(out.lastIndexOf('}'), out.lastIndexOf(']')) + 1));
    const snapshot = (Array.isArray(j) ? j : j.rows || [])[0]?.snapshot;
    if (!snapshot) throw new Error('no snapshot in the answer: ' + out.slice(0, 300));
    return typeof snapshot === 'string' ? JSON.parse(snapshot) : snapshot;
  } finally {
    fs.rmSync(file, { force: true });
  }
}

/** The rules every project must meet. Pure: tested in scripts/db-parity.test.mjs. */
function findings(s, files) {
  const out = [];
  for (const [v, setting] of Object.entries(s.views || {})) if (setting !== 'false') out.push(`view ${v}: security_invoker is ${setting}, expected false`);
  if (JSON.stringify(s.quotes_hidden) !== '["dha_fee"]') out.push(`quotes: columns hidden from authenticated are ${JSON.stringify(s.quotes_hidden)}, expected only dha_fee`);
  for (const t of s.anon_tables || []) out.push(`anon can reach table or view ${t}`);
  for (const [name, f] of Object.entries(s.functions || {})) {
    // private helpers are closed by the schema (private_open_to below); a trigger function cannot be called.
    if (f.anon && !f.trigger && !name.startsWith('private.') && name !== 'check_staff_invite(text,text)') out.push(`anon can run ${name}`);
    if (name.startsWith('admin_') && (!f.definer || !(f.config || []).some((c) => c.startsWith('search_path=')))) out.push(`${name}: not security definer with a fixed search_path`);
  }
  out.push(...(s.open_sequences || [])); // 0138
  for (const r of s.private_open_to || []) out.push(`${r} can enter the private schema`);
  for (const [t, on] of Object.entries(s.rls || {})) if (!on) out.push(`table ${t}: row level security is off`);
  if (Object.keys(s.cron || {}).length === 0) out.push('no dw- job is scheduled');
  for (const [j, d] of Object.entries(s.cron || {})) if (d.endsWith('| OFF')) out.push(`job ${j} is switched off`);
  const applied = new Set(s.migrations || []);
  for (const f of files) if (!applied.has(f)) out.push(`migration ${f} is not applied`);
  for (const m of applied) if (!files.includes(m)) out.push(`migration ${m} is applied but has no file here`);
  return out;
}

/** Every difference between two snapshots, one line each. */
function differences(a, b, an = 'A', bn = 'B') {
  const out = [];
  for (const part of new Set([...Object.keys(a), ...Object.keys(b)])) {
    const asMap = (v) => (Array.isArray(v) ? Object.fromEntries(v.map((x) => [x, true])) : v || {});
    const [x, y] = [asMap(a[part]), asMap(b[part])];
    for (const k of new Set([...Object.keys(x), ...Object.keys(y)])) {
      if (!(k in x)) out.push(`${part}: ${k} only in ${bn}`);
      else if (!(k in y)) out.push(`${part}: ${k} only in ${an}`);
      else if (JSON.stringify(x[k]) !== JSON.stringify(y[k])) out.push(`${part}: ${k} differs`);
    }
  }
  return out.sort();
}

module.exports = { findings, differences };

if (require.main === module) {
  try {
    const target = args.includes('--dev') ? 'dev' : args.includes('--test') ? 'test' : null;
    if (!target) throw new Error('usage: node scripts/audit/check-db-parity.cjs --test|--dev [--save file.json] [--against file.json]');
    const s = read(target);
    const files = fs.readdirSync(path.join(REPO, 'supabase', 'migrations')).filter((f) => f.endsWith('.sql')).map((f) => f.split('_')[0]).sort();
    console.log(`${target.toUpperCase()}: ${Object.keys(s.views).length} views, ${Object.keys(s.functions).length} functions, ${Object.keys(s.columns).length} columns, ${Object.keys(s.policies).length} policies, ${Object.keys(s.cron || {}).length} dw- jobs, ${s.migrations.length} migrations`);
    if (value('--save')) fs.writeFileSync(value('--save'), JSON.stringify(s));
    const bad = findings(s, files);
    console.log(bad.length ? `\n${bad.length} finding(s):\n  ${bad.join('\n  ')}` : 'rules: all met');
    let diff = [];
    if (value('--against')) {
      diff = differences(JSON.parse(fs.readFileSync(value('--against'), 'utf8')), s, 'the saved snapshot', target.toUpperCase());
      console.log(diff.length ? `\n${diff.length} difference(s) from the saved snapshot:\n  ${diff.join('\n  ')}` : 'comparison: identical');
    }
    process.exit(bad.length || diff.length ? 1 : 0);
  } catch (e) {
    console.error(String(e.stderr || e.message || e).slice(0, 800));
    process.exit(2);
  }
}
