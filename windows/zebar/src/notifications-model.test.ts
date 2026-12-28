import assert from 'node:assert/strict';
import test from 'node:test';
import { notices, notificationArgs, unseen, mergeNotices } from './notifications-model';

const row = { id: 42, time: 1000, app: 'Mail', title: '更新', body: 'Hello' };

test('sorts newest first and preserves text and empty snapshots', () => {
  const newer = { ...row, time: 3000, id: 7 };
  assert.deepEqual(notices(JSON.stringify([row, newer])), [newer, row]);
  assert.deepEqual(notices('[]'), []);
});

test('rejects corrupt snapshots and unsafe dismissal targets', () => {
  for (const id of [-1, 1.2, 4294967296, '1; exit', NaN]) {
    assert.throws(() => notificationArgs(id as number));
    assert.throws(() => notices(JSON.stringify([{ ...row, id }])));
  }
  for (const value of ['bad', '{}', '[null]', JSON.stringify([{...row, title: {}}])]) {
    assert.throws(() => notices(value));
  }
  assert.match(notificationArgs(0).at(-1)!, /-Dismiss 0$/);
  assert.doesNotMatch(notificationArgs().at(-1)!, /-Dismiss/);
});

test('unseen count follows active notices newer than the last visit', () => {
  assert.equal(unseen([row], 1000), 0);
  assert.equal(unseen([row, { ...row, id: 2, time: 1200 }], 1100), 1);
  assert.equal(unseen([], 0), 0);
});

test('notification cache returns immediately and only updates changed rows', () => {
  const current = { ...row, body: 'Revised' };
  const updated = mergeNotices([row, { ...row, id: 2 }], [current, { ...row, id: 2 }]);
  assert.equal(updated[0].body, 'Revised');
  assert.equal(mergeNotices(updated, [current])[0], updated[0]);
  assert.deepEqual(mergeNotices(updated, []), []);
});
