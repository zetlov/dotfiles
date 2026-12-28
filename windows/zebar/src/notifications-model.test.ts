import assert from 'node:assert/strict';
import test from 'node:test';
import { notices, notificationArgs } from './notifications-model';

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
