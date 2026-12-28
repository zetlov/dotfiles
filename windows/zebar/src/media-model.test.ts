import assert from 'node:assert/strict';
import test from 'node:test';
import { elapsedText, mediaArgs, parseArtwork, timeline } from './media-model';

const track = 'a'.repeat(64);
const session = { sessionId: 'Player', title: 'Song', artist: 'Artist' };
const data = { ...session, track, seek: true, image: 'data:image/png;base64,iVBORw0KGgo=' };

test('seek arguments accept only a bounded position and an opaque track ID', () => {
  assert.match(mediaArgs().at(-1)!, /Media\.ps1"$/);
  assert.ok(mediaArgs(5000, track).at(-1)!.endsWith(' -SeekBasisPoints 5000 -Track ' + track));
  for (const invalid of [-1, 10001, 2.5, NaN, Infinity]) {
    assert.throws(() => mediaArgs(invalid, track));
  }
  for (const invalid of ['', track + '; exit', track.slice(1)]) {
    assert.throws(() => mediaArgs(10, invalid));
  }
});

test('rejects unexpected artwork types, external URLs, changed tracks and malformed capabilities', () => {
  assert.deepEqual(parseArtwork(JSON.stringify(data), session), data);
  assert.throws(() => parseArtwork('bad', session));
  for (const change of [{ image: 'https://example.com' }, { image: 'data:image/svg+xml;base64,QQ==' },
    { sessionId: 'Different' }, { title: 'Changed' }, { artist: 'Other' }, { seek: 'yes' }, { track: 'bad' }]) {
    assert.throws(() => parseArtwork(JSON.stringify({ ...data, ...change }), session));
  }
  assert.equal(parseArtwork(JSON.stringify({ ...data, image: null }), session).image, null);
});

test('handles start offsets, missing duration, long tracks, and out-of-range positions', () => {
  assert.deepEqual(timeline(5, 205, 55), { elapsed: 50, duration: 200, progress: 2500 });
  assert.equal(timeline(0, 0, 55).progress, 0);
  assert.equal(timeline(30, 40, 45).progress, 10000);
  assert.equal(timeline(30, 40, 1).progress, 0);
  assert.equal(timeline(0, Infinity, 45).duration, 0);
  assert.equal(elapsedText(65), '1:05');
  assert.equal(elapsedText(3730), '1:02:10');
});
