import test from 'node:test';
import assert from 'node:assert/strict';
import { extractDocumentText } from '../services/proofport-malware-scanner/document-text.mjs';
import { createZipStore } from '../src/zip-store.js';

const encoder = new TextEncoder();
const zip = async entries => new Uint8Array(await createZipStore(entries.map(([name,content])=>({name,data:encoder.encode(content)}))).arrayBuffer());

test('CSV extraction keeps readable rows', async()=>{
  const text=await extractDocumentText(encoder.encode('Requirement,Status\nCAC certificate,Current\n'),'text/csv');
  assert.match(text,/CAC certificate/); assert.match(text,/Current/);
});
test('DOCX extraction reads main document text',async()=>{
  const bytes=await zip([['word/document.xml','<w:document xmlns:w="urn:w"><w:body><w:p><w:r><w:t>Certificate of incorporation</w:t></w:r></w:p><w:p><w:r><w:t>Issued by CAC</w:t></w:r></w:p></w:body></w:document>']]);
  const text=await extractDocumentText(bytes,'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
  assert.match(text,/Certificate of incorporation/); assert.match(text,/Issued by CAC/);
});
test('XLSX extraction reads shared strings and inline cells',async()=>{
  const bytes=await zip([
    ['xl/sharedStrings.xml','<sst><si><t>Requirement</t></si><si><t>Evidence status</t></si></sst>'],
    ['xl/worksheets/sheet1.xml','<worksheet><sheetData><row><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row><row><c r="A2" t="inlineStr"><is><t>Tax clearance</t></is></c><c r="B2"><v>Current</v></c></row></sheetData></worksheet>']
  ]);
  const text=await extractDocumentText(bytes,'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
  assert.match(text,/Requirement/); assert.match(text,/Tax clearance/); assert.match(text,/Current/);
});
test('PDF signature and analysis size limits are checked',async()=>{
  await assert.rejects(extractDocumentText(encoder.encode('not a pdf'),'application/pdf'),/valid PDF signature/);
  await assert.rejects(extractDocumentText(new Uint8Array(7*1024*1024).fill(65),'application/pdf'),/6 MB/);
});
test('unsupported formats and malformed Office ZIP input fail closed',async()=>{
  await assert.rejects(extractDocumentText(encoder.encode('image'),'image/png'),/Supported AI document formats/);
  await assert.rejects(extractDocumentText(encoder.encode('not zip'),'application/vnd.openxmlformats-officedocument.wordprocessingml.document'),/valid ZIP/);
});
