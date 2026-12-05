import assert from 'node:assert/strict';
import { test } from 'node:test';

import { aboutKindLabel, describeAbout, jobReference, openedLine, parseAboutReports } from './about.ts';

const row = (patch: Record<string, unknown> = {}) => ({
  id: 'r1',
  code: 'RP-0007',
  kind: 'no_show',
  status: 'under_review',
  outcome: null,
  staff_message: null,
  job_code: 'DW-2807',
  job_title: 'Curtain rods to hang',
  system_generated: false,
  created_at: '2026-12-01T10:00:00.000Z',
  updated_at: '2026-12-02T10:00:00.000Z',
  resolved_at: null,
  ...patch,
});

test('a complaint under review is read with its category, job and status', () => {
  const page = parseAboutReports({ total: 1, rows: [row()] });
  assert.equal(page?.total, 1);
  const r = page?.reports[0];
  assert.equal(r?.status, 'under_review');
  assert.equal(r?.outcome, null);
  assert.equal(r?.jobCode, 'DW-2807');
  assert.equal(aboutKindLabel(r?.kind ?? ''), 'Did not come');
  assert.equal(jobReference(r!), 'Job DW-2807: Curtain rods to hang');
});

test('the investigation status shows Under review, then the outcome; the worker is told whether anything is needed from them', () => {
  const review = describeAbout({ status: 'under_review', outcome: null });
  assert.equal(review.label, 'Under review');
  assert.match(review.action, /No action needed from you unless DHA contacts you/);
  const closed = describeAbout({ status: 'resolved', outcome: 'no_action' });
  assert.equal(closed.label, 'Closed, no action');
  assert.equal(closed.action, 'No action needed.');
  const warning = describeAbout({ status: 'resolved', outcome: 'warning' });
  assert.equal(warning.label, 'Warning issued');
  assert.match(warning.action, /read the message from DHA/);
  const suspended = describeAbout({ status: 'resolved', outcome: 'suspended' });
  assert.equal(suspended.label, 'Account suspended');
});

test('the text staff wrote is shown for a warning or suspension only, never for a no-action decision', () => {
  const warn = parseAboutReports({ total: 1, rows: [row({ status: 'resolved', outcome: 'warning', staff_message: ' Please arrive on time ' })] });
  assert.equal(warn?.reports[0]?.staffMessage, 'Please arrive on time');
  const closed = parseAboutReports({ total: 1, rows: [row({ status: 'resolved', outcome: 'no_action', staff_message: 'staff internal note' })] });
  assert.equal(closed?.reports[0]?.staffMessage, '', 'even if the database sent a note, a no-action decision shows none');
  assert.equal(closed?.reports[0]?.outcome, 'no_action');
});

test('nothing about the reporter or what they wrote can reach the screen', () => {
  const page = parseAboutReports({ total: 1, rows: [row({ reporter_id: 'u1', reporter_name: 'Rida', details: 'SECRET customer text', reason_text: 'SECRET' })] });
  const json = JSON.stringify(page);
  assert.doesNotMatch(json, /SECRET|Rida|u1|reporter/);
});

test('odd rows are skipped, never guessed at', () => {
  assert.equal(parseAboutReports(null), null);
  assert.equal(parseAboutReports({ total: 1, rows: 'x' }), null);
  const page = parseAboutReports({ total: 3, rows: [row({ status: 'new' }), row({ id: '' }), null, row({ id: 'ok' })] });
  assert.equal(page?.reports.length, 1, 'a complaint that is not under review or closed, a row without an id and a null are dropped');
  assert.equal(page?.reports[0]?.id, 'ok');
});

test('unknown categories read as Other and missing job details still read well', () => {
  assert.equal(aboutKindLabel('something_new'), 'Other');
  assert.equal(aboutKindLabel('unsafe'), 'Safety concern');
  assert.equal(jobReference({ jobCode: 'DW-1', jobTitle: '' }), 'DW-1');
  assert.equal(jobReference({ jobCode: '', jobTitle: '' }), '');
  assert.equal(openedLine({ createdAt: '2026-12-01T10:00:00.000Z' }).startsWith('Opened '), true);
});
