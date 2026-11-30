const fs = require('fs'), path = require('path');
const S = process.argv[2];
const raw = fs.readFileSync(S + '/sigs.json', 'utf8'); const sigs = JSON.parse(raw.slice(raw.indexOf('{'))).rows;
const byName = {}; for (const r of sigs) (byName[r.name] ||= []).push(r);
function walk(d, out = []) { for (const f of fs.readdirSync(d)) { const p = path.join(d, f); if (fs.statSync(p).isDirectory()) walk(p, out); else if (/\.(ts|tsx)$/.test(f) && !/\.test\./.test(f)) out.push(p); } return out; }
const files = walk('apps/admin/src'); const problems = []; let calls = 0;
for (const f of files) {
  const s = fs.readFileSync(f, 'utf8');
  const re = /\.rpc\(\s*'([a-z_0-9]+)'\s*(?:,\s*(\{[^}]*\}|[a-zA-Z_.]+))?/g; let m;
  while ((m = re.exec(s))) {
    calls++; const name = m[1]; const sig = byName[name];
    const line = s.slice(0, m.index).split('\n').length;
    if (!sig) { problems.push(`${f}:${line} rpc '${name}' does NOT exist in the database`); continue; }
    if (sig.every((x) => !x.auth_exec)) problems.push(`${f}:${line} rpc '${name}' is not executable by signed-in users`);
    if (m[2] && m[2].startsWith('{')) {
      const keys = [...m[2].matchAll(/\b(p_[a-z_0-9]+)\s*[:,}]/g)].map((x) => x[1]);
      const ok = sig.some((x) => keys.every((k) => x.args.includes(k + ' ')));
      if (!ok) problems.push(`${f}:${line} rpc '${name}' called with ${keys.join(',')} but signatures are: ${sig.map((x) => x.args).join(' | ')}`);
      // required args missing?
      for (const x of sig) {
        const required = x.args.split(',').map((a) => a.trim()).filter((a) => a && !/ DEFAULT /.test(a)).map((a) => a.split(' ')[0]);
        if (keys.length && sig.length === 1 && required.some((r) => !keys.includes(r))) problems.push(`${f}:${line} rpc '${name}' is missing required argument(s): ${required.filter((r) => !keys.includes(r)).join(',')}`);
      }
    }
  }
}
const adminFns = sigs.filter((r) => /^admin_/.test(r.name));
console.log(`admin calls scanned: ${calls}; admin_* functions in DB: ${new Set(adminFns.map((r) => r.name)).size}`);
const used = new Set(); for (const f of files) for (const m of fs.readFileSync(f, 'utf8').matchAll(/\.rpc\(\s*'([a-z_0-9]+)'/g)) used.add(m[1]);
console.log('admin_* functions the portal never calls:', [...new Set(adminFns.map((r) => r.name))].filter((n) => !used.has(n)).join(', ') || 'none');
console.log('admin_* functions anon CAN execute (should be none):', adminFns.filter((r) => r.anon_exec).map((r) => r.name).join(', ') || 'none');
console.log(problems.length ? 'PROBLEMS:\n' + problems.join('\n') : 'no signature problems');
