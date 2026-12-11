export async function hashDocumentBlob(blob, cryptoProvider = globalThis.crypto) {
  if (!blob || typeof blob.arrayBuffer !== 'function') {
    throw new TypeError('A Blob or File is required to calculate a document hash.');
  }
  if (!cryptoProvider?.subtle?.digest) {
    throw new Error('Secure SHA-256 hashing is unavailable in this browser.');
  }
  const digest = await cryptoProvider.subtle.digest('SHA-256', await blob.arrayBuffer());
  return Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, '0')).join('');
}
