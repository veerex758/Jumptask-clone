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

export async function findDuplicateDocument(file, documents, loadDocumentBlob, hashCache = new Map(), cryptoProvider = globalThis.crypto, excludeDocumentId = null, onExistingHash = null) {
  const hash = await hashDocumentBlob(file, cryptoProvider);
  for (const document of documents) {
    if (document.id === excludeDocumentId || Number(document.size) !== Number(file.size)) continue;
    let existingHash = hashCache.get(document.id);
    if (!existingHash) {
      const existingBlob = await loadDocumentBlob(document);
      if (!existingBlob) throw new Error(`Could not inspect existing document "${document.name}".`);
      existingHash = await hashDocumentBlob(existingBlob, cryptoProvider);
      hashCache.set(document.id, existingHash);
    }
    if (typeof onExistingHash === 'function') await onExistingHash(document, existingHash);
    if (existingHash === hash) return { hash, duplicate: document };
  }
  return { hash, duplicate: null };
}
