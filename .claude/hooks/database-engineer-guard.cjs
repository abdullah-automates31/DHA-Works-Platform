// Guard of the database-engineer agent (.claude/agents/database-engineer.md). It runs before each of that agent's tool calls and nobody else's.
//   deny = the agent must never do this; ask = the owner is asked first; no answer = the normal permission rules decide.
// It is a guard rail, not a sandbox: it reads the command text and cannot see what a script file does once it runs.
// Tests: scripts/database-engineer-guard.test.mjs (npm run safety:test). A crash here blocks the call (onFailure: block, exit code 2).
'use strict';
const fs = require('fs');
const path = require('path');
const { execFileSync } = require('child_process');

const DEV = 'xiozwoocisesgmegewww';
const TEST = 'bqjzzjhwcxvomcabpyfm';
const deny = (reason) => ({ decision: 'deny', reason });
const ask = (reason) => ({ decision: 'ask', reason });

// ---------------------------------------------------------------- paths
const toWindows = (p) => String(p).replace(/^\/([a-zA-Z])(?=\/|$)/, (_, d) => `${d.toUpperCase()}:`).replace(/\\/g, '/');
// A drive path is resolved by the Windows rules on every system, so CI (Linux) checks the same thing as the owner's PC.
const resolvePath = (p, cwd) => {
  const [from, to] = [toWindows(cwd), toWindows(p)];
  return ([from, to].some((x) => /^[a-zA-Z]:/.test(x)) ? path.win32 : path).resolve(from, to).replace(/\\/g, '/');
};
const baseName = (p) => toWindows(p).split('/').pop();

const isSecretPath = (p) => {
  const name = baseName(p).toLowerCase();
  return (name.startsWith('.env') && name !== '.env.example') || /\.(jks|keystore|p8|pem)$/.test(name) || toWindows(p).includes('.supabase-local');
};
const SECRET = deny('Files with keys or codes (.env and similar) are closed to this agent. Only .env.example may be read.');

/** What a write, a move or a delete of this path means. */
function checkWrite(target, cwd, deps, { removes = false, generatesTypes = false } = {}) {
  const full = resolvePath(target, cwd);
  if (isSecretPath(full)) return SECRET;
  if (/\/\.claude(\/|$)/.test(full)) return deny('This agent does not change agents, hooks or settings. Report what should change.');
  if (/\/packages\/supabase\/database\.types\.ts$/.test(full) && !generatesTypes) {
    return deny('database.types.ts is generated: run "npx supabase gen types typescript --linked > packages/supabase/database.types.ts".');
  }
  if (removes && /\/supabase(\/(migrations|tests)?)?$/.test(full)) return deny('This would remove migrations or tests as a whole.');
  if (/\/supabase\/migrations\//.test(full)) {
    if (/[*?[{]/.test(full)) return deny('No wildcards on migration files: name the one file.');
    if (deps.isCommitted(full)) return deny('This migration is already committed and may be applied. Never change history: write a new migration after the newest file.');
  }
  if (removes && /\/supabase\/tests\//.test(full)) return ask('Remove or move a database test file? The owner decides that.');
  return null;
}

// ---------------------------------------------------------------- SQL
/** The statements of a script without comments and without the contents of quoted text. */
function statements(sql) {
  let out = '';
  for (let i = 0; i < sql.length; ) {
    const rest = sql.slice(i);
    const dollar = /^\$[A-Za-z_]*\$/.exec(rest);
    if (rest.startsWith('--')) { const n = sql.indexOf('\n', i); i = n < 0 ? sql.length : n; continue; }
    if (rest.startsWith('/*')) { const n = sql.indexOf('*/', i + 2); i = n < 0 ? sql.length : n + 2; out += ' '; continue; }
    const mark = dollar ? dollar[0] : rest[0] === "'" || rest[0] === '"' ? rest[0] : null;
    if (mark) { const n = sql.indexOf(mark, i + mark.length); i = n < 0 ? sql.length : n + mark.length; out += ' q '; continue; }
    out += rest[0];
    i += 1;
  }
  return out.toLowerCase().split(';').map((s) => s.replace(/\s+/g, ' ').trim()).filter(Boolean);
}

/** True when Postgres itself refuses every write of this script: one read-only transaction around all of it. */
function isReadOnly(sql) {
  const list = statements(sql);
  if (!/^(begin|start transaction)( transaction| work)?( isolation level [a-z ]+?,?)? read only$/.test(list[0] || '')) return false;
  const last = list.length - 1;
  return list.slice(1).every((s, i) => {
    const word = s.split(' ')[0];
    if (['commit', 'end', 'rollback', 'abort'].includes(word)) return i + 1 === last;
    return !['begin', 'start', 'prepare'].includes(word) && !/read write|transaction_read_only|pg_(terminate|cancel)_backend/.test(s);
  });
}

// ---------------------------------------------------------------- shell
/** Heredoc text that only goes into a file (cat, tee) is not a command. */
const withoutHeredocs = (c) => c.replace(/^([^\n]*\b(?:cat|tee)\b[^\n]*)<<-?\s*(['"]?)(\w+)\2([^\n]*)\n[\s\S]*?\n[ \t]*\3[ \t]*(?=\n|$|\))/gm, '$1 $4');

/** Splits a command line at the separators outside quotes; each part is a list of words with the quotes removed. */
function parts(command) {
  const list = [];
  let words = [];
  let word = null;
  let quote = null;
  const endWord = () => { if (word !== null) words.push(word); word = null; };
  const endPart = () => { endWord(); if (words.length) list.push(words); words = []; };
  for (let i = 0; i < command.length; i += 1) {
    const c = command[i];
    if (quote) {
      if (c === quote) quote = null;
      else if (c === '\\' && quote === '"' && /["\\$`]/.test(command[i + 1] || '')) { word += command[i + 1]; i += 1; } else word += c;
    } else if (c === '"' || c === "'") { quote = c; word = word ?? ''; } else if (c === '\\') {
      if (command[i + 1] === '\n') { endWord(); } else word = (word ?? '') + (command[i + 1] ?? '');
      i += 1;
    } else if (/[ \t]/.test(c)) endWord();
    else if (c === '&' && (command[i - 1] === '>' || command[i + 1] === '>')) word = (word ?? '') + c; // 2>&1, &>
    else if (/[;|&\n(){}]/.test(c)) endPart();
    else word = (word ?? '') + c;
  }
  endPart();
  return list;
}

/** Commands inside $( ) and backticks, which the shell runs as well. */
const nested = (command) => [...command.replace(/'[^']*'/g, "''").matchAll(/\$\(([^()]*(?:\([^()]*\)[^()]*)*)\)|`([^`]*)`/g)].map((m) => m[1] ?? m[2]);

const PREFIX = new Set(['time', 'exec', 'command', 'nohup', 'sudo', 'then', 'do', 'else', 'if', 'while', 'until', '!', 'npx', 'xargs', 'env']);
function commandOf(words) {
  let i = 0;
  while (i < words.length) {
    const w = words[i];
    if (/^[A-Za-z_]\w*=/.test(w)) i += 1;
    else if (w === 'timeout') i += 2;
    else if (PREFIX.has(w)) { i += 1; while (words[i]?.startsWith('-')) i += 1; } else break;
  }
  const name = i < words.length ? baseName(words[i]).replace(/\.(exe|cmd)$/i, '').replace(/^(.+)@.*$/, '$1').toLowerCase() : words[0] === 'env' ? 'env' : '';
  return { name, args: words.slice(i + 1) };
}

const optionValue = (args, ...names) => {
  for (let i = 0; i < args.length; i += 1) {
    if (names.includes(args[i])) return args[i + 1];
    const n = names.find((x) => args[i].startsWith(`${x}=`));
    if (n) return args[i].slice(n.length + 1);
  }
  return undefined;
};

function checkSupabase(args, cwd, deps, alone) {
  if (args.some((a) => ['--help', '-h', '--version', '-v'].includes(a))) return null;
  if (optionValue(args, '--db-url', '--password', '-p') !== undefined) return deny('No direct connection strings or database passwords. Use the linked project.');
  const ref = optionValue(args, '--project-ref');
  if (ref !== undefined && ref !== DEV && ref !== TEST) return deny('This agent works with DEV and TEST only.');
  const words = args.filter((a) => !a.startsWith('-'));
  const what = words.slice(0, 2).join(' ');
  if (['migration list', 'migration new', 'gen types', 'functions list', 'projects list', 'db lint', 'db advisors'].includes(what) || words[0] === 'inspect') return null;
  if (what !== 'db push' && what !== 'db query') {
    return deny(`"supabase ${what}" is closed to this agent (it can reset, relink, deploy, change settings or needs Docker). Report the need instead.`);
  }
  if (cwd === null) return deny('The folder is not clear. Use "cd" with a literal path, or none, so that the linked project can be checked.');
  const linked = deps.refOf(resolvePath('.', cwd));
  if (linked !== DEV && linked !== TEST) return deny('This folder is not linked to DEV or TEST.');
  if (what === 'db push') {
    if (args.includes('--dry-run') || linked === TEST) return null;
    return ask(`Apply migrations to the hosted DEV database (${DEV})? Say yes only if you approved exactly this migration and have seen the dry run.`);
  }
  if (linked === TEST) return null;
  if (!alone) return deny('Run "supabase db query" on DEV in a call of its own (only cd, grep, head, tail, cut, sort, wc or jq beside it), after the SQL file was written.');
  const file = optionValue(args, '-f', '--file');
  let sql = words[2];
  if (file !== undefined) {
    if (/[$`]/.test(file)) return deny('Give the SQL file as a literal path, so that it can be checked.');
    sql = deps.readFile(resolvePath(file, cwd));
  }
  if (!sql) return deny('The SQL could not be read. Write the file first, then run the query in the next call.');
  if (/decrypted_secret|encrypted_password/i.test(sql)) return deny('Never read Vault secrets or password hashes.');
  if (isReadOnly(sql)) return null;
  return ask('Run SQL on the hosted DEV database that is NOT inside a read-only transaction? It may change data.');
}

function checkGit(args) {
  let i = 0;
  while (args[i]?.startsWith('-')) i += ['-C', '-c'].includes(args[i]) ? 2 : 1;
  const sub = args[i];
  const rest = args.slice(i + 1);
  if (sub === 'push') return deny('This agent does not push. Hand the commit to the main session.');
  if (['stash', 'clean', 'rebase', 'filter-branch', 'filter-repo', 'restore'].includes(sub) || (sub === 'reset' && rest.includes('--hard')) || (sub === 'checkout' && (rest.includes('--') || rest.includes('.')))
    || (sub === 'commit' && rest.some((a) => a === '--amend' || /^-[a-z]*a[a-z]*$/.test(a) || a === '--all')) || (sub === 'add' && rest.some((a) => ['-A', '--all', '.', '-u'].includes(a)))) {
    return deny('Other sessions share this folder: no command that sweeps in, hides or discards changes. Name single files.');
  }
  return null;
}

const COMPANIONS = new Set(['cd', 'grep', 'head', 'tail', 'cut', 'sort', 'wc', 'jq']);

function checkCommand(command, startCwd, deps, depth = 0) {
  if (depth > 4) return deny('This command is nested too deeply to be checked.');
  const text = withoutHeredocs(command);
  if (/postgres(ql)?:\/\//i.test(text)) return deny('No direct connection strings.');
  const found = [];
  for (const inner of nested(text)) found.push(checkCommand(inner, startCwd, deps, depth + 1));
  const list = parts(text).map((words) => ({ words, ...commandOf(words) }));
  const alone = depth === 0 && nested(text).length === 0
    && list.every((p) => p.name === 'supabase' || (COMPANIONS.has(p.name) && !p.words.some((w) => /^\d?>/.test(w) && !/^(2>&1|2?>\/dev\/null)$/.test(w))))
    && list.filter((p) => p.name === 'supabase').length === 1;
  let cwd = startCwd;
  for (const { words, name, args } of list) {
    const probe = name === 'node' && /scripts\/audit\/anon-probe\.cjs$/.test(toWindows(args[0] || ''));
    if (!probe && words.some((w) => w.split('=').some((x) => isSecretPath(x.replace(/^\d?[<>]+/, ''))))) found.push(SECRET);

    // writes through the shell
    const redirects = words.flatMap((w, i) => { const m = /^\d?>{1,2}\|?(.*)$/.exec(w); return m && !m[1].startsWith('&') ? [m[1] || words[i + 1] || ''] : []; });
    const generatesTypes = name === 'supabase' && args[0] === 'gen';
    const files = args.filter((a) => !a.startsWith('-') && !/^\d?>/.test(a));
    const inPlace = ['sed', 'perl'].includes(name) && args.some((a) => /^-[a-z]*i/.test(a) || a === '--in-place');
    const gitFiles = name === 'git' && ['rm', 'mv'].includes(args[0]);
    const removes = ['rm', 'mv', 'unlink'].includes(name) || gitFiles;
    const targets = [...redirects, ...(removes || inPlace || ['tee', 'truncate', 'cp'].includes(name) ? files : [])].filter((t) => t && t !== '/dev/null');
    for (const t of targets) found.push(checkWrite(t, cwd ?? startCwd, deps, { removes: removes && !redirects.includes(t), generatesTypes }));

    if (name === 'cd') cwd = !args[0] || /[$`~]/.test(args[0]) ? null : resolvePath(args[0], cwd ?? startCwd);
    else if (name === 'supabase') found.push(checkSupabase(args, cwd, deps, alone));
    else if (name === 'git') found.push(checkGit(args));
    else if (['docker', 'docker-compose', 'podman'].includes(name)) found.push(deny('Docker is retired in this project (owner, 20 Nov 2026). Test on the hosted TEST project.'));
    else if (['psql', 'pg_dump', 'pg_dumpall', 'pg_restore'].includes(name)) found.push(deny('No direct database connections. Use the Supabase CLI with the linked project.'));
    else if (['eval', 'powershell', 'pwsh', 'cmd'].includes(name) || (['bash', 'sh', 'zsh'].includes(name) && (args.length === 0 || args.some((a) => /^-[a-z]*c/.test(a))))) {
      found.push(deny('Call the command directly, so that it can be checked.'));
    } else if (name === 'printenv' || (name === 'env' && args.length === 0) || (name === 'export' && args[0] === '-p') || (name === 'set' && args.length === 0)) {
      found.push(deny('Environment variables may hold keys: they are never printed.'));
    } else if (['curl', 'wget'].includes(name) && args.some((a) => /supabase\.(co|com)/i.test(a) && !/^https:\/\/supabase\.com\/docs/i.test(a))) {
      found.push(deny('No direct calls to a Supabase project or its management API.'));
    } else if (name === 'npm' && args.some((a) => ['db:local', 'supabase:config-push'].includes(a))) found.push(deny('Closed to this agent: the local stack needs Docker, and configuration pushes belong to the main session.'));
    else if (name === 'npm' && args[0] === 'audit' && args.includes('fix')) found.push(deny('Never run "npm audit fix" here: it moves the Expo packages (docs/MVP-READINESS.md).'));
    else if (name === 'node') {
      const script = baseName(args.find((a) => !a.startsWith('-')) || '');
      const inline = args.some((a) => /^(-[a-z]*[ep]|--eval|--print)$/.test(a));
      if (inline && /child_process|supabase|\.env/i.test(args.join(' '))) found.push(deny('No database or shell calls from inline code. Call the command directly.'));
      else if (['supabase-config-push.mjs', 'local-supabase.mjs'].includes(script)) found.push(deny('Closed to this agent: configuration pushes and the local stack.'));
      else if (script === 'test-db-hosted.cjs' && args.includes('--reset')) found.push(ask('Wipe and rebuild the hosted TEST project? Other sessions use it too.'));
      else if (script === 'check-db-parity.cjs' && args.includes('--dev')) found.push(ask('Compare the structure of the hosted DEV database with TEST? It only reads the catalogue.'));
      else if (/^challenge-/.test(script)) found.push(ask('Run an attack drill? It fills the shared TEST project with fake data that a reset must remove.'));
    }
  }
  const hits = found.filter(Boolean);
  return hits.find((h) => h.decision === 'deny') || hits[0] || null;
}

// ---------------------------------------------------------------- entry
const realDeps = {
  refOf: (dir) => { try { return fs.readFileSync(path.join(dir, 'supabase', '.temp', 'project-ref'), 'utf8').trim(); } catch { return ''; } },
  readFile: (file) => { try { return fs.readFileSync(file, 'utf8'); } catch { return ''; } },
  isCommitted: (file) => {
    if (!fs.existsSync(file)) return false;
    return execFileSync('git', ['-C', path.dirname(file), 'ls-tree', '--name-only', 'HEAD', '--', path.basename(file)], { encoding: 'utf8' }).trim() !== '';
  },
};

function decide(input, deps = realDeps) {
  const t = input.tool_input || {};
  const cwd = input.cwd || process.cwd();
  if (input.tool_name === 'Bash') return checkCommand(String(t.command || ''), cwd, deps);
  if (input.tool_name === 'Read' || input.tool_name === 'Grep') return [t.file_path, t.path, t.glob].some((p) => p && isSecretPath(p)) ? SECRET : null;
  if (input.tool_name === 'Edit' || input.tool_name === 'Write') return checkWrite(String(t.file_path || ''), cwd, deps);
  return null;
}

module.exports = { decide, isReadOnly, statements, DEV, TEST };

if (require.main === module) {
  try {
    const result = decide(JSON.parse(fs.readFileSync(0, 'utf8')));
    if (result) console.log(JSON.stringify({ hookSpecificOutput: { hookEventName: 'PreToolUse', permissionDecision: result.decision, permissionDecisionReason: result.reason } }));
  } catch (e) {
    console.error(`database-engineer guard could not check this call, so it is blocked: ${e.message}`);
    process.exit(2);
  }
}
