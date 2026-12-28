import assert from 'node:assert/strict';
import test from 'node:test';
import { agenda, monthGrid, nextEvent, onDay, dayKey } from './today-model';

const at = (day: number, hour = 0) => new Date(2028, 1, day, hour).getTime();
const event = { title: 'Review', start: at(28, 22), end: at(29, 1), allDay: false };
const task = { id: 'abc123', title: 'Prepare', due: '2028-02-27' };
const data = { events: [event], tasks: [task], google: 'ok', todoist: 'ok' };

test('Monday-first grid includes leap day and crosses year boundaries', () => {
  assert.equal(monthGrid('2028-02-01')[0], '2028-01-31');
  assert.ok(monthGrid('2028-02-29').includes('2028-02-29'));
  assert.ok(monthGrid('2027-12-01').includes('2028-01-01'));
  assert.equal(dayKey(at(1)), '2028-02-01');
});

test('days span midnight with exclusive ends, next event excludes all-day events', () => {
  assert.ok(onDay(event, '2028-02-29'));
  assert.ok(!onDay({ ...event, end: at(29) }, '2028-02-29'));
  assert.equal(nextEvent([{ ...event, allDay: true }, event], at(28)), event);
  assert.equal(nextEvent([event], at(29)), undefined);
});

test('rejects unsafe task IDs and malformed snapshots', () => {
  assert.deepEqual(agenda(JSON.stringify(data)), data);
  assert.throws(() => agenda(JSON.stringify({ ...data, tasks: [{ ...task, id: 'x; exit' }] })));
  assert.throws(() => agenda(JSON.stringify({ ...data, events: [{}] })));
  assert.throws(() => agenda('{}'));
});
