import assert from 'node:assert/strict';
import test from 'node:test';
import { controlArgs, parseRadios, canSelect, nextRadioAction } from './controls-model';

const id = '{0.0.0.00000000}.{00000000-1111-2222-3333-444444444444}';

test('only accepts complete Windows playback endpoint IDs', () => {
  assert.ok(canSelect(id));
  assert.match(controlArgs('Output', id).at(-1)!, /-Device/);
  for (const bad of [id + '; exit', id + '\n', id.replace('0.0.0.', '0.0.1.'), '']) {
    assert.equal(canSelect(bad), false);
    assert.throws(() => controlArgs('Output', bad));
  }
});

test('only offers a switch for a known, controllable radio', () => {
  assert.equal(nextRadioAction('Bluetooth', 'On'), 'BluetoothOff');
  assert.equal(nextRadioAction('WiFi', 'Off'), 'WiFiOn');
  assert.equal(nextRadioAction('WiFi', 'Disabled'), null);
  assert.equal(nextRadioAction('WiFi', 'Unknown'), null);
  assert.equal(parseRadios('not json'), null);
  assert.equal(parseRadios('{"WiFi":"on"}'), null);
  const states = {WiFi: 'Off', Bluetooth: 'On'};
  assert.deepEqual(parseRadios(JSON.stringify(states)), states);
});
