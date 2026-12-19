import { describe, expect, it } from 'vitest';
import type { UploadTicket } from '../api/types';
import {
  contentHash,
  POSTER_MAX_WIDTH,
  POSTER_VARIANTS,
  preparePoster,
  scaledSize,
  uploadPosterVariants,
  variantKey,
  type DecodedImage,
  type ImageCodec,
} from './posterImage';

interface Call {
  width: number;
  height: number;
  type: string;
  quality: number;
}

/** Fake canvas: records each encode; `writes` lists the types this "browser" can encode. */
function fakeCodec(width: number, height: number, writes = ['image/jpeg', 'image/png', 'image/webp'], failDecode = false) {
  const calls: Call[] = [];
  let closed = 0;
  const codec: ImageCodec = {
    async decode() {
      if (failDecode) throw new Error('bad image');
      return { width, height, close: () => void closed++ } satisfies DecodedImage;
    },
    async encode(_img, w, h, type, quality) {
      calls.push({ width: w, height: h, type, quality });
      const out = writes.includes(type) ? type : 'image/png'; // what toBlob does for an unknown type
      return new Blob([`${out}:${w}x${h}:${quality}`], { type: out });
    },
  };
  return { codec, calls, closed: () => closed };
}

const jpg = (name = 'Poster.JPG', type = 'image/jpeg') => new File(['original-bytes'], name, { type });

describe('naming rule', () => {
  it('derives the variant key from the poster key', () => {
    expect(variantKey('p/episode/ep-1/0123456789abcdef.jpg', 'w240')).toBe('p/episode/ep-1/0123456789abcdef_w240.webp');
    expect(variantKey('p/series/s/ab12.webp', 'w720')).toBe('p/series/s/ab12_w720.webp');
    expect(variantKey('p/series/s/noext', 'w240')).toBeNull();
  });

  it('matches the backend settings', () => {
    expect(POSTER_MAX_WIDTH).toBe(1080);
    expect(POSTER_VARIANTS.map((v) => [v.tag, v.width, v.quality])).toEqual([
      ['w240', 240, 0.7],
      ['w720', 720, 0.75],
    ]);
  });

  it('scales down only', () => {
    expect(scaledSize(2160, 3840, 1080)).toEqual({ width: 1080, height: 1920 });
    expect(scaledSize(1080, 1920, 240)).toEqual({ width: 240, height: 427 });
    expect(scaledSize(200, 356, 720)).toEqual({ width: 200, height: 356 });
  });

  it('hashes content to 16 hex chars', async () => {
    const h = await contentHash(new Blob(['abc']));
    expect(h).toBe('ba7816bf8f01cfea'); // sha256("abc")
  });
});

describe('preparePoster', () => {
  it('shrinks a wide poster to 1080 and makes both WebP copies', async () => {
    const { codec, calls, closed } = fakeCodec(2160, 3840);
    const p = await preparePoster(jpg(), codec);
    expect(calls[0]).toEqual({ width: 1080, height: 1920, type: 'image/jpeg', quality: 0.88 });
    expect(p.original.name).toBe('Poster.jpg');
    expect(p.original.type).toBe('image/jpeg');
    expect(p.variants.map((v) => [v.tag, v.file.type, v.file.name])).toEqual([
      ['w240', 'image/webp', 'poster_w240.webp'],
      ['w720', 'image/webp', 'poster_w720.webp'],
    ]);
    expect(calls.slice(1)).toEqual([
      { width: 240, height: 427, type: 'image/webp', quality: 0.7 },
      { width: 720, height: 1280, type: 'image/webp', quality: 0.75 },
    ]);
    expect(p.hash).toBe(await contentHash(p.original));
    expect(p.hash).toMatch(/^[0-9a-f]{16}$/);
    expect(closed()).toBe(1);
  });

  it('keeps a poster that is already 1080 wide byte for byte', async () => {
    const f = jpg('a.png', 'image/png');
    const { codec, calls } = fakeCodec(1080, 1920);
    const p = await preparePoster(f, codec);
    expect(p.original).toBe(f);
    expect(calls.map((c) => c.type)).toEqual(['image/webp', 'image/webp']);
    expect(p.hash).toBe(await contentHash(f));
  });

  it('re-encodes a narrow JPEG so its EXIF rotation is applied and dropped', async () => {
    const f = jpg('phone.jpg');
    const { codec, calls } = fakeCodec(1080, 1920);
    const p = await preparePoster(f, codec);
    expect(p.original).not.toBe(f);
    expect(p.original.type).toBe('image/jpeg');
    expect(p.original.name).toBe('phone.jpg');
    expect(calls[0]).toEqual({ width: 1080, height: 1920, type: 'image/jpeg', quality: 0.88 });
    expect(p.hash).toBe(await contentHash(p.original));
  });

  it('never upscales the copies of a small poster', async () => {
    const { codec, calls } = fakeCodec(200, 356);
    await preparePoster(jpg(), codec);
    expect(calls.map((c) => [c.width, c.height])).toEqual([
      [200, 356], // the JPEG re-encode (EXIF rotation applied)
      [200, 356],
      [200, 356],
    ]);
  });

  it('falls back to JPEG for the original and skips copies when the browser cannot write WebP', async () => {
    const { codec } = fakeCodec(2160, 3840, ['image/jpeg', 'image/png']);
    const p = await preparePoster(jpg('art.webp', 'image/webp'), codec);
    expect(p.original.type).toBe('image/jpeg');
    expect(p.original.name).toBe('art.jpg');
    expect(p.variants).toEqual([]);
  });

  it('uploads an unreadable image as picked', async () => {
    const f = jpg();
    const { codec, calls } = fakeCodec(0, 0, undefined, true);
    const p = await preparePoster(f, codec);
    expect(p.original).toBe(f);
    expect(p.variants).toEqual([]);
    expect(calls).toEqual([]);
  });
});

describe('uploadPosterVariants', () => {
  const variants = POSTER_VARIANTS.map((v) => ({ tag: v.tag, file: new File(['x'], `poster_${v.tag}.webp`, { type: 'image/webp' }) }));
  const args = { kind: 'series' as const, id: 's-1', originalKey: 'p/series/s-1/0123456789abcdef.webp', hash: '0123456789abcdef' };

  function fakeApi(keyFor: (a: { hash?: string; variant?: string }) => string) {
    const requests: Record<string, unknown>[] = [];
    const puts: string[] = [];
    return {
      requests,
      puts,
      api: {
        async requestUpload(a: { purpose: string; kind: string; id: string; file: File; hash?: string; variant?: string }): Promise<UploadTicket> {
          requests.push({ ...a, file: a.file.name });
          return { uploadUrl: 'https://r2/put', key: keyFor(a) };
        },
        async uploadFile(t: UploadTicket) {
          puts.push(t.key);
        },
      },
    };
  }

  it('puts each copy at <hash>_<tag>.webp', async () => {
    const f = fakeApi((a) => `p/series/s-1/${a.hash}_${a.variant}.webp`);
    const res = await uploadPosterVariants(f.api, args, variants);
    expect(res).toEqual({ uploaded: ['p/series/s-1/0123456789abcdef_w240.webp', 'p/series/s-1/0123456789abcdef_w720.webp'], unsupported: false });
    expect(f.puts).toEqual(res.uploaded);
    expect(f.requests[0]).toMatchObject({ purpose: 'poster', kind: 'series', id: 's-1', hash: '0123456789abcdef', variant: 'w240' });
  });

  it('never overwrites the poster when r2-upload-url ignores `variant`', async () => {
    // An older function returns <hash>.webp: for a .webp poster that IS the poster.
    const f = fakeApi((a) => `p/series/s-1/${a.hash}.webp`);
    const res = await uploadPosterVariants(f.api, args, variants);
    expect(res).toEqual({ uploaded: [], unsupported: true });
    expect(f.puts).toEqual([]);
  });

  it('does nothing without copies', async () => {
    const f = fakeApi(() => 'unused');
    expect(await uploadPosterVariants(f.api, args, [])).toEqual({ uploaded: [], unsupported: false });
    expect(f.requests).toEqual([]);
  });
});
