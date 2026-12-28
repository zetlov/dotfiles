import assert from 'node:assert/strict';
import test from 'node:test';
import type { Row } from './agents';
import { groupsFor, panelPlacement, parsePanelRows } from './panel-model';

const row: Row = {
  tool: 'codex', session: 'main', workspace: '1', project: 'editor',
  status: 'working', id: 'a'.repeat(32), since: 100, seq: 1,
};
const blocked: Row = { ...row, tool: 'claude', session: 'lab', id: 'b'.repeat(32), status: 'blocked' };
const done: Row = { ...row, id: 'c'.repeat(32), status: 'done', project: 'website' };

test('project sections retain session identity and show the longest active duration', () => {
  const groups = groupsFor([blocked, {...row, since: 20}, done], 'all');
  assert.deepEqual(groups.map(group => group.project), ['editor', 'website']);
  assert.deepEqual(groups[0].rows.map(r => r.session), ['lab', 'main']);
  assert.equal(groups[0].workingSince, 20);
  assert.equal(groups[1].workingSince, null);
  assert.deepEqual(groupsFor([blocked, row, done], 'blocked')[0].rows, [blocked]);
  assert.deepEqual(groupsFor([done], 'working'), []);
});

test('frame stays inside the monitor and never docks', () => {
  const placement = panelPlacement(620, 640, 480, 20);
  assert.equal(placement.dockToEdge.enabled, false);
  assert.equal(placement.offsetY, '48px');
  assert.ok(parseInt(placement.offsetX) + parseInt(placement.width) <= 640);
  assert.ok(parseInt(placement.height) <= 432);
  assert.equal(panelPlacement(10, 1920, 1080, 1).offsetX, '8px');
});

test('panel rejects untrusted data and duplicate row keys', () => {
  assert.deepEqual(parsePanelRows([row]), [row]);
  assert.equal(parsePanelRows([{...row, since: 'now'}]), null);
  assert.equal(parsePanelRows([row, row]), null);
  assert.equal(parsePanelRows([{...row, id: 'not-a-target'}]), null);
});

test('popups follow the internal panel even when an external display is primary', () => {
  const display = String.raw`\\.\DISPLAY2`;
  assert.deepEqual(panelPlacement(40, 960, 1440, 3, display).monitorSelection,
    { type: 'name', match: display });
  assert.deepEqual(panelPlacement(40, 960, 1440, 3).monitorSelection, { type: 'primary' });
});
