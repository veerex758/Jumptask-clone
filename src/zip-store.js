const encoder = new TextEncoder();
const CRC_TABLE = new Uint32Array(256);

for (let n = 0; n < 256; n += 1) {
  let value = n;
  for (let bit = 0; bit < 8; bit += 1) {
    value = (value & 1) ? (0xedb88320 ^ (value >>> 1)) : (value >>> 1);
  }
  CRC_TABLE[n] = value >>> 0;
}

function bytesOf(value) {
  if (typeof value === "string") return encoder.encode(value);
  if (value instanceof Uint8Array) return value;
  if (value instanceof ArrayBuffer) return new Uint8Array(value);
  throw new TypeError("ZIP entries must contain text, Uint8Array or ArrayBuffer data.");
}

export function crc32(value) {
  const bytes = bytesOf(value);
  let crc = 0xffffffff;
  for (const byte of bytes) crc = CRC_TABLE[(crc ^ byte) & 0xff] ^ (crc >>> 8);
  return (crc ^ 0xffffffff) >>> 0;
}

function zipDateTime(date) {
  if (!(date instanceof Date) || !Number.isFinite(date.getTime())) {
    throw new TypeError("A valid ZIP timestamp is required.");
  }
  const year = Math.min(2107, Math.max(1980, date.getFullYear()));
  const time = (date.getHours() << 11) | (date.getMinutes() << 5) | Math.floor(date.getSeconds() / 2);
  const day = ((year - 1980) << 9) | ((date.getMonth() + 1) << 5) | date.getDate();
  return { time, day };
}

function safeEntryName(value) {
  const name = String(value || "");
  if (!name || name.startsWith("/") || name.includes("\\\\") || name.length > 240) {
    throw new TypeError("ZIP entry names must be relative, non-empty paths of at most 240 characters.");
  }
  const segments = name.split("/");
  if (segments.some((segment) => !segment || segment === "." || segment === "..")) {
    throw new TypeError("ZIP entry names cannot contain empty, dot or parent-directory segments.");
  }
  return name;
}

/**
 * Build a standards-compliant ZIP archive using the STORE method (no compression).
 * This keeps the exporter dependency-free and preserves source files byte-for-byte.
 */
export function createZipStore(files, options = {}) {
  if (!Array.isArray(files) || files.length === 0 || files.length > 64) {
    throw new RangeError("A ZIP pack must contain between 1 and 64 files.");
  }

  const timestamp = zipDateTime(options.date || new Date());
  const seen = new Set();
  const localParts = [];
  const centralParts = [];
  let localOffset = 0;
  let totalBytes = 0;

  for (const file of files) {
    const name = safeEntryName(file?.name);
    if (seen.has(name)) throw new TypeError(`Duplicate ZIP entry name: ${name}`);
    seen.add(name);

    const nameBytes = encoder.encode(name);
    if (nameBytes.length > 0xffff) throw new RangeError("A ZIP entry name is too long.");
    const data = bytesOf(file.data);
    if (data.length > 0xffffffff) throw new RangeError("A ZIP entry is too large for a standard ZIP archive.");
    totalBytes += data.length;
    if (totalBytes > 50 * 1024 * 1024) throw new RangeError("The ZIP pack exceeds the 50 MB export limit.");

    const checksum = crc32(data);
    const localHeader = new Uint8Array(30);
    const localView = new DataView(localHeader.buffer);
    localView.setUint32(0, 0x04034b50, true);
    localView.setUint16(4, 20, true);
    localView.setUint16(6, 0x0800, true); // UTF-8 file names
    localView.setUint16(8, 0, true); // STORE
    localView.setUint16(10, timestamp.time, true);
    localView.setUint16(12, timestamp.day, true);
    localView.setUint32(14, checksum, true);
    localView.setUint32(18, data.length, true);
    localView.setUint32(22, data.length, true);
    localView.setUint16(26, nameBytes.length, true);
    localView.setUint16(28, 0, true);
    localParts.push(localHeader, nameBytes, data);

    const centralHeader = new Uint8Array(46);
    const centralView = new DataView(centralHeader.buffer);
    centralView.setUint32(0, 0x02014b50, true);
    centralView.setUint16(4, 20, true);
    centralView.setUint16(6, 20, true);
    centralView.setUint16(8, 0x0800, true);
    centralView.setUint16(10, 0, true);
    centralView.setUint16(12, timestamp.time, true);
    centralView.setUint16(14, timestamp.day, true);
    centralView.setUint32(16, checksum, true);
    centralView.setUint32(20, data.length, true);
    centralView.setUint32(24, data.length, true);
    centralView.setUint16(28, nameBytes.length, true);
    centralView.setUint16(30, 0, true);
    centralView.setUint16(32, 0, true);
    centralView.setUint16(34, 0, true);
    centralView.setUint16(36, 0, true);
    centralView.setUint32(38, 0, true);
    centralView.setUint32(42, localOffset, true);
    centralParts.push(centralHeader, nameBytes);

    localOffset += localHeader.length + nameBytes.length + data.length;
  }

  const centralSize = centralParts.reduce((sum, part) => sum + part.length, 0);
  const end = new Uint8Array(22);
  const endView = new DataView(end.buffer);
  endView.setUint32(0, 0x06054b50, true);
  endView.setUint16(4, 0, true);
  endView.setUint16(6, 0, true);
  endView.setUint16(8, files.length, true);
  endView.setUint16(10, files.length, true);
  endView.setUint32(12, centralSize, true);
  endView.setUint32(16, localOffset, true);
  endView.setUint16(20, 0, true);

  return new Blob([...localParts, ...centralParts, end], { type: "application/zip" });
}
