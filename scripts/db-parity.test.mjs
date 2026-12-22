import assert from 'node:assert/strict';
import { test } from 'node:test';
import parity from './audit/check-db-parity.cjs';

const { findings, differences } = parity;
const good = () => ({
  views: { worker_jobs: 'false' }, quotes_hidden: ['dha_fee'], anon_tables: [], rls: { jobs: true }, cron: { 'dw-a': '*/5 * * * * | x' }, migrations: ['1', '2'],
  functions: { 'admin_x()': { definer: true, config: ['search_path=""'], anon: false }, 'check_staff_invite(text,text)': { definer: true, config: [], anon: true } },
});

test('a healthy project has no finding', () => assert.deepEqual(findings(good(), ['1', '2']), []));
test('private helpers and trigger functions with the default right to run are no finding', () => {
  const s = good();
  s.functions['private.me()'] = { definer: true, config: null, anon: true };
  s.functions['set_updated_at()'] = { definer: false, config: null, anon: true, trigger: true };
  assert.deepEqual(findings(s, ['1', '2']), []);
});
test('each rule finds its own problem', () => {
  const broken = [
    (s) => { s.views.worker_jobs = 'on'; }, (s) => { s.views.worker_jobs = 'not set'; }, (s) => { s.quotes_hidden = ['dha_fee', 'new_col']; }, (s) => { s.quotes_hidden = null; },
    (s) => { s.anon_tables = ['jobs']; }, (s) => { s.functions['admin_x()'].anon = true; }, (s) => { s.functions['admin_x()'].definer = false; }, (s) => { s.functions['admin_x()'].config = null; },
    (s) => { s.open_sequences = ['anon can use sequence job_code_seq']; }, (s) => { s.private_open_to = ['authenticated']; }, (s) => { s.rls.jobs = false; }, (s) => { s.cron = null; }, (s) => { s.cron['dw-a'] += ' | OFF'; }, (s) => { s.migrations = ['1']; }, (s) => { s.migrations.push('3'); },
  ];
  for (const change of broken) {
    const s = good();
    change(s);
    assert.equal(findings(s, ['1', '2']).length, 1, change.toString());
  }
});
test('two projects: extra, missing and changed items are named', () => {
  const b = good();
  assert.deepEqual(differences(good(), b), []);
  b.views.worker_jobs = 'on';
  b.migrations = ['1', '3'];
  assert.deepEqual(differences(good(), b, 'TEST', 'DEV'), ['migrations: 2 only in TEST', 'migrations: 3 only in DEV', 'views: worker_jobs differs']);
});
