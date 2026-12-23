// Tests for .claude/hooks/database-engineer-guard.cjs, the hard limits of the database-engineer agent. Nothing here runs a command or
// touches a database: the guard only reads the text of a call.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import fs from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const guard = path.join(root, '.claude', 'hooks', 'database-engineer-guard.cjs');
const { decide, isReadOnly, DEV, TEST } = createRequire(import.meta.url)(guard);

const REPO = 'C:/Users/Some One/dha-works';
const files = {
  [`${REPO}/read.sql`]: 'begin transaction read only;\nselect 1;\ncommit;',
  [`${REPO}/write.sql`]: 'update public.jobs set title = title;',
  [`${REPO}/vault.sql`]: 'begin transaction read only; select decrypted_secret from vault.decrypted_secrets; commit;',
};
const deps = {
  refOf: (dir) => (dir === REPO ? DEV : dir === 'C:/Users/Some One/dha-works-testdb' ? TEST : dir === 'C:/other' ? 'crhqgcphpivsjoqzgfzd' : ''),
  readFile: (f) => files[f] ?? '',
  isCommitted: (f) => f.endsWith('/20261027000001_enums_and_helpers.sql'),
};
const bash = (command, cwd = REPO) => decide({ tool_name: 'Bash', tool_input: { command }, cwd }, deps)?.decision ?? 'normal';
const file = (tool_name, file_path) => decide({ tool_name, tool_input: { file_path }, cwd: REPO }, deps)?.decision ?? 'normal';

test('DEV is changed only after the owner is asked', () => {
  assert.equal(bash('npx supabase db push --linked --dry-run'), 'normal');
  assert.equal(bash('npx supabase db push --linked --yes'), 'ask');
  assert.equal(bash('npx -y supabase@2.109.1 db push --linked'), 'ask');
  assert.equal(bash('git status && (FOO=1 supabase db push --include-all) | tail -3'), 'ask');
  assert.equal(bash('echo $(npx supabase db push --linked)'), 'ask');
  assert.equal(bash('if true; then npx supabase db push; fi'), 'ask');
  assert.equal(bash('npx supabase db query --linked -f write.sql'), 'ask');
  assert.equal(bash('npx supabase db query --linked "delete from public.jobs where true"'), 'ask');
  assert.equal(bash('node scripts/audit/check-db-parity.cjs --dev --against test.json'), 'ask');
});

test('reading DEV is free when Postgres itself refuses writes', () => {
  assert.equal(bash('npx supabase db query --linked -f read.sql'), 'normal');
  assert.equal(bash('npx supabase db query --linked -f "C:/Users/Some One/dha-works/read.sql" 2>&1 | grep -v warning'), 'normal');
  assert.equal(bash('npx supabase db query --linked "begin read only; select 1; rollback"'), 'normal');
  assert.equal(bash('npx supabase db query --linked -f vault.sql'), 'deny');
  assert.equal(bash('npx supabase db query --linked -f "$S/read.sql"'), 'deny');
  assert.equal(bash('npx supabase db query --linked -f missing.sql'), 'deny');
  assert.equal(bash("cat > read.sql <<'EOF'\ndrop table x;\nEOF\nnpx supabase db query --linked -f read.sql"), 'deny');
  assert.equal(bash('cp write.sql read.sql && npx supabase db query --linked -f read.sql'), 'deny');
});

test('a script is read-only only when one read-only transaction holds all of it', () => {
  assert.equal(isReadOnly("begin transaction read only;\n-- don't stop here; commit;\nselect 'commit; x' as a;\ncommit;"), true);
  assert.equal(isReadOnly('begin transaction isolation level repeatable read, read only; select 1; end;'), true);
  assert.equal(isReadOnly('begin read only; do $$ begin perform 1; end; $$; rollback;'), true);
  assert.equal(isReadOnly('select 1;'), false);
  assert.equal(isReadOnly('begin; select 1; commit;'), false);
  assert.equal(isReadOnly('begin read only; select 1; commit; delete from public.jobs;'), false);
  assert.equal(isReadOnly("begin read only; select '--'; commit; delete from public.jobs; commit;"), false);
  assert.equal(isReadOnly('begin read only; set transaction read write; select 1; commit;'), false);
  assert.equal(isReadOnly('begin read only; set transaction_read_only = off; select 1; commit;'), false);
  assert.equal(isReadOnly('begin read only; select pg_terminate_backend(1); commit;'), false);
});

test('TEST follows its own workflow; a wipe and the drills are asked first', () => {
  assert.equal(bash('node scripts/test-db-hosted.cjs --push --only dues'), 'normal');
  assert.equal(bash('node scripts/test-db-hosted.cjs --reset --no-tests'), 'ask');
  assert.equal(bash('node scripts/challenge-admin-session-local.cjs --hosted'), 'ask');
  assert.equal(bash('cd "/c/Users/Some One/dha-works-testdb" && npx supabase db query --linked -f x.sql'), 'normal');
});

test('no other project, no reset, no relink, no deploy, no Docker, no direct connection', () => {
  for (const c of [
    'npx supabase db reset --linked', 'npx supabase link --project-ref bqjzzjhwcxvomcabpyfm', 'npx supabase migration repair --status applied 1',
    'npx supabase functions deploy send-push', 'npx supabase secrets list', 'npx supabase config push', 'npx supabase db dump --linked', 'supabase start',
    'npx supabase gen types typescript --project-ref crhqgcphpivsjoqzgfzd', 'npx supabase db push --db-url postgres://u:p@h/db',
    'cd /c/other && npx supabase db push', 'cd "$DIR" && npx supabase db push', 'docker ps', 'psql -h x', 'pg_dump x', 'npm run db:local -- start',
    'npm run supabase:config-push -- dev --run', 'node scripts/supabase-config-push.mjs dev', 'npm audit fix', 'curl https://api.supabase.com/v1/projects',
    'curl -s https://xiozwoocisesgmegewww.supabase.co/rest/v1/jobs', 'bash -c "npx supabase db push"', 'eval "x"', 'powershell -c x',
    `node -e "require('child_process').execSync('x')"`, 'echo "drop table x" | bash',
  ]) assert.equal(bash(c), 'deny', c);
});

test('keys are never read or printed', () => {
  for (const c of ['cat apps/worker/.env', 'grep URL .env.dev-test-otps', 'cp .env.local x', 'node --env-file=.env x.mjs', 'printenv', 'env', 'export -p', 'cat < .env']) assert.equal(bash(c), 'deny', c);
  assert.equal(bash('cat .env.example'), 'normal');
  assert.equal(bash('node scripts/audit/anon-probe.cjs apps/worker/.env'), 'normal');
  assert.equal(file('Read', `${REPO}/apps/admin/.env.local`), 'deny');
  assert.equal(file('Read', `${REPO}/.env.example`), 'normal');
  assert.equal(decide({ tool_name: 'Grep', tool_input: { pattern: 'KEY', glob: '.env*' }, cwd: REPO }, deps).decision, 'deny');
});

test('a committed migration, the generated types and the agent files are not edited; a new migration is', () => {
  const old = 'supabase/migrations/20261027000001_enums_and_helpers.sql';
  assert.equal(file('Edit', `${REPO}/${old}`), 'deny');
  assert.equal(file('Write', `C:\\Users\\Some One\\dha-works\\supabase\\migrations\\20261027000001_enums_and_helpers.sql`), 'deny');
  for (const c of [`sed -i 's/a/b/' ${old}`, `echo x >> ${old}`, `rm ${old}`, `git mv ${old} supabase/migrations/x.sql`, 'rm supabase/migrations/2026*', 'rm -rf supabase', 'rm -r supabase/tests']) assert.equal(bash(c), 'deny', c);
  assert.equal(file('Write', `${REPO}/supabase/migrations/20270101000000_new.sql`), 'normal');
  assert.equal(file('Write', `${REPO}/packages/supabase/database.types.ts`), 'deny');
  assert.equal(bash('echo x > packages/supabase/database.types.ts'), 'deny');
  assert.equal(bash('npx supabase gen types typescript --linked > packages/supabase/database.types.ts'), 'normal');
  assert.equal(file('Edit', `${REPO}/.claude/agents/database-engineer.md`), 'deny');
  assert.equal(file('Edit', `${REPO}/supabase/tests/dues.test.sql`), 'normal');
  assert.equal(bash('git rm supabase/tests/dues.test.sql'), 'ask');
});

test('git: single files only, nothing pushed, nothing of other sessions lost', () => {
  for (const c of ['git push origin dev', 'git -C /c/x push', 'git add -A', 'git add .', 'git commit -am x', 'git commit --amend', 'git stash', 'git reset --hard', 'git checkout -- a.sql', 'git clean -fd']) assert.equal(bash(c), 'deny', c);
  for (const c of ['git status --short', 'git log -3 --oneline', 'git diff -- supabase', 'git add -- supabase/tests/a.test.sql', 'git commit -m "never git push; git add -A"', 'git fetch origin']) assert.equal(bash(c), 'normal', c);
});

test('ordinary investigation is not disturbed', () => {
  for (const c of [
    'grep -rn "supabase db push" docs | head', 'ls supabase/migrations | tail -5', "sed -n '1,40p' supabase/migrations/20261027000001_enums_and_helpers.sql", 'npx supabase migration list --linked',
    'npx supabase inspect db table-sizes --linked', 'npm run safety:test', 'npm run worker:typecheck', 'node scripts/audit/check-db-parity.cjs --test --save "$S/test.json"',
    "cat > notes.md <<'EOF'\nnpx supabase db push\ngit push\nEOF", 'for f in a b; do wc -l "$f"; done',
  ]) assert.equal(bash(c), 'normal', c);
});

test('the real script answers in the format of Claude Code, and blocks when it cannot read its input', () => {
  const run = (input) => spawnSync(process.execPath, [guard], { input, encoding: 'utf8' });
  const refused = run(JSON.stringify({ tool_name: 'Bash', tool_input: { command: 'docker ps' }, cwd: root }));
  assert.equal(refused.status, 0);
  assert.equal(JSON.parse(refused.stdout).hookSpecificOutput.permissionDecision, 'deny');
  assert.equal(run(JSON.stringify({ tool_name: 'Bash', tool_input: { command: 'ls' }, cwd: root })).stdout, '');
  assert.equal(run('not json').status, 2);
  const committed = execFileSync('git', ['-C', root, 'ls-tree', '--name-only', 'HEAD', 'supabase/migrations/'], { encoding: 'utf8' }).split('\n')[0];
  const edit = run(JSON.stringify({ tool_name: 'Edit', tool_input: { file_path: path.join(root, committed) }, cwd: root }));
  assert.equal(JSON.parse(edit.stdout).hookSpecificOutput.permissionDecision, 'deny');
});

test('the agent file uses this guard for each of its tools and gives no tool the guard does not see', () => {
  const text = fs.readFileSync(path.join(root, '.claude', 'agents', 'database-engineer.md'), 'utf8');
  const head = text.split(/^---\s*$/m)[1];
  assert.match(head, /^name: database-engineer\s*$/m);
  assert.match(head, /database-engineer-guard\.cjs/);
  assert.match(head, /onFailure: block/);
  const tools = /^tools: (.+)$/m.exec(head)[1].split(',').map((t) => t.trim());
  const watched = /matcher: "([^"]+)"/.exec(head)[1].split('|');
  const harmless = ['Glob', 'WebFetch', 'WebSearch'];
  assert.deepEqual(tools.filter((t) => !watched.includes(t) && !harmless.includes(t)), []);
});
