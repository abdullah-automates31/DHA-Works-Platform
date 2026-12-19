// Shared by the attack drills when they run with --hosted: the address and keys of the separate hosted TEST project, and
// SQL access through the Supabase CLI (no Docker). The test project holds fake data only and is linked in its own folder
// (TESTDB_DIR, default C:/Users/Abdullah Ali/dha-works-testdb), never in this repo, so DEV is never touched. Keys are read
// in memory with `supabase projects api-keys` and are never printed.
const { execSync } = require('child_process');
const fs = require('fs');
const os = require('os');
const path = require('path');

const DEV_REF = 'xiozwoocisesgmegewww';
const ABANDONED_REF = 'qfxpluotmrxmxqseelnh';

function refOf(dir) {
  try { return fs.readFileSync(path.join(dir, 'supabase', '.temp', 'project-ref'), 'utf8').trim(); } catch { return ''; }
}

/**
 * Finds the JSON answer in the CLI's output. The CLI can print notices before and after it (and braces inside those), so taking everything
 * from the first "{" to the last "}" sometimes broke ("Unexpected non-whitespace character after JSON", found by an audit on 19 Dec 2026).
 * This walks each opening bracket, finds its matching close (strings and escapes respected) and returns the first piece that parses
 * and looks like a CLI answer (boundary, rows, message, error, or an array). Returns null when there is none.
 */
function extractJson(out) {
  for (let i = 0; i < out.length; i++) {
    const open = out[i];
    if (open !== '{' && open !== '[') continue;
    const close = open === '{' ? '}' : ']';
    let depth = 0, inStr = false, esc = false, end = -1;
    for (let k = i; k < out.length; k++) {
      const c = out[k];
      if (inStr) { if (esc) esc = false; else if (c === '\\') esc = true; else if (c === '"') inStr = false; continue; }
      if (c === '"') { inStr = true; continue; }
      if (c === open) depth++;
      else if (c === close && --depth === 0) { end = k; break; }
    }
    if (end > i) {
      try {
        const j = JSON.parse(out.slice(i, end + 1));
        if (j && (Array.isArray(j) || j.boundary || j.rows || j.message || j.error)) return j;
      } catch { /* not the answer: try the next opening bracket */ }
    }
  }
  return null;
}

function hostedContext() {
  const dir = process.env.TESTDB_DIR || 'C:/Users/Abdullah Ali/dha-works-testdb';
  const ref = refOf(dir);
  const repoRef = refOf(path.resolve(__dirname, '..', '..'));
  if (!ref) throw new Error(`refusing: ${dir} is not linked to a project`);
  if (ref === DEV_REF || ref === ABANDONED_REF || ref === repoRef) throw new Error(`refusing: ${dir} is linked to ${ref}, which is not a separate test project`);

  const keysOut = execSync(`npx supabase projects api-keys --project-ref ${ref} -o json`, { cwd: dir, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
  const keys = JSON.parse(keysOut.slice(keysOut.indexOf('[')));
  const keyOf = (name) => { const k = keys.find((x) => x.name === name); return k && (k.api_key || k.key); };
  const anon = keyOf('anon');
  const service = keyOf('service_role');
  if (!anon || !service) throw new Error('could not read the test project keys');

  /** Runs SQL on the test project; returns the rows of the LAST statement. Network hiccups are retried. */
  function rows(q) {
    const file = path.join(os.tmpdir(), `dha-hosted-${process.pid}-${Math.random().toString(36).slice(2)}.sql`);
    fs.writeFileSync(file, q);
    let out = '';
    for (let attempt = 1; attempt <= 4; attempt++) {
      try { out = execSync(`npx supabase db query --linked --output-format json -f "${file}"`, { cwd: dir, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }); } catch (e) { out = String(e.stdout || '') + String(e.stderr || ''); }
      if (!/TransportError|Transport error|ECONNRESET|ETIMEDOUT|fetch failed/i.test(out)) break;
    }
    fs.rmSync(file, { force: true });
let j = extractJson(out);
if (!j) throw new Error('no JSON from the CLI: ' + out.slice(0, 300));
if (Array.isArray(j)) j = { rows: j };
if (j.error) throw new Error(String(j.error.message || j.error).slice(0, 300));
return j.rows || [];
  }
  /** The first value of the first row as text ('' when there is none): the same shape psql -tA gave. */
  function scalar(q) {
    const r = rows(q);
    if (!r.length) return '';
    const v = Object.values(r[0])[0];
    if (typeof v === 'boolean') return v ? 't' : 'f'; // psql prints booleans as t / f and the drills compare against that
    return v === null || v === undefined ? '' : String(v);
  }
  return { ref, url: `https://${ref}.supabase.co`, anon, service, rows, scalar };
}

module.exports = { hostedContext, extractJson };
