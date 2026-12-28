import assert from 'node:assert/strict';
import test from 'node:test';
import { parseSnapshot, reconcile, type Agent } from './agents';

const agent: Agent = {
  id: 'a'.repeat(32), tool: 'codex', status: 'working', project: 'dotfiles',
  workspace: '2', session: 'personal', seq: 1,
};
const blocked: Agent = { ...agent, status: 'blocked', seq: 2 };
const done: Agent = { ...agent, status: 'done', seq: 3 };

test('rejects invalid snapshots and accepts both tools', () => {
  assert.equal(parseSnapshot('oops'), null);
  for (const invalid of [{status:'error'}, {tool:'shell'}, {id:'unsafe'}, {project:'a/b'}]) {
    assert.equal(parseSnapshot(JSON.stringify([{...agent, ...invalid}])), null);
  }
  assert.equal(parseSnapshot(JSON.stringify([{...agent,tool:'claude'}]))?.length, 1);
});

test('does not notify on initial load, unchanged observations, or session restoration', () => {
  const initial = reconcile([], [blocked], 1);
  assert.deepEqual(initial.notices, []);
  const same = reconcile(initial.rows, [{...blocked,seq:4}], 12);
  assert.equal(same.rows[0].since, 1);
  assert.deepEqual(same.notices, []);
  assert.deepEqual(reconcile([], [done], 15).notices, []);
});

test('attention takes priority, simultaneous transitions are retained, removal clears rows', () => {
  const second = {...agent, id:'b'.repeat(32)};
  const prior = reconcile([], [agent, second], 1);
  const next = reconcile(prior.rows, [done, {...blocked,id:second.id}], 5);
  assert.deepEqual(next.notices.map(row=>row.status), ['blocked','done']);
  assert.equal(next.rows[0].id, second.id);
  assert.equal(next.rows[0].since, 5);
  assert.deepEqual(reconcile(next.rows, [], 6).rows, []);
});
