
import { getExpiryInfo, getStoragePath, isAcceptedDocument } from './src/domain.js';

window.startProofPortApp = async (supabase, user) => {
  const $=s=>document.querySelector(s), $$=s=>[...document.querySelectorAll(s)];
  // Keep a newly selected file in memory only until it reaches private cloud storage.
  const transientFiles=new Map();
  async function filePut(fileId,blob){transientFiles.set(fileId,blob)}
  async function fileGet(fileId){return transientFiles.get(fileId)||null}
  async function fileDelete(fileId){transientFiles.delete(fileId)}
  const id=()=>crypto.randomUUID().replaceAll('-','').slice(0,24);
  const today=()=>{const d=new Date();return `${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,'0')}-${String(d.getDate()).padStart(2,'0')}`};
  const blankState=()=>({profile:{name:'',registrationRef:'',offering:'',sector:'Retail & trade',country:'Nigeria',currency:'NGN',start:'',contact:'',location:''},records:[],documents:[],checklists:[]});
  let state=blankState();
  let workspaceId=null;
  let saveChain=Promise.resolve();
  const persistedIds={documents:new Set(),records:new Set(),checklists:new Set()};
  const BUCKET='proofport-documents';
  const setSyncStatus=value=>{const el=$('#sync-status');if(el)el.textContent=value};

  async function checked(query,label){const {data,error}=await query;if(error)throw new Error(`${label}: ${error.message}`);return data||[]}
  async function loadCloudState(){
    const membership=await checked(supabase.from('workspace_members').select('workspace_id,role').eq('user_id',user.id).limit(1),'Workspace membership');
    if(!membership.length)throw new Error('No supplier workspace is linked to this account. Contact support before adding documents.');
    workspaceId=membership[0].workspace_id;
    const [profileRows,docRows,recordRows,checklistRows,requirementRows,mappingRows]=await Promise.all([
      checked(supabase.from('supplier_profiles').select('*').eq('workspace_id',workspaceId).limit(1),'Supplier profile'),
      checked(supabase.from('documents').select('*').eq('workspace_id',workspaceId),'Documents'),
      checked(supabase.from('activity_records').select('*').eq('workspace_id',workspaceId),'Activity records'),
      checked(supabase.from('procurement_checklists').select('*').eq('workspace_id',workspaceId),'Buyer checklists'),
      checked(supabase.from('procurement_requirements').select('*').eq('workspace_id',workspaceId).order('sort_order'),'Checklist requirements'),
      checked(supabase.from('checklist_requirement_documents').select('*').eq('workspace_id',workspaceId),'Document mappings')
    ]);
    const p=profileRows[0]||{};
    const docMap=new Map(docRows.map(d=>[d.id,{id:d.id,name:d.name,size:Number(d.size_bytes),type:d.mime_type,category:d.category,issuer:d.issuer,issueDate:d.issue_date||'',expiryDate:d.expiry_date||'',note:d.note,storagePath:d.storage_path,createdAt:d.created_at}]));
    const mappedByRequirement=new Map(mappingRows.map(m=>[m.requirement_id,m.document_id]));
    const reqsByChecklist=new Map();
    for(const req of requirementRows){if(!reqsByChecklist.has(req.checklist_id))reqsByChecklist.set(req.checklist_id,[]);reqsByChecklist.get(req.checklist_id).push({id:req.id,label:req.label,documentId:mappedByRequirement.get(req.id)||null})}
    state={
      profile:{name:p.business_name||'',registrationRef:p.registration_ref||'',offering:p.offering||'',sector:p.sector||'Retail & trade',country:p.country||'Nigeria',currency:p.currency||'NGN',start:p.operating_since||'',contact:p.contact||'',location:p.location||''},
      documents:[...docMap.values()],
      records:recordRows.map(r=>({id:r.id,type:r.record_type,date:r.record_date,amount:Number(r.amount),category:r.category,party:r.counterparty,description:r.description,reference:r.reference,note:r.note,documentId:r.document_id,createdAt:r.created_at})),
      checklists:checklistRows.map(c=>({id:c.id,buyer:c.buyer,opportunity:c.opportunity,deadline:c.deadline||'',reviewedOn:c.reviewed_on,source:c.source,createdAt:c.created_at,requirements:reqsByChecklist.get(c.id)||[]}))
    };
    persistedIds.documents=new Set(docRows.map(x=>x.id));
    persistedIds.records=new Set(recordRows.map(x=>x.id));
    persistedIds.checklists=new Set(checklistRows.map(x=>x.id));
  }

  async function deleteRemoved(table,oldIds,currentIds){
    const removed=[...oldIds].filter(id=>!currentIds.has(id));
    if(!removed.length)return;
    const {error}=await supabase.from(table).delete().eq('workspace_id',workspaceId).in('id',removed);
    if(error)throw new Error(`Could not remove old ${table}: ${error.message}`);
  }

  async function syncCloudState(){
    const now=new Date().toISOString();
    const profileRow={id:workspaceId,workspace_id:workspaceId,business_name:state.profile.name||'',registration_ref:state.profile.registrationRef||'',offering:state.profile.offering||'',sector:state.profile.sector||'Retail & trade',country:state.profile.country||'Nigeria',currency:state.profile.currency||'NGN',operating_since:state.profile.start||null,contact:state.profile.contact||'',location:state.profile.location||'',updated_at:now};
    const profileWrite=await supabase.from('supplier_profiles').upsert(profileRow,{onConflict:'workspace_id'});
    if(profileWrite.error)throw new Error(`Supplier profile: ${profileWrite.error.message}`);

    const currentDocIds=new Set(state.documents.map(d=>d.id));
    const removedDocIds=[...persistedIds.documents].filter(docId=>!currentDocIds.has(docId));
    if(removedDocIds.length){
      const oldDocs=await checked(supabase.from('documents').select('id,storage_path').eq('workspace_id',workspaceId).in('id',removedDocIds),'Removed document lookup');
      const paths=oldDocs.map(d=>d.storage_path).filter(Boolean);
      if(paths.length){const {error}=await supabase.storage.from(BUCKET).remove(paths);if(error)throw new Error(`Private file deletion: ${error.message}`)}
      const {error}=await supabase.from('documents').delete().eq('workspace_id',workspaceId).in('id',removedDocIds);
      if(error)throw new Error(`Document deletion: ${error.message}`);
    }

    const documentRows=[];
    const newlyUploaded=[];
    try{
      for(const doc of state.documents){
        let path=doc.storagePath||'';
        if(!path){
          const file=await fileGet(doc.id);
          if(!file)throw new Error(`The selected file for ${doc.name} is no longer available. Remove it and upload again.`);
          const mime=file.type||doc.type||'';
          if(!isAcceptedDocument({type:mime,size:file.size}))throw new Error(`${doc.name}: use a PDF, JPEG, PNG, DOCX, XLSX or CSV file no larger than 10 MB.`);
          path=getStoragePath(workspaceId,doc.id,doc.name);
          const {error}=await supabase.storage.from(BUCKET).upload(path,file,{contentType:mime,upsert:false});
          if(error)throw new Error(`Uploading ${doc.name}: ${error.message}`);
          newlyUploaded.push({doc,path});
          doc.storagePath=path;doc.type=mime;doc.size=file.size;
        }
        documentRows.push({id:doc.id,workspace_id:workspaceId,name:doc.name,size_bytes:Number(doc.size||0),mime_type:doc.type||'application/pdf',category:doc.category||'Other',issuer:doc.issuer||'',issue_date:doc.issueDate||null,expiry_date:doc.expiryDate||null,note:doc.note||'',storage_path:path,created_at:doc.createdAt||now,updated_at:now});
      }
      if(documentRows.length){
        const {error}=await supabase.from('documents').upsert(documentRows,{onConflict:'id'});
        if(error)throw new Error(`Document metadata: ${error.message}`);
      }
    }catch(error){
      if(newlyUploaded.length){
        const {error:cleanupError}=await supabase.storage.from(BUCKET).remove(newlyUploaded.map(item=>item.path));
        if(cleanupError)console.error('ProofPort could not clean up an incomplete upload',cleanupError);
        newlyUploaded.forEach(item=>{item.doc.storagePath='';});
      }
      throw error;
    }
    for(const item of newlyUploaded)await fileDelete(item.doc.id).catch(()=>{});
    persistedIds.documents=currentDocIds;

    const currentRecordIds=new Set(state.records.map(r=>r.id));
    await deleteRemoved('activity_records',persistedIds.records,currentRecordIds);
    const recordRows=state.records.map(r=>({id:r.id,workspace_id:workspaceId,record_type:r.type,record_date:r.date,amount:Number(r.amount),category:r.category||'',counterparty:r.party||'',description:r.description,reference:r.reference||'',note:r.note||'',document_id:r.documentId||null,created_at:r.createdAt||now,updated_at:now}));
    if(recordRows.length){const {error}=await supabase.from('activity_records').upsert(recordRows,{onConflict:'id'});if(error)throw new Error(`Activity records: ${error.message}`)}
    persistedIds.records=currentRecordIds;

    const currentChecklistIds=new Set(state.checklists.map(c=>c.id));
    await deleteRemoved('procurement_checklists',persistedIds.checklists,currentChecklistIds);
    const checklistRows=state.checklists.map(c=>({id:c.id,workspace_id:workspaceId,buyer:c.buyer,opportunity:c.opportunity,deadline:c.deadline||null,reviewed_on:c.reviewedOn,source:c.source,created_at:c.createdAt||now,updated_at:now}));
    if(checklistRows.length){const {error}=await supabase.from('procurement_checklists').upsert(checklistRows,{onConflict:'id'});if(error)throw new Error(`Buyer checklists: ${error.message}`)}
    const requirementRows=state.checklists.flatMap(c=>c.requirements.map((r,index)=>({id:r.id,workspace_id:workspaceId,checklist_id:c.id,label:r.label,sort_order:index})));
    const requirementIds=new Set(requirementRows.map(r=>r.id));
    const oldRequirements=await checked(supabase.from('procurement_requirements').select('id').eq('workspace_id',workspaceId),'Existing checklist requirements');
    const staleRequirements=oldRequirements.map(r=>r.id).filter(reqId=>!requirementIds.has(reqId));
    if(staleRequirements.length){const {error}=await supabase.from('procurement_requirements').delete().eq('workspace_id',workspaceId).in('id',staleRequirements);if(error)throw new Error(`Requirement deletion: ${error.message}`)}
    if(requirementRows.length){const {error}=await supabase.from('procurement_requirements').upsert(requirementRows,{onConflict:'id'});if(error)throw new Error(`Checklist requirements: ${error.message}`)}
    const {error:clearMapsError}=await supabase.from('checklist_requirement_documents').delete().eq('workspace_id',workspaceId);
    if(clearMapsError)throw new Error(`Updating requirement mappings: ${clearMapsError.message}`);
    const mappingRows=state.checklists.flatMap(c=>c.requirements.filter(r=>r.documentId).map(r=>({workspace_id:workspaceId,requirement_id:r.id,document_id:r.documentId})));
    if(mappingRows.length){const {error}=await supabase.from('checklist_requirement_documents').upsert(mappingRows,{onConflict:'requirement_id'});if(error)throw new Error(`Requirement mappings: ${error.message}`)}
    persistedIds.checklists=currentChecklistIds;
  }

  async function save(){
    render();setSyncStatus('Saving…');
    saveChain=saveChain.catch(()=>{}).then(syncCloudState).then(()=>{setSyncStatus('Saved');}).catch(error=>{setSyncStatus('Sync error');console.error('ProofPort cloud save failed',error);toast(`Not saved: ${error.message}`);});
    return saveChain;
  }

  await loadCloudState();
  const money=(n)=>new Intl.NumberFormat(undefined,{style:'currency',currency:state.profile.currency||'NGN',maximumFractionDigits:0}).format(Number(n||0));
  const fmtDate=d=>d?new Intl.DateTimeFormat(undefined,{day:'numeric',month:'short',year:'numeric'}).format(new Date(d+'T00:00:00')):'—';
  const escapeHtml=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  function toast(msg){const t=$('#toast');t.textContent=msg;t.classList.add('show');setTimeout(()=>t.classList.remove('show'),2600)}
  function openModal(name){$('#'+name).classList.add('open')}
  function closeModal(name){$('#'+name).classList.remove('open')}
  $$('[data-close]').forEach(b=>b.addEventListener('click',()=>closeModal(b.dataset.close)));
  $$('.modal-backdrop').forEach(m=>m.addEventListener('click',e=>{if(e.target===m)m.classList.remove('open')}));
  function go(page){$$('.page').forEach(p=>p.classList.toggle('active',p.id==='page-'+page));$$('.nav button[data-page]').forEach(b=>b.classList.toggle('active',b.dataset.page===page));$('#crumb-name').textContent=({overview:'Overview',records:'Activity records',vault:'Evidence vault',checklists:'Buyer checklists',passport:'Vendor Passport',settings:'Settings & backup'})[page]||page;window.scrollTo({top:0,behavior:'smooth'});if(page==='passport')renderPassport()}
  $$('.nav button[data-page]').forEach(b=>b.addEventListener('click',()=>go(b.dataset.page)));$$('[data-goto]').forEach(b=>b.addEventListener('click',()=>go(b.dataset.goto)));
  function expiryInfo(doc){return getExpiryInfo(doc,today())}
  function documentStats(){
    const statuses=state.documents.map(expiryInfo);
    return {total:statuses.length,current:statuses.filter(x=>x.key==='current').length,expiring:statuses.filter(x=>x.key==='warn').length,expired:statuses.filter(x=>x.key==='expired').length,unknown:statuses.filter(x=>x.key==='unknown').length,healthy:statuses.filter(x=>x.key==='current'||x.key==='unknown').length};
  }
  function totals(){const inc=state.records.filter(r=>r.type==='income').reduce((a,r)=>a+Number(r.amount),0);const exp=state.records.filter(r=>r.type==='expense').reduce((a,r)=>a+Number(r.amount),0);const backed=state.records.filter(r=>r.documentId).length;return {inc,exp,net:inc-exp,backed,coverage:state.records.length?Math.round(backed/state.records.length*100):0}}
  function badge(r){if(r.documentId)return '<span class="pill doc">▣ Document attached</span>';return '<span class="pill self">◌ Self-reported</span>'}
  function render(){
    const t=totals(),p=state.profile,d=documentStats();
    $('#demo-notice').style.display=(p.name==='Northstar Trading Co.'&&state.records.some(r=>(r.note||'').includes('Sample record')))?'flex':'none';
    $('#welcome-title').textContent=p.name?`Vendor workspace · ${p.name}`:'Get your supplier documents ready.';
    $('#hero-name').textContent=p.name||'One organised supplier profile. Many opportunities.';
    const health=d.total?Math.round(d.current/d.total*100):0;
    $('#hero-coverage').textContent=d.total?health+'%':'—';
    $('#hero-stat-caption').textContent=d.total?`${d.expired} expired · ${d.expiring} expiring soon`:'No vendor documents yet';
    $('#metric-revenue').textContent=d.total;
    $('#metric-expenses').textContent=d.current;
    $('#metric-net').textContent=d.expiring;
    $('#metric-docs').textContent=d.expired;
    $('#metric-records').textContent=`${d.unknown} with no expiry date · ${state.records.length} activity records`;
    $('#coverage-ring').style.setProperty('--coverage',health+'%');
    $('#ring-value').textContent=d.total?health+'%':'—';
    $('#coverage-title').textContent=d.expired?`${d.expired} document${d.expired===1?'':'s'} expired`:d.expiring?`${d.expiring} document${d.expiring===1?'':'s'} need renewal soon`:d.total?'No expired documents detected':'Add your first vendor document';
    $('#coverage-copy').textContent=d.total?`${d.current} current, ${d.expiring} expiring soon, ${d.expired} expired. Documents without an expiry date are not counted as current.`:'Start with company registration, tax, bank and past-project documents that buyers commonly request.';
    const categories=state.documents.map(x=>x.category||'');
    const hasRegistration=categories.some(x=>/registration/i.test(x));
    const hasTax=categories.some(x=>/tax/i.test(x));
    const hasBank=categories.some(x=>/bank/i.test(x));
    const hasPastWork=categories.some(x=>/past project/i.test(x))||state.records.length>0;
    const checks=[['Business profile completed',!!p.name],['Business registration document',hasRegistration],['Tax documentation',hasTax],['Bank reference / capability document',hasBank],['Past-work or transaction history',hasPastWork],['No expired documents',d.expired===0&&d.total>0]];
    $('#readiness-checks').innerHTML=checks.map(([label,ok])=>`<div class="check-row"><span class="check-dot ${ok?'done':''}">${ok?'✓':'·'}</span>${label}</div>`).join('');
    $('#avatar').textContent=(p.name||'PP').split(/\s+/).map(x=>x[0]).join('').slice(0,2).toUpperCase();
    $('#settings-business').textContent=p.name||'Business name not set';$('#settings-sector').textContent=p.sector||'Not set';$('#settings-country').textContent=p.country||'Not set';$('#settings-start').textContent=p.start?fmtDate(p.start):'Not set';
    const recent=[...state.records].sort((a,b)=>b.date.localeCompare(a.date)).slice(0,5);
    $('#recent-activity').innerHTML=recent.length?recent.map(r=>`<div class="activity"><div class="activity-icon ${r.type==='income'?'in':'out'}">${r.type==='income'?'↗':'↘'}</div><div class="activity-main"><b>${escapeHtml(r.description)}</b><span>${escapeHtml(r.party||r.category)} · ${fmtDate(r.date)} ${r.documentId?'· document attached':''}</span></div><div class="activity-amount ${r.type==='income'?'in':'out'}">${r.type==='income'?'+':'−'}${money(r.amount)}</div></div>`).join(''):'<div class="empty"><strong>No activity history yet</strong>Add a completed project, sale or supplier purchase if it helps support your vendor profile.</div>';
    renderRecords();renderVault();renderChecklists();renderPassport();
  }
  function renderRecords(){const q=($('#record-search')?.value||'').toLowerCase(),f=$('#record-filter')?.value||'all';let rows=[...state.records].sort((a,b)=>b.date.localeCompare(a.date)).filter(r=>{const text=[r.description,r.party,r.category,r.reference].join(' ').toLowerCase();return (!q||text.includes(q))&&(f==='all'||(f==='income'&&r.type==='income')||(f==='expense'&&r.type==='expense')||(f==='document'&&r.documentId)||(f==='self'&&!r.documentId))});$('#record-count').textContent=`(${rows.length})`;$('#records-body').innerHTML=rows.map(r=>`<tr><td class="muted">${fmtDate(r.date)}</td><td><b>${escapeHtml(r.description)}</b><div class="muted" style="font-size:9px;margin-top:3px">${escapeHtml(r.party||'No counterparty')}${r.reference?' · '+escapeHtml(r.reference):''}</div></td><td>${escapeHtml(r.category)}</td><td>${badge(r)}</td><td style="font-weight:800;color:${r.type==='income'?'#0a9a79':'#253149'}">${r.type==='income'?'+':'−'}${money(r.amount)}</td><td><button class="btn small" data-delete-record="${r.id}">Remove</button></td></tr>`).join('');$('#records-empty').classList.toggle('hide',rows.length>0);$$('[data-delete-record]').forEach(b=>b.addEventListener('click',()=>deleteRecord(b.dataset.deleteRecord)))}
  async function deleteRecord(rid){const r=state.records.find(x=>x.id===rid);if(!r)return;if(!confirm('Remove this record? This cannot be undone.'))return;if(r.documentId){await fileDelete(r.documentId).catch(()=>{});state.documents=state.documents.filter(d=>d.id!==r.documentId)}state.records=state.records.filter(x=>x.id!==rid);save();toast('Saving record removal…')}
  function renderVault(){
    const docs=[...state.documents].sort((a,b)=>b.createdAt.localeCompare(a.createdAt));
    $('#vault-grid').innerHTML=docs.map(d=>{
      const status=expiryInfo(d);const sizeLabel=d.size<1024?'<1':(d.size/1024).toFixed(0);
      const linked=state.records.find(r=>r.documentId===d.id);
      return `<div class="doc-card"><div class="doc-icon">▤</div><div class="doc-info"><b title="${escapeHtml(d.name)}">${escapeHtml(d.name)}</b><span>${escapeHtml(d.category||'Transaction evidence')} · ${sizeLabel} KB</span><span>${escapeHtml(d.issuer|| (linked?linked.description:'Owner-supplied document'))}</span><span>Issue date: ${d.issueDate?fmtDate(d.issueDate):'Not recorded'} · Expiry: ${d.expiryDate?fmtDate(d.expiryDate):'Not recorded'}</span><span><i class="pill ${status.key==='unknown'?'self':status.key}">${status.label}</i></span><div class="doc-actions"><button class="btn small" data-download-doc="${d.id}">Download</button><button class="btn small" data-delete-doc="${d.id}">Delete</button></div></div></div>`;
    }).join('');
    $('#vault-empty').classList.toggle('hide',docs.length>0);
    $$('[data-download-doc]').forEach(b=>b.addEventListener('click',()=>downloadDoc(b.dataset.downloadDoc)));
    $$('[data-delete-doc]').forEach(b=>b.addEventListener('click',()=>removeDoc(b.dataset.deleteDoc)));
  }
  async function downloadDoc(did){const d=state.documents.find(x=>x.id===did);if(!d||!d.storagePath){toast('The private file is not available yet');return}const {data,error}=await supabase.storage.from(BUCKET).createSignedUrl(d.storagePath,60);if(error){toast(`Could not create private download link: ${error.message}`);return}const a=document.createElement('a');a.href=data.signedUrl;a.download=d.name;a.rel='noopener';a.click()}
  async function removeDoc(did){if(!confirm('Delete this document? The related record will remain but lose its attachment.'))return;await fileDelete(did).catch(()=>{});state.documents=state.documents.filter(x=>x.id!==did);state.records.forEach(r=>{if(r.documentId===did)r.documentId=null});save();toast('Saving document deletion…')}
  function requirementStatus(requirement){
    const doc=state.documents.find(d=>d.id===requirement.documentId);
    if(!doc)return {key:'self',label:'Missing'};
    const status=expiryInfo(doc);
    if(status.key==='expired')return {key:'expired',label:'Linked file · expired'};
    if(status.key==='warn')return {key:'warn',label:'Linked file · expiring soon'};
    if(status.key==='unknown')return {key:'self',label:'Linked file · expiry unknown'};
    return {key:'doc',label:'Linked file · review manually'};
  }
  function renderChecklists(){
    const host=$('#checklist-grid');if(!host)return;
    const docs=[...state.documents].sort((a,b)=>a.name.localeCompare(b.name));
    $('#checklist-count').textContent=`${state.checklists.length} checklist${state.checklists.length===1?'':'s'}`;
    host.innerHTML=[...state.checklists].sort((a,b)=>(b.createdAt||'').localeCompare(a.createdAt||'')).map(c=>{
      const linked=c.requirements.filter(r=>r.documentId&&docs.some(d=>d.id===r.documentId)).length;
      const missing=c.requirements.length-linked;
      const requirementRows=c.requirements.map(r=>{
        const status=requirementStatus(r);
        const options=docs.map(d=>`<option value="${d.id}" ${r.documentId===d.id?'selected':''}>${escapeHtml(d.name)} · ${escapeHtml(d.category||'Uncategorised')}</option>`).join('');
        const linkedDoc=docs.find(d=>d.id===r.documentId);
        return `<div class="requirement-row" style="display:grid;grid-template-columns:minmax(0,1.2fr) minmax(0,1fr) auto;gap:10px;align-items:center;padding:11px 0;border-top:1px solid #eff1f5"><div><b style="font-size:11px">${escapeHtml(r.label)}</b>${linkedDoc?`<small style="display:block;color:var(--muted);font-size:9px;margin-top:4px">${escapeHtml(linkedDoc.name)} · ${escapeHtml(linkedDoc.issuer||'Issuer not recorded')}</small>`:''}</div><select class="field" data-map-requirement data-checklist-id="${c.id}" data-requirement-id="${r.id}"><option value="">Not linked</option>${options}</select><span class="pill ${status.key}">${status.label}</span></div>`;
      }).join('');
      return `<article class="card"><div class="card-head"><div><h3>${escapeHtml(c.buyer)}</h3><p>${escapeHtml(c.opportunity)}${c.deadline?' · Deadline '+fmtDate(c.deadline):''}</p></div><div style="display:flex;gap:6px;flex-wrap:wrap"><button class="btn small" data-print-checklist="${c.id}">Print report</button><button class="btn small danger" data-delete-checklist="${c.id}">Delete</button></div></div><div class="provenance-row"><span>Source / notice</span><b>${escapeHtml(c.source)}</b></div><div class="provenance-row"><span>Requirements checked</span><b>${c.reviewedOn?fmtDate(c.reviewedOn):'Not recorded'}</b></div><div class="provenance-row"><span>Coverage</span><b>${linked}/${c.requirements.length} linked · ${missing} missing</b></div><div style="margin-top:12px"><b style="font-size:11px">Requirement mapping</b>${requirementRows}</div><div class="callout">A linked file is owner-supplied evidence only. Review its contents, date and buyer-specific acceptability before submission.</div></article>`;
    }).join('');
    $('#checklist-empty').classList.toggle('hide',state.checklists.length>0);
    $$('[data-map-requirement]').forEach(el=>el.addEventListener('change',()=>{const c=state.checklists.find(x=>x.id===el.dataset.checklistId);const r=c?.requirements.find(x=>x.id===el.dataset.requirementId);if(!r)return;r.documentId=el.value||null;save();toast('Saving requirement mapping…')}));
    $$('[data-delete-checklist]').forEach(btn=>btn.addEventListener('click',()=>{if(!confirm('Delete this buyer checklist? Your original documents remain in the vault.'))return;state.checklists=state.checklists.filter(x=>x.id!==btn.dataset.deleteChecklist);save();toast('Saving checklist deletion…')}));
    $$('[data-print-checklist]').forEach(btn=>btn.addEventListener('click',()=>printChecklist(btn.dataset.printChecklist)));
  }
  function printChecklist(cid){
    const c=state.checklists.find(x=>x.id===cid);if(!c)return;
    const lines=c.requirements.map((r,i)=>{const doc=state.documents.find(d=>d.id===r.documentId);const status=requirementStatus(r);return `<li><b>${escapeHtml(r.label)}</b><br/>Status: ${escapeHtml(status.label)}${doc?' · File: '+escapeHtml(doc.name)+' · Category: '+escapeHtml(doc.category||'Not recorded'):' '} </li>`}).join('');
    $('#print-sheet').innerHTML=`<div style="font-size:11px;color:#526dff;font-weight:800;letter-spacing:1.4px">PROOFPORT · BUYER READINESS REPORT</div><h1>${escapeHtml(c.buyer)}</h1><p><b>Opportunity:</b> ${escapeHtml(c.opportunity)}<br/><b>Deadline:</b> ${c.deadline?fmtDate(c.deadline):'Not recorded'}<br/><b>Requirements checked:</b> ${c.reviewedOn?fmtDate(c.reviewedOn):'Not recorded'}<br/><b>Source:</b> ${escapeHtml(c.source)}</p><ol>${lines}</ol><div class="notice"><b>Important:</b> This report is a user-generated preparation aid. A linked file is not independently verified, and this report does not establish eligibility or buyer acceptance. Review the current notice and submit all original documents through the buyer's required channel.</div><p style="color:#77839a">Generated locally by ProofPort · ${fmtDate(today())}</p>`;
    document.body.classList.add('print-checklist');
    const cleanup=()=>document.body.classList.remove('print-checklist');
    window.addEventListener('afterprint',cleanup,{once:true});
    window.print();setTimeout(cleanup,1500);
  }
  $('#checklist-form').addEventListener('submit',e=>{
    e.preventDefault();const lines=[...new Set($('#c-requirements').value.split(/\r?\n/).map(x=>x.trim()).filter(Boolean))];
    if(!lines.length){toast('Add at least one requirement');return}
    if(lines.length>50){toast('A checklist can contain up to 50 requirements');return}
    const source=$('#c-source').value.trim(),reviewedOn=$('#c-reviewed').value,deadline=$('#c-deadline').value;
    if(!source||!isValidDateISO(reviewedOn)||deadline&&!isValidDateISO(deadline)){toast('Enter a source reference and valid checked/deadline dates');return}
    state.checklists.push({id:id(),buyer:$('#c-buyer').value.trim().slice(0,160),opportunity:$('#c-opportunity').value.trim().slice(0,200),deadline,reviewedOn,source:source.slice(0,500),createdAt:new Date().toISOString(),requirements:lines.map(label=>({id:id(),label:label.slice(0,220),documentId:null}))});
    $('#checklist-form').reset();$('#c-reviewed').value=today();save();toast('Buyer checklist created');
  });
  $('#checklist-starter').onclick=()=>{$('#c-requirements').value=['CAC incorporation / business registration evidence','Tax clearance / TIN evidence','Bank reference or capability letter','Audited accounts, if required','Pension / ITF / NSITF compliance, if required','Professional licence or sector permit, if required','Insurance / HSE documents, if required','Company profile and key personnel','Evidence of similar past projects'].join('\n');$('#c-reviewed').value=today();if(!$('#c-source').value)$('#c-source').value='Replace with the buyer’s current notice URL / reference';toast('Illustrative list loaded · verify against the live buyer notice')};
  $('#c-reviewed').value=today();
  function renderPassport(){
    const p=state.profile,t=totals(),docs=[...state.documents].sort((a,b)=>(a.category||'').localeCompare(b.category||'')),period=state.records.length?[...state.records].map(r=>r.date).sort():[];
    const first=period[0]?fmtDate(period[0]):'Not recorded',last=period.at(-1)?fmtDate(period.at(-1)):'Not recorded';
    const expiryRows=docs.length?docs.map(d=>{const status=expiryInfo(d);return `<div class="provenance-row"><span>${escapeHtml(d.name)} <small style="color:#77839a">· ${escapeHtml(d.category||'Transaction evidence')}</small></span><b>${status.label}${d.expiryDate?' · '+fmtDate(d.expiryDate):''}</b></div>`}).join(''):'<p>No vendor documents have been added yet.</p>';
    $('#passport-preview').innerHTML=`<div class="passport-cover"><div class="eyebrow">ProofPort · Vendor Passport</div><h2>${escapeHtml(p.name||'Your business name')}</h2><p>${escapeHtml(p.sector||'Business sector not set')} · ${escapeHtml(p.location||p.country||'Location not set')}</p><p style="margin-top:8px">${escapeHtml(p.offering||'Goods / services not provided')}</p><p style="margin-top:16px">Profile generated ${fmtDate(today())}</p></div><div class="passport-section"><h3>Supplier identity</h3><div class="provenance-row"><span>Business / trading name</span><b>${escapeHtml(p.name||'Not provided')}</b></div><div class="provenance-row"><span>Registration reference</span><b>${escapeHtml(p.registrationRef||'Not provided')}</b></div><div class="provenance-row"><span>Goods / services supplied</span><b>${escapeHtml(p.offering||'Not provided')}</b></div><div class="provenance-row"><span>Sector</span><b>${escapeHtml(p.sector||'Not provided')}</b></div><div class="provenance-row"><span>Country / location</span><b>${escapeHtml([p.location,p.country].filter(Boolean).join(', ')||'Not provided')}</b></div><div class="provenance-row"><span>Operating since</span><b>${p.start?fmtDate(p.start):'Not provided'}</b></div><div class="provenance-row"><span>Business contact</span><b>${escapeHtml(p.contact||'Not provided')}</b></div></div><div class="passport-section"><h3>Vendor document index</h3>${expiryRows}<p>The index is a convenience summary. It does not certify that a document is genuine, valid, sufficient or accepted by any buyer. Submit the requested original files separately and confirm each buyer's current requirements.</p></div><div class="passport-section"><h3>Optional trading / project history</h3><div class="provenance-row"><span>Activity records held</span><b>${state.records.length}</b></div><div class="provenance-row"><span>Earliest recorded activity</span><b>${first}</b></div><div class="provenance-row"><span>Latest recorded activity</span><b>${last}</b></div><div class="provenance-row"><span>Recorded revenue</span><b>${money(t.inc)}</b></div><div class="provenance-row"><span>Recorded expenses</span><b>${money(t.exp)}</b></div><p>These amounts come only from records entered by the business owner. They are not audited financial statements or bank-confirmed balances.</p></div><div class="notice"><b>Important notice</b><br/>This Vendor Passport is a user-generated profile and document index. It is not a vendor approval, statutory certificate, procurement prequalification, audit opinion, credit report or guarantee of contract award. A recipient must verify original documents with the relevant issuer and follow its own procurement rules.</div><div style="margin-top:16px;font-size:8px;color:#8b95a6">Generated locally by ProofPort · ${fmtDate(today())} · Reporting currency: ${escapeHtml(p.currency||'NGN')}</div>`;
  }
  function fillProfile(){const p=state.profile;$('#p-name').value=p.name||'';$('#p-registration').value=p.registrationRef||'';$('#p-offering').value=p.offering||'';$('#p-sector').value=p.sector||'Retail & trade';$('#p-country').value=p.country||'Nigeria';$('#p-currency').value=p.currency||'NGN';$('#p-start').value=p.start||'';$('#p-contact').value=p.contact||'';$('#p-location').value=p.location||'';openModal('profile-modal')}
  function fillRecord(){ $('#record-form').reset();$('#r-date').value=today();$('#record-modal-title').textContent='Add business record';openModal('record-modal')}
  $('#record-form').addEventListener('submit',async e=>{e.preventDefault();const amount=Number($('#r-amount').value);if(!Number.isFinite(amount)||amount<=0){toast('Enter a valid amount');return}const file=$('#r-file').files[0];if(file&&file.size>10*1024*1024){toast('Please attach a file smaller than 10 MB');return}let docId=null;if(file){docId=id();try{await filePut(docId,file)}catch(err){toast('Could not prepare the file for upload');return}state.documents.push({id:docId,name:file.name,size:file.size,type:file.type,createdAt:new Date().toISOString()})}state.records.push({id:id(),type:$('#r-type').value,date:$('#r-date').value,amount,category:$('#r-category').value,party:$('#r-party').value.trim(),description:$('#r-description').value.trim(),reference:$('#r-reference').value.trim(),note:$('#r-note').value.trim(),documentId:docId,createdAt:new Date().toISOString()});save();closeModal('record-modal');toast('Saving business record…')});
  function fillDocument(){$('#document-form').reset();openModal('document-modal')}
  $('#document-form').addEventListener('submit',async e=>{
    e.preventDefault();const file=$('#d-file').files[0];
    if(!file){toast('Choose the original document file');return}
    if(file.size>10*1024*1024){toast('Please attach a file smaller than 10 MB');return}
    const issueDate=$('#d-issue-date').value,expiryDate=$('#d-expiry-date').value;
    if(issueDate&&!isValidDateISO(issueDate)||expiryDate&&!isValidDateISO(expiryDate)){toast('Enter valid issue and expiry dates');return}
    if(issueDate&&expiryDate&&expiryDate<issueDate){toast('Expiry date cannot be earlier than issue date');return}
    const docId=id();
    try{await filePut(docId,file)}catch(err){toast('Could not prepare the file for upload');return}
    state.documents.push({id:docId,name:$('#d-name').value.trim().slice(0,180),size:file.size,type:file.type,createdAt:new Date().toISOString(),category:$('#d-category').value,issuer:$('#d-issuer').value.trim().slice(0,160),issueDate,expiryDate,note:$('#d-note').value.trim().slice(0,1000)});
    save();closeModal('document-modal');toast('Saving document to private workspace…');
  });
  $('#profile-form').addEventListener('submit',e=>{e.preventDefault();state.profile={name:$('#p-name').value.trim(),registrationRef:$('#p-registration').value.trim(),offering:$('#p-offering').value.trim(),sector:$('#p-sector').value,country:$('#p-country').value.trim(),currency:$('#p-currency').value,start:$('#p-start').value,contact:$('#p-contact').value.trim(),location:$('#p-location').value.trim()};save();closeModal('profile-modal');toast('Saving supplier profile…')});
  $('#add-record-main').onclick=fillRecord;$('#add-record-page').onclick=fillRecord;$('#vault-upload').onclick=()=>{fillDocument()};$('#passport-edit').onclick=fillProfile;$('#settings-edit').onclick=fillProfile;
  $('#record-search').addEventListener('input',renderRecords);$('#record-filter').addEventListener('change',renderRecords);
  $('#print-passport').onclick=()=>{renderPassport();window.print()};
  function download(name,blob){const url=URL.createObjectURL(blob),a=document.createElement('a');a.href=url;a.download=name;a.click();setTimeout(()=>URL.revokeObjectURL(url),1000)}
  function isValidDateISO(value){if(typeof value!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(value))return false;const date=new Date(value+'T00:00:00Z');return Number.isFinite(date.getTime())&&date.toISOString().slice(0,10)===value}
  async function exportBackup(){
    const payload={format:'proofport-metadata-export-v1',exportedAt:new Date().toISOString(),workspaceId,profile:state.profile,records:state.records,documents:state.documents.map(({storagePath,...metadata})=>metadata),checklists:state.checklists};
    download('proofport-metadata-'+today()+'.json',new Blob([JSON.stringify(payload,null,2)],{type:'application/json'}));
    toast('Workspace metadata exported. Original files remain in private cloud storage.');
  }
  $('#backup-export').onclick=exportBackup;$('#quick-export').onclick=exportBackup;
  function csvCell(value){let text=String(value??'');if(/^[\s]*[=+@-]/.test(text))text="'"+text;return '"'+text.replace(/"/g,'""')+'"'}
  $('#csv-export').onclick=()=>{const rows=[['date','type','amount','currency','category','counterparty','description','reference','document_attached'],...state.records.map(r=>[r.date,r.type,r.amount,state.profile.currency,r.category,r.party,r.description,r.reference,!!r.documentId])];const csv=rows.map(row=>row.map(csvCell).join(',')).join('\r\n');download('proofport-records-'+today()+'.csv',new Blob([csv],{type:'text/csv;charset=utf-8'}));toast('CSV exported')};
  async function clearWorkspace(confirmFirst=true){if(confirmFirst&&!confirm('Delete all ProofPort records, documents and profile data from this workspace? Export metadata first if needed.'))return;for(const d of state.documents)await fileDelete(d.id).catch(()=>{});state={profile:{name:'',registrationRef:'',offering:'',sector:'Retail & trade',country:'Nigeria',currency:'NGN',start:'',contact:'',location:''},records:[],documents:[],checklists:[]};save();toast('Workspace changes queued')};
  $('#reset-data').onclick=()=>clearWorkspace(true);
  // CSV import: supported columns include date, amount, type/direction, description/narration, category, counterparty/party, reference.
  const importBtn=document.createElement('input');importBtn.type='file';importBtn.accept='.csv,text/csv';importBtn.className='hide';document.body.append(importBtn);const importControl=document.createElement('button');importControl.className='btn small';importControl.textContent='↑ Import CSV';$('#csv-export').before(importControl);importControl.onclick=()=>importBtn.click();
  function parseCSV(text){
    const rows=[];let row=[],value='',quoted=false;
    for(let i=0;i<text.length;i++){
      const c=text[i],next=text[i+1];
      if(c==='"'&&quoted&&next==='"'){value+='"';i++}
      else if(c==='"'){quoted=!quoted}
      else if(c===','&&!quoted){row.push(value);value=''}
      else if((c==='\n'||c==='\r')&&!quoted){if(c==='\r'&&next==='\n')i++;row.push(value);if(row.some(x=>x.trim()))rows.push(row);row=[];value=''}
      else value+=c;
    }
    if(quoted)throw new Error('CSV has an unmatched quotation mark');
    row.push(value);if(row.some(x=>x.trim()))rows.push(row);
    if(rows.length>20001)throw new Error('This prototype supports up to 20,000 CSV data rows per import');
    return rows;
  }
  function normaliseImportDate(raw){
    const value=String(raw||'').trim();
    if(isValidDateISO(value))return value;
    const match=value.match(/^(\d{1,2})[\/.-](\d{1,2})[\/.-](\d{4})$/);
    if(!match)return null;
    const day=Number(match[1]),month=Number(match[2]),year=Number(match[3]);
    const iso=`${year}-${String(month).padStart(2,'0')}-${String(day).padStart(2,'0')}`;
    return isValidDateISO(iso)?iso:null; // Slash/dash dates are interpreted as DD/MM/YYYY.
  }
  function importFingerprint(record){
    const normal=value=>String(value||'').trim().toLowerCase().replace(/\s+/g,' ');
    const base=[record.date,record.type,Number(record.amount).toFixed(2)];
    return record.reference?base.concat(normal(record.reference)).join('|'):base.concat(normal(record.party),normal(record.description),normal(record.category)).join('|');
  }
  importBtn.addEventListener('change',async e=>{
    const file=e.target.files[0];if(!file)return;
    try{
      if(file.size>5*1024*1024)throw new Error('CSV file is larger than the 5 MB prototype limit');
      const rows=parseCSV(await file.text());if(rows.length<2)throw new Error('The CSV needs a header and at least one data row');
      const heads=rows.shift().map(x=>x.trim().toLowerCase());
      const find=names=>heads.findIndex(h=>names.includes(h));
      const dateIndex=find(['date','transaction date','value date']),amountIndex=find(['amount','value','total']),typeIndex=find(['type','direction','debit/credit']),descriptionIndex=find(['description','narration','details','memo']),categoryIndex=find(['category']),partyIndex=find(['counterparty','party','customer','supplier']),referenceIndex=find(['reference','ref','transaction reference']),currencyIndex=find(['currency','ccy']);
      if(dateIndex<0||amountIndex<0)throw new Error('Required columns: date and amount. Supported optional columns: type, description, category, counterparty, reference and currency.');
      const currencies=[...new Set(rows.map(row=>(row[currencyIndex]||'').trim().toUpperCase()).filter(Boolean))];
      if(currencies.length>1||currencies.length===1&&currencies[0]!==String(state.profile.currency||'NGN').toUpperCase())throw new Error(`CSV currency (${currencies.join(', ')}) does not match this workspace (${state.profile.currency}). Change the workspace currency or convert the file first.`);
      const existing=new Set(state.records.map(importFingerprint));const candidates=[],suspectedDuplicates=[];let invalid=0;
      for(const row of rows){
        const rawAmount=String(row[amountIndex]||'').replace(/[₦$£€ ,\s]/g,'');const amount=Number(rawAmount);const date=normaliseImportDate(row[dateIndex]);
        if(!date||!Number.isFinite(amount)||amount===0){invalid++;continue}
        const rawType=typeIndex>=0?String(row[typeIndex]||'').trim().toLowerCase():'';
        let type;
        if(/\b(debit|expense|outgoing|withdrawal|withdraw)\b/.test(rawType))type='expense';
        else if(/\b(credit|income|revenue|sale|deposit|received|incoming)\b/.test(rawType))type='income';
        else if(!rawType)type=amount<0?'expense':'income';
        else {invalid++;continue}
        const record={id:id(),type,date,amount:Math.abs(amount),category:categoryIndex>=0&&row[categoryIndex]?String(row[categoryIndex]).slice(0,100):(type==='income'?'Imported revenue':'Imported expense'),party:partyIndex>=0?String(row[partyIndex]||'').slice(0,180):'',description:descriptionIndex>=0&&row[descriptionIndex]?String(row[descriptionIndex]).slice(0,300):'Imported transaction',reference:referenceIndex>=0?String(row[referenceIndex]||'').slice(0,120):'',note:'Imported from CSV. Review against the original statement.',documentId:null,createdAt:new Date().toISOString()};
        const fingerprint=importFingerprint(record);
        if(existing.has(fingerprint))suspectedDuplicates.push(record);else{candidates.push(record);existing.add(fingerprint)}
      }
      if(!candidates.length&&!suspectedDuplicates.length)throw new Error('No valid transactions were found. Check the date, amount and type columns.');
      let finalRecords=candidates;
      if(suspectedDuplicates.length&&confirm(`${suspectedDuplicates.length} likely duplicate transaction(s) match records already in this workspace or elsewhere in the file. Import these possible duplicates too?`))finalRecords=finalRecords.concat(suspectedDuplicates);
      state.records.push(...finalRecords);save();
      toast(`${finalRecords.length} imported · ${suspectedDuplicates.length+(invalid)} skipped or flagged. Review imported rows.`);
    }catch(err){alert('CSV import failed: '+err.message)}finally{e.target.value=''}
  });
  render();
  setSyncStatus('Connected');
  if('serviceWorker' in navigator && location.protocol.startsWith('http'))navigator.serviceWorker.register('./sw.js').catch(()=>{});
};
