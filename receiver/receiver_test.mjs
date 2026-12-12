import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const { applyNowPlaying } = createRequire(import.meta.url)('./receiver.js');

const mediaInfo = () => ({
  contentId: 'http://192.168.1.5:8080/s/abc',
  metadata: { title: 'Old', artist: 'Old Artist', images: [{ url: 'http://x/old.jpg' }] },
});
const msg = (extra = {}) => ({
  v: 1,
  type: 'NOW_PLAYING',
  contentId: 'http://192.168.1.5:8080/s/abc',
  title: 'New',
  artist: 'New Artist',
  imageUrl: 'http://192.168.1.5:8080/art/1',
  ...extra,
});

test('matching contentId updates title, artist and image', () => {
  const mi = applyNowPlaying(mediaInfo(), msg());
  assert.equal(mi.metadata.title, 'New');
  assert.equal(mi.metadata.artist, 'New Artist');
  assert.deepEqual(mi.metadata.images, [{ url: 'http://192.168.1.5:8080/art/1' }]);
});

test('null imageUrl keeps the old image', () => {
  const mi = applyNowPlaying(mediaInfo(), msg({ imageUrl: null }));
  assert.equal(mi.metadata.title, 'New');
  assert.deepEqual(mi.metadata.images, [{ url: 'http://x/old.jpg' }]);
});

test('contentId mismatch is ignored', () => {
  assert.equal(applyNowPlaying(mediaInfo(), msg({ contentId: 'other' })), null);
});

test('unknown version is ignored', () => {
  assert.equal(applyNowPlaying(mediaInfo(), msg({ v: 2 })), null);
});

test('unknown type, junk and missing media are ignored', () => {
  assert.equal(applyNowPlaying(mediaInfo(), msg({ type: 'OTHER' })), null);
  assert.equal(applyNowPlaying(mediaInfo(), null), null);
  assert.equal(applyNowPlaying(mediaInfo(), 'junk'), null);
  assert.equal(applyNowPlaying(null, msg()), null);
});

test('missing or non-string title/artist leave the old values', () => {
  const mi = applyNowPlaying(mediaInfo(), msg({ title: undefined, artist: 7 }));
  assert.equal(mi.metadata.title, 'Old');
  assert.equal(mi.metadata.artist, 'Old Artist');
});

test('works when the item has no metadata yet; unknown fields are ignored', () => {
  const mi = applyNowPlaying({ contentId: 'c' }, msg({ contentId: 'c', extra: 1 }));
  assert.equal(mi.metadata.title, 'New');
});

test('a message without a string contentId is ignored, even if the item has none', () => {
  assert.equal(applyNowPlaying({ contentUrl: 'u' }, msg({ contentId: undefined })), null);
});

test('only http(s) image URLs replace the art', () => {
  const mi = applyNowPlaying(mediaInfo(), msg({ imageUrl: 'javascript:1' }));
  assert.notEqual(mi.metadata.images?.[0]?.url, 'javascript:1');
});
