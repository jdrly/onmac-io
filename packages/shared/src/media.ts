import { closeSync, existsSync, openSync, readSync } from 'node:fs';
import { resolve } from 'node:path';

export interface ImageSize {
  width: number;
  height: number;
}

export function parseWebpDimensions(bytes: Uint8Array): ImageSize | undefined {
  if (bytes.length < 30) return undefined;
  const buf = Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  if (buf.toString('ascii', 0, 4) !== 'RIFF' || buf.toString('ascii', 8, 12) !== 'WEBP') {
    return undefined;
  }
  const chunk = buf.toString('ascii', 12, 16);
  if (chunk === 'VP8X') {
    return { width: 1 + buf.readUIntLE(24, 3), height: 1 + buf.readUIntLE(27, 3) };
  }
  if (chunk === 'VP8 ') {
    return { width: buf.readUInt16LE(26) & 0x3fff, height: buf.readUInt16LE(28) & 0x3fff };
  }
  if (chunk === 'VP8L') {
    const bits = buf.readUInt32LE(21);
    return { width: (bits & 0x3fff) + 1, height: ((bits >> 14) & 0x3fff) + 1 };
  }
  return undefined;
}

export function readPublicImageSize(site: string, assetPath: string): ImageSize | undefined {
  const rel = assetPath.replace(/^\/+/, '');
  if (!rel || rel.includes('..')) return undefined;
  const candidates = [
    resolve(process.cwd(), 'public', rel),
    resolve(process.cwd(), 'sites', site, 'public', rel),
  ];
  const filePath = candidates.find((candidate) => existsSync(candidate));
  if (!filePath) return undefined;
  const buf = Buffer.alloc(32);
  const fd = openSync(filePath, 'r');
  try {
    const bytesRead = readSync(fd, buf, 0, buf.length, 0);
    return parseWebpDimensions(buf.subarray(0, bytesRead));
  } finally {
    closeSync(fd);
  }
}
