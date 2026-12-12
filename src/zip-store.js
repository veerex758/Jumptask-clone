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
  if (!name || name.startsWith("/") || name.includes("\\") || name.length > 240) {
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
  if (!Array.isArray(files) || files.length === 0 || files.length > 1001) {
    throw new RangeError("A ZIP pack must contain between 1 and 1001 files.");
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


/**
 * Read the uncompressed ZIP format emitted by createZipStore.
 * Rejects encrypted entries, compression, data descriptors and unsafe paths.
 */
export async function readZipStore(input, options = {}) {
  const maxBytes = Number.isSafeInteger(options.maxBytes) ? options.maxBytes : 50 * 1024 * 1024;
  const maxEntries = Number.isSafeInteger(options.maxEntries) ? options.maxEntries : 64;
  const source = input instanceof Blob
    ? new Uint8Array(await input.arrayBuffer())
    : input instanceof ArrayBuffer
      ? new Uint8Array(input)
      : input instanceof Uint8Array
        ? input
        : null;
  if (!source) throw new TypeError("A ZIP Blob, ArrayBuffer or Uint8Array is required.");
  if (source.length < 22 || source.length > maxBytes + 1024 * 1024) {
    throw new RangeError("ZIP archive size is outside the supported limit.");
  }

  const view = new DataView(source.buffer, source.byteOffset, source.byteLength);
  const decodeName = new TextDecoder("utf-8", { fatal: true });
  const entries = [];
  const names = new Set();
  let cursor = 0;
  let totalBytes = 0;

  while (cursor + 4 <= source.length && view.getUint32(cursor, true) === 0x04034b50) {
    if (entries.length >= maxEntries) throw new RangeError("ZIP archive contains too many entries.");
    if (cursor + 30 > source.length) throw new TypeError("ZIP local header is truncated.");

    const flags = view.getUint16(cursor + 6, true);
    const method = view.getUint16(cursor + 8, true);
    const checksum = view.getUint32(cursor + 14, true);
    const compressedSize = view.getUint32(cursor + 18, true);
    const uncompressedSize = view.getUint32(cursor + 22, true);
    const nameLength = view.getUint16(cursor + 26, true);
    const extraLength = view.getUint16(cursor + 28, true);

    if ((flags & 0x0001) !== 0 || (flags & 0x0008) !== 0 || method !== 0) {
      throw new TypeError("Only unencrypted ZIP STORE entries without data descriptors are supported.");
    }
    if (compressedSize !== uncompressedSize) throw new TypeError("ZIP entry size metadata is inconsistent.");

    const nameStart = cursor + 30;
    const dataStart = nameStart + nameLength + extraLength;
    const dataEnd = dataStart + compressedSize;
    if (dataEnd > source.length || dataStart < nameStart) throw new TypeError("ZIP entry data is truncated.");

    let name;
    try {
      name = decodeName.decode(source.subarray(nameStart, nameStart + nameLength));
    } catch {
      throw new TypeError("ZIP entry name is not valid UTF-8.");
    }
    safeEntryName(name);
    if (names.has(name)) throw new TypeError(`Duplicate ZIP entry name: ${name}`);
    names.add(name);

    totalBytes += uncompressedSize;
    if (totalBytes > maxBytes) throw new RangeError("ZIP uncompressed data exceeds the supported limit.");
    const data = source.slice(dataStart, dataEnd);
    if (crc32(data) !== checksum) throw new TypeError(`ZIP checksum failed for ${name}.`);
    entries.push({ name, data });
    cursor = dataEnd;
  }

  if (entries.length === 0 || cursor + 4 > source.length || view.getUint32(cursor, true) !== 0x02014b50) {
    throw new TypeError("ZIP central directory is missing or invalid.");
  }

  let centralCount = 0;
  let centralCursor = cursor;
  while (centralCursor + 4 <= source.length && view.getUint32(centralCursor, true) === 0x02014b50) {
    if (centralCursor + 46 > source.length) throw new TypeError("ZIP central directory entry is truncated.");
    const nameLength = view.getUint16(centralCursor + 28, true);
    const extraLength = view.getUint16(centralCursor + 30, true);
    const commentLength = view.getUint16(centralCursor + 32, true);
    const end = centralCursor + 46 + nameLength + extraLength + commentLength;
    if (end > source.length) throw new TypeError("ZIP central directory entry is truncated.");
    centralCount += 1;
    centralCursor = end;
  }

  if (centralCursor + 22 > source.length || view.getUint32(centralCursor, true) !== 0x06054b50) {
    throw new TypeError("ZIP end-of-central-directory record is missing.");
  }
  const endRecord = centralCursor;
  const recordedCount = view.getUint16(endRecord + 10, true);
  const centralSize = view.getUint32(endRecord + 12, true);
  const centralOffset = view.getUint32(endRecord + 16, true);
  const commentLength = view.getUint16(endRecord + 20, true);
  if (recordedCount !== entries.length || centralCount !== entries.length ||
      centralOffset !== cursor || centralOffset + centralSize !== endRecord ||
      endRecord + 22 + commentLength !== source.length) {
    throw new TypeError("ZIP directory metadata does not match its entries.");
  }

  return entries;
}
