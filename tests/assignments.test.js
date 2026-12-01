const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { Script, runInNewContext } = require('node:vm');
const { test } = require('node:test');

const source = path => readFileSync(join(__dirname, '..', path), 'utf8');
const board = runInNewContext(source('assignments.js') + '\nassignmentBoard');
const now = Date.parse('2026-12-01T12:00:00Z');
const timestamp = offset => new Date(now + offset).toISOString();
const task = (id, offset, props = {}) => ({ id, due_at: timestamp(offset), ...props });

test('deadline moves the task into history even if the database rows are unchanged', () => {
  const a = task('a', 1);
  const b = task('b', 10);
  const c = task('c', 99, { archived_at: timestamp(-20) });
  assert.equal(board.grouped([c, b, a], now).current.map(x => x.id).join(), 'a,b');
  assert.equal(board.grouped([c, b, a], now + 2).history.map(x => x.id).join(), 'c,a');
  assert.equal(board.phaseLabel(board.state(a, now + 2)), '已截止 · 互评开放');
  assert.equal(board.phaseLabel(board.state(c, now)), '已归档');
});

test('extending a deadline can leave already-open peer review visible', () => {
  const a = task('a', 30, { review_at: timestamp(-10) });
  assert.equal(board.state(a, now).pastDue, false);
  assert.equal(board.state(a, now).reviewOpen, true);
  assert.equal(board.phaseLabel(board.state(a, now)), '提交中 · 互评已开放');
  assert.equal(board.chinaInput('2026-12-01T20:30:00Z'), '2026-12-02T04:30');
  assert.equal(board.receipt([{late:true}, {late:false}], board.state(a, now)), '首次准时 · 最新版迟交');
});

test('roster counts members rather than versions, including members who never logged in', () => {
  const people = [{user_id:'u1', display_name:'A'}, {user_id:'u2', display_name:'A'},
    {user_id:null, display_name:'B'}];
  const rows = [{id:'latest',owner:'u1'}, {id:'first',owner:'u1'}];
  const summary = board.memberSummary(people, rows);
  assert.equal(summary.filter(x => x.first).length, 1);
  assert.equal(summary[0].first.id, 'first');
  assert.equal(summary[0].latest.id, 'latest');
  assert.equal(summary[1].latest, undefined);
  assert.equal(summary[2].latest, undefined);
});

test('page scripts parse and the 40 existing curriculum IDs remain fixed', () => {
  const page = source('index.html');
  for (const match of page.matchAll(/<script>([\s\S]*?)<\/script>/g)) new Script(match[1]);
  const catalog = page.slice(page.indexOf('const curriculum'), page.indexOf('const stages'));
  const ids = runInNewContext(catalog + '\n[...taskIds]');
  assert.equal(ids.join(','), Array.from({length:40}, (_, i) => i + 1).join(','));
});
