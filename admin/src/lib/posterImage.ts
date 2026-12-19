// Poster upload prep: the original is shrunk to at most 1080 px wide, and two
// small WebP copies are made next to it for the app:
//   p/<kind>/<id>/<hash>.<ext>        original (<= 1080 wide)
//   p/<kind>/<id>/<hash>_w240.webp    cards (q70)
//   p/<kind>/<id>/<hash>_w720.webp    full screen (q75)
// Same naming rule as backend/media/poster_variants.py and the app's KImage.

import type { Api } from '../api/types';

export const POSTER_MAX_WIDTH = 1080;
export const POSTER_VARIANTS = [
  { tag: 'w240', width: 240, quality: 0.7 },
  { tag: 'w720', width: 720, quality: 0.75 },
] as const;
export type PosterVariantTag = (typeof POSTER_VARIANTS)[number]['tag'];

const ORIGINAL_QUALITY = 0.88;
const EXT_BY_TYPE: Record<string, string> = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp' };

/** Fits width into maxWidth keeping the aspect ratio. Never scales up. */
export function scaledSize(width: number, height: number, maxWidth: number): { width: number; height: number } {
  if (width <= maxWidth || width <= 0) return { width, height };
  return { width: maxWidth, height: Math.max(1, Math.round((height * maxWidth) / width)) };
}

/** p/episode/x/ab12.jpg + w240 -> p/episode/x/ab12_w240.webp (null if the key has no extension). */
export function variantKey(key: string, tag: PosterVariantTag): string | null {
  const m = /^(.*\/[^/]+)\.[A-Za-z0-9]+$/.exec(key);
  return m ? `${m[1]}_${tag}.webp` : null;
}

/** First 16 hex chars of SHA-256 (r2-upload-url accepts 8-64 hex and keeps 16). */
export async function contentHash(blob: Blob): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', await blob.arrayBuffer());
  return Array.from(new Uint8Array(digest), (b) => b.toString(16).padStart(2, '0'))
    .join('')
    .slice(0, 16);
}

export interface DecodedImage {
  width: number;
  height: number;
  close(): void;
}

/** Browser image work, injectable so the logic is testable without a DOM. */
export interface ImageCodec<T extends DecodedImage = DecodedImage> {
  decode(file: Blob): Promise<T>;
  /** Draws `img` at width x height and encodes it; null if the browser cannot encode. */
  encode(img: T, width: number, height: number, type: string, quality: number): Promise<Blob | null>;
}

export interface PreparedPoster {
  /** What to upload as the poster: the file itself, or a copy shrunk to <= 1080 wide. */
  original: File;
  /** WebP copies; empty when the browser cannot encode WebP (the packager's sweep fills them in). */
  variants: { tag: PosterVariantTag; file: File }[];
  /** Content hash of `original`, used for every key so the three files share a name. */
  hash: string;
}

function renamed(name: string, ext: string): string {
  const base = name.replace(/\.[^.]+$/, '') || 'poster';
  return `${base}.${ext}`;
}

/** Shrinks the poster to <= 1080 wide and makes the _w240/_w720 WebP copies.
 *  Never throws for an image the browser cannot read: that file is uploaded as is. */
export async function preparePoster(file: File, codec: ImageCodec = browserCodec): Promise<PreparedPoster> {
  let img: DecodedImage;
  try {
    img = await codec.decode(file);
  } catch {
    return { original: file, variants: [], hash: await contentHash(file) };
  }
  try {
    let original = file;
    const size = scaledSize(img.width, img.height, POSTER_MAX_WIDTH);
    // A JPEG is always re-encoded, even when it is already narrow enough: the
    // canvas applies its EXIF orientation and drops the tag, so the backend
    // encoders (cwebp ignores EXIF rotation) make upright variants from it.
    if (size.width < img.width || file.type === 'image/jpeg') {
      const want = EXT_BY_TYPE[file.type] ? file.type : 'image/jpeg';
      let blob = await codec.encode(img, size.width, size.height, want, ORIGINAL_QUALITY);
      // Browsers fall back to PNG for a type they cannot write (WebP on older Safari).
      if (!blob || blob.type !== want) blob = await codec.encode(img, size.width, size.height, 'image/jpeg', ORIGINAL_QUALITY);
      if (blob && EXT_BY_TYPE[blob.type] && blob.size > 0) {
        original = new File([blob], renamed(file.name, EXT_BY_TYPE[blob.type]), { type: blob.type });
      }
    }
    const variants: PreparedPoster['variants'] = [];
    for (const v of POSTER_VARIANTS) {
      const s = scaledSize(img.width, img.height, v.width);
      const blob = await codec.encode(img, s.width, s.height, 'image/webp', v.quality);
      if (!blob || blob.type !== 'image/webp' || blob.size === 0) {
        variants.length = 0; // all or nothing: no WebP encoder in this browser
        break;
      }
      variants.push({ tag: v.tag, file: new File([blob], `poster_${v.tag}.webp`, { type: 'image/webp' }) });
    }
    return { original, variants, hash: await contentHash(original) };
  } finally {
    img.close();
  }
}

type BrowserImage = DecodedImage & { bitmap: ImageBitmap };

export const browserCodec: ImageCodec<BrowserImage> = {
  async decode(file) {
    // imageOrientation 'from-image' (the default) applies the EXIF rotation.
    const bitmap = await createImageBitmap(file);
    return { bitmap, width: bitmap.width, height: bitmap.height, close: () => bitmap.close() };
  },
  async encode(img, width, height, type, quality) {
    if (typeof OffscreenCanvas !== 'undefined') {
      const canvas = new OffscreenCanvas(width, height);
      const ctx = canvas.getContext('2d');
      if (!ctx) return null;
      ctx.imageSmoothingEnabled = true;
      ctx.imageSmoothingQuality = 'high';
      ctx.drawImage(img.bitmap, 0, 0, width, height);
      try {
        return await canvas.convertToBlob({ type, quality });
      } catch {
        return null;
      }
    }
    const canvas = document.createElement('canvas');
    canvas.width = width;
    canvas.height = height;
    const ctx = canvas.getContext('2d');
    if (!ctx) return null;
    ctx.imageSmoothingEnabled = true;
    ctx.imageSmoothingQuality = 'high';
    ctx.drawImage(img.bitmap, 0, 0, width, height);
    return new Promise((resolve) => canvas.toBlob(resolve, type, quality));
  },
};

/** Uploads the WebP copies next to an uploaded poster (`originalKey`).
 *  A variant is only PUT when r2-upload-url returned exactly `<stem>_<tag>.webp`:
 *  an older function ignores `variant`, and its key could be the poster itself
 *  (same hash, .webp), which must never be overwritten by a small copy.
 *  Returns the keys uploaded; stops at the first key that does not match. */
export async function uploadPosterVariants(
  api: Pick<Api, 'requestUpload' | 'uploadFile'>,
  args: { kind: 'episode' | 'short' | 'series' | 'genre'; id: string; originalKey: string; hash: string },
  variants: PreparedPoster['variants'],
  signal?: AbortSignal,
): Promise<{ uploaded: string[]; unsupported: boolean }> {
  const uploaded: string[] = [];
  for (const v of variants) {
    const expected = variantKey(args.originalKey, v.tag);
    if (!expected) return { uploaded, unsupported: true };
    const ticket = await api.requestUpload({ purpose: 'poster', kind: args.kind, id: args.id, file: v.file, hash: args.hash, variant: v.tag });
    if (ticket.key !== expected) return { uploaded, unsupported: true };
    await api.uploadFile(ticket, v.file, () => undefined, signal);
    uploaded.push(ticket.key);
  }
  return { uploaded, unsupported: false };
}
