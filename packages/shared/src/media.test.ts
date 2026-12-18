import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { parseWebpDimensions } from './media.ts';

describe('parseWebpDimensions', () => {
  it('parses VP8X, VP8, and VP8L WebP headers', () => {
    const vp8x = Buffer.alloc(30);
    vp8x.write('RIFF', 0, 'ascii');
    vp8x.write('WEBP', 8, 'ascii');
    vp8x.write('VP8X', 12, 'ascii');
    vp8x.writeUIntLE(1919, 24, 3);
    vp8x.writeUIntLE(1079, 27, 3);
    assert.deepEqual(parseWebpDimensions(vp8x), { width: 1920, height: 1080 });

    const vp8 = Buffer.alloc(30);
    vp8.write('RIFF', 0, 'ascii');
    vp8.write('WEBP', 8, 'ascii');
    vp8.write('VP8 ', 12, 'ascii');
    vp8.writeUInt16LE(1248, 26);
    vp8.writeUInt16LE(832, 28);
    assert.deepEqual(parseWebpDimensions(vp8), { width: 1248, height: 832 });

    const vp8l = Buffer.alloc(30);
    vp8l.write('RIFF', 0, 'ascii');
    vp8l.write('WEBP', 8, 'ascii');
    vp8l.write('VP8L', 12, 'ascii');
    vp8l.writeUInt32LE((640 - 1) | ((161 - 1) << 14), 21);
    assert.deepEqual(parseWebpDimensions(vp8l), { width: 640, height: 161 });
  });

  it('returns undefined for truncated or non-WebP buffers', () => {
    assert.equal(parseWebpDimensions(Buffer.from('not a webp')), undefined);
    assert.equal(parseWebpDimensions(Buffer.alloc(30)), undefined);
  });
});
