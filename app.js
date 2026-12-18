
import { buildAssistantResponse, calculateReadiness, getExpiryInfo, getStoragePath, isAcceptedDocument, suggestDocumentMatches } from './src/domain.js';
import { evaluateChecklistCompletion, normalizeChecklistCompletionRules } from './src/checklist-rules.js';
import { findDuplicateDocument } from './src/document-hash.js';
import { buildRenewalCalendar, buildRenewalTasks, renewalTasksToCsv } from './src/renewals.js';
import { createZipStore, readZipStore } from './src/zip-store.js';
import { csvCell, importFingerprint, normaliseImportDate, parseCSV } from './src/csv-import.js';
import { getPaystackCheckoutErrorMessage } from './src/billing-errors.js';

window.startProofPortApp = async (supabase, user) => {
  const $=s=>document.querySelector(s), $$=s=>[...document.querySelectorAll(s)];
  // Keep a newly selected file in memory only until it reaches private cloud storage.
  const transientFiles=new Map();
  async function filePut(fileId,blob){transientFiles.set(fileId,blob)}
  async function fileGet(fileId){return transientFiles.get(fileId)||null}
  async function fileDelete(fileId){transientFiles.delete(fileId)}
  const documentHashCache=new Map();
  const id=()=>crypto.randomUUID().replaceAll('-','').slice(0,24);
  const today=()=>{const d=new Date();return `${d.getFullYear()}-${String(d.getMonth()+1).padStart(2,'0')}-${String(d.getDate()).padStart(2,'0')}`};
  const blankState=()=>({profile:{name:'',legalName:'',registrationRef:'',offering:'',sector:'Retail & trade',industryCategory:'',country:'Nigeria',state:'',city:'',streetAddress:'',currency:'NGN',start:'',contact:'',contactEmail:'',telephone:'',website:'',identificationDetails:'',logoStoragePath:'',location:''},records:[],documents:[],checklists:[]});
  let state=blankState();
  let workspaceId=null;
  let editingChecklistId=null;
  let saveChain=Promise.resolve();
  const persistedIds={documents:new Set(),records:new Set(),checklists:new Set()};
  let availableWorkspaces=[];
  let activeRole='owner';
  let activePlan={plan_key:'free',status:'free',current_period_end:null};
  let availablePlans=[];
  let recentPaymentAttempts=[];
  let documentVersions=[];
  let notifications=[];
  let notificationPreference={in_app_enabled:true,email_enabled:false,expiry_alert_days:[30,7,0]};
  let renewalCalendarCursor=new Date();
  let passports=[];
  let teamMembers=[];
  let assistantConversations=[];
  let assistantMessages=[];
  let assistantActiveConversationId=null;
  let assistantHasOlderMessages=false;
  let assistantOldestMessageAt=null;
  let assistantBusy=false;
  const selectedAssistantDocumentIds=new Set();

  const BUCKET='proofport-documents';
  const QUARANTINE_BUCKET='proofport-quarantine';
  let retentionPolicy={documents_after_days:null,activity_after_days:null,checklists_after_days:null};
  let retentionSchemaReady=true;
  const setSyncStatus=value=>{const el=$('#sync-status');if(el)el.textContent=value};
  async function uploadScannedFile(file,destinationPath,contentType=file?.type||'',displayName='document'){
    if(!file||!isAcceptedDocument({type:contentType,size:file.size}))throw new Error(displayName+': unsupported file type or file exceeds the 10 MB limit.');
    const quarantinePath=workspaceId+'/_quarantine/'+crypto.randomUUID().replaceAll('-','')+'/'+safeObjectName(file.name||displayName);
    const {error:quarantineError}=await supabase.storage.from(QUARANTINE_BUCKET).upload(quarantinePath,file,{contentType,upsert:false});
    if(quarantineError)throw new Error('Could not stage '+displayName+' for malware scanning: '+quarantineError.message);
    try{
      const {data,error}=await supabase.functions.invoke('proofport-scan-document',{body:{workspaceId,quarantinePath,destinationPath,contentType}});
      if(error||!data?.success||data.status!=='clean'){
        let detail=data?.error||'The malware scanner did not approve this file.';
        if(error){
          try{const body=await error.context?.json();detail=body?.error||detail}catch{}
        }
        throw new Error(detail);
      }
    }catch(error){
      const {error:cleanupError}=await supabase.storage.from(QUARANTINE_BUCKET).remove([quarantinePath]);
      if(cleanupError)console.warn('ProofPort could not remove a failed quarantined upload',cleanupError);
      throw new Error(displayName+' was not saved: '+(error.message||'malware scanning failed'));
    }
  }

  async function inspectDuplicateDocument(file,excludeDocumentId=null){
    for(const doc of state.documents){if(doc.contentSha256)documentHashCache.set(doc.id,doc.contentSha256)}
    return findDuplicateDocument(file,state.documents,async doc=>{
      const transient=await fileGet(doc.id);
      if(transient)return transient;
      if(!doc.storagePath)return null;
      const {data,error}=await supabase.storage.from(BUCKET).download(doc.storagePath);
      if(error||!data)throw new Error(`Could not inspect existing document "${doc.name}": ${error?.message||'private file unavailable'}`);
      return data;
    },documentHashCache,globalThis.crypto,excludeDocumentId,async(doc,hash)=>{
      if(doc.contentSha256===hash)return;
      const {error}=await supabase.from('documents').update({content_sha256:hash}).eq('workspace_id',workspaceId).eq('id',doc.id);
      if(error&&error.code!=='23505')throw new Error(`Could not persist the existing evidence fingerprint: ${error.message}`);
      if(!error)doc.contentSha256=hash;
    });
  }

  async function checked(query,label){const {data,error}=await query;if(error)throw new Error(`${label}: ${error.message}`);return data||[]}
  async function checkedRetentionPolicy(){
    const {data,error}=await supabase.from('proofport_retention_policies')
      .select('documents_after_days,activity_after_days,checklists_after_days,updated_at')
      .eq('workspace_id',workspaceId).limit(1);
    if(error){
      const missing=error.code==='PGRST205'||error.code==='42P01'||/relation .*proofport_retention_policies.* does not exist|could not find the table .*proofport_retention_policies.*schema cache/i.test(error.message||'');
      if(missing){retentionSchemaReady=false;return []}
      throw new Error(`Data retention policy: ${error.message}`);
    }
    retentionSchemaReady=true;
    return data||[];
  }
  async function loadCloudState(){
    const membership=await checked(supabase.from('workspace_members').select('workspace_id,role').eq('user_id',user.id),'Workspace membership');
    if(!membership.length)throw new Error('No supplier workspace is linked to this account. Contact support before adding documents.');
    const memberWorkspaceIds=membership.map(item=>item.workspace_id);
    const workspaceRows=await checked(supabase.from('workspaces').select('id,name').in('id',memberWorkspaceIds),'Supplier businesses');
    const namesById=new Map(workspaceRows.map(item=>[item.id,item.name]));
    availableWorkspaces=membership.map(item=>({id:item.workspace_id,name:namesById.get(item.workspace_id)||'Supplier business',role:item.role}));
    const workspacePreferenceKey=`proofport-active-workspace:${user.id}`;
    const storedWorkspaceId=localStorage.getItem(workspacePreferenceKey);
    const selectedMembership=availableWorkspaces.find(item=>item.id===storedWorkspaceId)||availableWorkspaces[0];
    workspaceId=selectedMembership.id;
    activeRole=selectedMembership.role;
    if(storedWorkspaceId!==workspaceId)localStorage.setItem(workspacePreferenceKey,workspaceId);
    const [subscriptionRows,planRows,paymentRows]=await Promise.all([
      checked(supabase.from('proofport_subscriptions').select('plan_key,status,current_period_end').eq('workspace_id',workspaceId).limit(1),'Workspace plan'),
      checked(supabase.from('proofport_plan_catalog').select('plan_key,display_name,description,amount_minor,currency,billing_period_days,is_active').order('plan_key'),'Plan catalogue'),
      checked(supabase.from('proofport_payment_attempts').select('reference,plan_key,amount_minor,currency,status,created_at,period_end').eq('workspace_id',workspaceId).order('created_at',{ascending:false}).limit(5),'Recent payment attempts'),
    ]);
    activePlan=subscriptionRows[0]||{plan_key:'free',status:'free',current_period_end:null};
    availablePlans=planRows;
    recentPaymentAttempts=paymentRows;
    const [profileRows,docRows,recordRows,checklistRows,requirementRows,mappingRows,reviewRows,reviewEventRows,versionRows,notificationRows,notificationPreferenceRows,passportRows,retentionRows]=await Promise.all([
      checked(supabase.from('supplier_profiles').select('*').eq('workspace_id',workspaceId).limit(1),'Supplier profile'),
      checked(supabase.from('documents').select('*').eq('workspace_id',workspaceId),'Documents'),
      checked(supabase.from('activity_records').select('*').eq('workspace_id',workspaceId),'Activity records'),
      checked(supabase.from('procurement_checklists').select('*').eq('workspace_id',workspaceId),'Buyer checklists'),
      checked(supabase.from('procurement_requirements').select('*').eq('workspace_id',workspaceId).order('sort_order'),'Checklist requirements'),
      checked(supabase.from('checklist_requirement_documents').select('*').eq('workspace_id',workspaceId),'Document mappings'),
      checked(supabase.from('proofport_requirement_reviews').select('*').eq('workspace_id',workspaceId),'Requirement review overrides'),
      checked(supabase.from('proofport_requirement_review_events').select('*').eq('workspace_id',workspaceId).order('created_at',{ascending:false}).limit(100),'Requirement review audit history'),
      checked(supabase.from('proofport_document_versions').select('id,document_id,version_number,storage_path,size_bytes,mime_type,change_note,created_at').eq('workspace_id',workspaceId).order('version_number',{ascending:false}),'Document version history'),
      checked(supabase.from('proofport_notifications').select('*').eq('workspace_id',workspaceId).order('created_at',{ascending:false}).limit(100),'Workspace notifications'),
      checked(supabase.from('proofport_notification_preferences').select('*').eq('workspace_id',workspaceId).eq('user_id',user.id).limit(1),'Notification preferences'),
      checked(supabase.from('proofport_vendor_passports').select('id,passport_number,status,issued_at,revoked_at,revoke_reason,snapshot').eq('workspace_id',workspaceId).order('issued_at',{ascending:false}).limit(20),'Issued Vendor Passports'),
      checkedRetentionPolicy()
    ]);
    const p=profileRows[0]||{};
    const docMap=new Map(docRows.map(d=>[d.id,{id:d.id,name:d.name,size:Number(d.size_bytes),type:d.mime_type,category:d.category,issuer:d.issuer,issueDate:d.issue_date||'',expiryDate:d.expiry_date||'',note:d.note,storagePath:d.storage_path,contentSha256:d.content_sha256||null,versionNumber:Number(d.version_number||1),createdAt:d.created_at}]));
    const mappedByRequirement=new Map(mappingRows.map(m=>[m.requirement_id,m.document_id]));
    const reviewsByRequirement=new Map(reviewRows.map(r=>[r.requirement_id,r]));
    const reviewEventsByRequirement=new Map();
    for(const event of reviewEventRows){if(!reviewEventsByRequirement.has(event.requirement_id))reviewEventsByRequirement.set(event.requirement_id,[]);reviewEventsByRequirement.get(event.requirement_id).push(event)}
    const reqsByChecklist=new Map();
    for(const req of requirementRows){
      if(!reqsByChecklist.has(req.checklist_id))reqsByChecklist.set(req.checklist_id,[]);
      const review=reviewsByRequirement.get(req.id);
      reqsByChecklist.get(req.checklist_id).push({
        id:req.id,label:req.label,documentId:mappedByRequirement.get(req.id)||null,
        isMandatory:req.is_mandatory!==false,validityRule:req.validity_rule||'',
        additionalConditions:req.additional_conditions||'',
        manualOverrideStatus:review?.status||null,manualOverrideReason:review?.reason||'',
        manualReviewedAt:review?.reviewed_at||null,
        reviewHistory:reviewEventsByRequirement.get(req.id)||[]
      });
    }
    state={
      profile:{name:p.business_name||'',legalName:p.legal_name||'',registrationRef:p.registration_ref||'',offering:p.offering||'',sector:p.sector||'Retail & trade',industryCategory:p.industry_category||'',country:p.country||'Nigeria',state:p.state||'',city:p.city||p.location||'',streetAddress:p.street_address||'',currency:p.currency||'NGN',start:p.operating_since||'',contact:p.contact||'',contactEmail:p.contact_email||'',telephone:p.telephone||'',website:p.website||'',identificationDetails:p.identification_details||'',logoStoragePath:p.logo_storage_path||'',location:p.location||p.city||''},
      documents:[...docMap.values()],
      records:recordRows.map(r=>({id:r.id,type:r.record_type,date:r.record_date,amount:Number(r.amount),category:r.category,party:r.counterparty,description:r.description,reference:r.reference,note:r.note,documentId:r.document_id,createdAt:r.created_at})),
      checklists:checklistRows.map(c=>({id:c.id,buyer:c.buyer,opportunity:c.opportunity,description:c.description||'',validityRule:c.validity_rule||'',additionalConditions:c.additional_conditions||'',status:c.status||'draft',deadline:c.deadline||'',reviewedOn:c.reviewed_on,source:c.source,createdAt:c.created_at,completionRules:normalizeChecklistCompletionRules(c),requirements:reqsByChecklist.get(c.id)||[]}))
    };
    documentVersions=versionRows;
    notifications=notificationRows;
    notificationPreference=notificationPreferenceRows[0]||{in_app_enabled:true,email_enabled:false,expiry_alert_days:[30,7,0]};
    passports=passportRows;
    retentionPolicy=retentionRows[0]||{documents_after_days:null,activity_after_days:null,checklists_after_days:null};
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
    const profileRow={id:workspaceId,workspace_id:workspaceId,business_name:state.profile.name||'',legal_name:state.profile.legalName||'',registration_ref:state.profile.registrationRef||'',offering:state.profile.offering||'',sector:state.profile.sector||'Retail & trade',industry_category:state.profile.industryCategory||'',country:state.profile.country||'Nigeria',state:state.profile.state||'',city:state.profile.city||state.profile.location||'',street_address:state.profile.streetAddress||'',currency:state.profile.currency||'NGN',operating_since:state.profile.start||null,contact:state.profile.contact||'',contact_email:state.profile.contactEmail||'',telephone:state.profile.telephone||'',website:state.profile.website||'',identification_details:state.profile.identificationDetails||'',logo_storage_path:state.profile.logoStoragePath||'',location:state.profile.city||state.profile.location||'',updated_at:now};
    const profileWrite=await supabase.from('supplier_profiles').upsert(profileRow,{onConflict:'workspace_id'});
    if(profileWrite.error)throw new Error(`Supplier profile: ${profileWrite.error.message}`);

    const currentDocIds=new Set(state.documents.map(d=>d.id));
    const removedDocIds=[...persistedIds.documents].filter(docId=>!currentDocIds.has(docId));
    if(removedDocIds.length){
      const [oldDocs,oldVersions]=await Promise.all([
        checked(supabase.from('documents').select('id,storage_path').eq('workspace_id',workspaceId).in('id',removedDocIds),'Removed document lookup'),
        checked(supabase.from('proofport_document_versions').select('storage_path').eq('workspace_id',workspaceId).in('document_id',removedDocIds),'Removed document versions')
      ]);
      const paths=[...new Set([...oldDocs.map(d=>d.storage_path),...oldVersions.map(v=>v.storage_path)].filter(Boolean))];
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
          await uploadScannedFile(file,path,mime,doc.name);
          newlyUploaded.push({doc,path});
          doc.storagePath=path;doc.type=mime;doc.size=file.size;
        }
        documentRows.push({id:doc.id,workspace_id:workspaceId,name:doc.name,size_bytes:Number(doc.size||0),mime_type:doc.type||'application/pdf',category:doc.category||'Other',issuer:doc.issuer||'',issue_date:doc.issueDate||null,expiry_date:doc.expiryDate||null,note:doc.note||'',storage_path:path,content_sha256:doc.contentSha256||documentHashCache.get(doc.id)||null,created_at:doc.createdAt||now,updated_at:now});
      }
      if(documentRows.length){
        const {error}=await supabase.from('documents').upsert(documentRows,{onConflict:'id'});
        if(error){if(error.code==='23505'&&String(error.message||'').includes('content_sha256'))throw new Error('Another workspace member uploaded this exact file at the same time. Refresh the evidence vault and use the existing document.');throw new Error(`Document metadata: ${error.message}`)}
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
    const checklistRows=state.checklists.map(c=>{const rules=normalizeChecklistCompletionRules(c.completionRules);return {id:c.id,workspace_id:workspaceId,buyer:c.buyer,opportunity:c.opportunity,description:c.description||'',validity_rule:c.validityRule||'',additional_conditions:c.additionalConditions||'',minimum_completion_percent:rules.minimumCompletionPercent,include_optional_requirements:rules.includeOptionalRequirements,allow_expiring_soon:rules.allowExpiringSoon,status:c.status||'draft',deadline:c.deadline||null,reviewed_on:c.reviewedOn,source:c.source,created_at:c.createdAt||now,updated_at:now}});
    if(checklistRows.length){const {error}=await supabase.from('procurement_checklists').upsert(checklistRows,{onConflict:'id'});if(error)throw new Error(`Buyer checklists: ${error.message}`)}
    const requirementRows=state.checklists.flatMap(c=>c.requirements.map((r,index)=>({id:r.id,workspace_id:workspaceId,checklist_id:c.id,label:r.label,sort_order:index,is_mandatory:r.isMandatory!==false,validity_rule:r.validityRule||c.validityRule||'',additional_conditions:r.additionalConditions||c.additionalConditions||''})));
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
    if(activeRole==='viewer'){toast('This workspace is read-only for your role.');return Promise.resolve()}
    render();setSyncStatus('Saving…');
    saveChain=saveChain.catch(()=>{}).then(syncCloudState).then(()=>{setSyncStatus('Saved');}).catch(error=>{setSyncStatus('Sync error');console.error('ProofPort cloud save failed',error);toast(`Not saved: ${error.message}`);});
    return saveChain;
  }

  await loadCloudState();
  const money=(n)=>new Intl.NumberFormat(undefined,{style:'currency',currency:state.profile.currency||'NGN',maximumFractionDigits:0}).format(Number(n||0));
  const fmtDate=d=>d?new Intl.DateTimeFormat(undefined,{day:'numeric',month:'short',year:'numeric'}).format(new Date(d+'T00:00:00')):'—';
  const escapeHtml=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  function toast(msg){const t=$('#toast');t.textContent=msg;t.classList.add('show');setTimeout(()=>t.classList.remove('show'),2600)}
  function assistantMessageDate(value){
    if(!value)return '';
    const date=new Date(value);
    return Number.isNaN(date.getTime())?'':date.toLocaleString(undefined,{month:'short',day:'numeric',hour:'numeric',minute:'2-digit'});
  }
  function renderAssistantHistory(){
    const host=$('#assistant-history-list');
    if(!host)return;
    host.replaceChildren();
    if(!assistantConversations.length){
      const empty=document.createElement('div');
      empty.className='assistant-history-empty';
      empty.textContent='Your saved conversations will appear here.';
      host.append(empty);
      return;
    }
    for(const conversation of assistantConversations){
      const button=document.createElement('button');
      button.type='button';
      button.className='assistant-history-item'+(conversation.id===assistantActiveConversationId?' active':'');
      button.setAttribute('aria-current',conversation.id===assistantActiveConversationId?'true':'false');
      const title=document.createElement('span');
      title.className='assistant-history-title';
      title.textContent=conversation.title||'New conversation';
      const date=document.createElement('small');
      date.textContent=assistantMessageDate(conversation.updated_at||conversation.created_at);
      button.append(title,date);
      button.addEventListener('click',()=>openAssistantConversation(conversation.id).catch(error=>toast('Could not open conversation: '+error.message)));
      host.append(button);
    }
  }
  function renderAssistantDocumentPicker(){
    const host=$('#assistant-document-picker');
    if(!host)return;
    host.replaceChildren();
    if(!state.documents.length){
      const empty=document.createElement('p');
      empty.className='footer-note';
      empty.textContent='No workspace documents are available yet.';
      host.append(empty);
      return;
    }
    const supported=new Set([
      'application/pdf',
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'text/csv'
    ]);
    for(const doc of state.documents){
      const row=document.createElement('label');
      row.className='assistant-document-option';
      const checkbox=document.createElement('input');
      checkbox.type='checkbox';
      checkbox.value=doc.id;
      checkbox.checked=selectedAssistantDocumentIds.has(doc.id);
      checkbox.disabled=!supported.has(doc.type);
      checkbox.addEventListener('change',()=>{
        if(checkbox.checked){
          if(selectedAssistantDocumentIds.size>=4){
            checkbox.checked=false;
            toast('Select no more than four documents for one AI review.');
            return;
          }
          selectedAssistantDocumentIds.add(doc.id);
        }else selectedAssistantDocumentIds.delete(doc.id);
        const note=$('#assistant-document-selection-note');
        if(note)note.textContent=selectedAssistantDocumentIds.size
          ?selectedAssistantDocumentIds.size+' selected · only these files will be scanned, extracted and shared with Groq for this message.'
          :'No file contents selected. Groq receives workspace metadata and your conversation only.';
      });
      const details=document.createElement('span');
      details.className='assistant-document-option-copy';
      const name=document.createElement('strong');
      name.textContent=doc.name||'Untitled document';
      const meta=document.createElement('small');
      meta.textContent=(doc.category||'Uncategorised')+' · '+(doc.type||'unknown type')+(supported.has(doc.type)?'':' · text extraction unavailable');
      details.append(name,meta);
      row.append(checkbox,details);
      host.append(row);
    }
    const note=$('#assistant-document-selection-note');
    if(note)note.textContent=selectedAssistantDocumentIds.size
      ?selectedAssistantDocumentIds.size+' selected · only these files will be scanned, extracted and shared with Groq for this message.'
      :'No file contents selected. Groq receives workspace metadata and your conversation only.';
  }
  function renderAssistantMessages(){
    const host=$('#assistant-messages');
    if(!host)return;
    host.replaceChildren();
    if(!assistantMessages.length){
      const empty=document.createElement('div');
      empty.className='assistant-chat-empty';
      const title=document.createElement('strong');
      title.textContent='What are we working on today?';
      const hint=document.createElement('p');
      hint.textContent='Ask a question, prepare a procurement document, review missing evidence, or continue a previous task. Your conversation is saved automatically.';
      empty.append(title,hint);
      host.append(empty);
    }else{
      for(const message of assistantMessages){
        const article=document.createElement('article');
        article.className='assistant-message '+(message.role==='user'?'user':'assistant');
        const header=document.createElement('div');
        header.className='assistant-message-label';
        header.textContent=message.role==='user'?'You':'ProofPort assistant';
        const body=document.createElement('div');
        body.className='assistant-message-content';
        body.textContent=message.content||'';
        article.append(header,body);
        host.append(article);
      }
    }
    const selected=assistantConversations.find(item=>item.id===assistantActiveConversationId);
    const title=$('#assistant-chat-title');
    if(title)title.textContent=selected?.title||'New conversation';
    const older=$('#assistant-load-older');
    if(older)older.hidden=!assistantHasOlderMessages;
    host.scrollTop=host.scrollHeight;
  }
  async function refreshAssistantConversations(){
    const {data,error}=await supabase.from('proofport_ai_conversations')
      .select('id,title,created_at,updated_at,last_message_at')
      .eq('workspace_id',workspaceId)
      .eq('created_by',user.id)
      .order('updated_at',{ascending:false})
      .limit(50);
    if(error)throw new Error(error.message);
    assistantConversations=data||[];
    renderAssistantHistory();
  }
  async function openAssistantConversation(conversationId){
    const selected=assistantConversations.find(item=>item.id===conversationId);
    if(!selected)throw new Error('This conversation is no longer available in the current workspace.');
    assistantActiveConversationId=conversationId;
    const {data,error}=await supabase.from('proofport_ai_messages')
      .select('id,role,content,created_at')
      .eq('workspace_id',workspaceId)
      .eq('conversation_id',conversationId)
      .order('created_at',{ascending:false})
      .limit(100);
    if(error)throw new Error(error.message);
    assistantMessages=(data||[]).reverse();
    assistantHasOlderMessages=(data||[]).length===100;
    assistantOldestMessageAt=assistantMessages[0]?.created_at||null;
    renderAssistantHistory();
    renderAssistantMessages();
    const mode=$('#assistant-mode');
    if(mode)mode.textContent='Saved conversation · ready to continue';
  }
  async function loadOlderAssistantMessages(){
    if(!assistantActiveConversationId||!assistantHasOlderMessages||!assistantOldestMessageAt)return;
    const button=$('#assistant-load-older');
    if(button)button.disabled=true;
    try{
      const {data,error}=await supabase.from('proofport_ai_messages')
        .select('id,role,content,created_at')
        .eq('workspace_id',workspaceId)
        .eq('conversation_id',assistantActiveConversationId)
        .lt('created_at',assistantOldestMessageAt)
        .order('created_at',{ascending:false})
        .limit(100);
      if(error)throw error;
      const older=(data||[]).reverse();
      assistantMessages=[...older,...assistantMessages];
      assistantHasOlderMessages=(data||[]).length===100;
      assistantOldestMessageAt=assistantMessages[0]?.created_at||null;
      renderAssistantMessages();
    }catch(error){
      toast('Earlier messages could not be loaded: '+error.message);
    }finally{
      if(button)button.disabled=false;
    }
  }
  function startNewAssistantConversation(){
    assistantActiveConversationId=null;
    assistantMessages=[];
    assistantHasOlderMessages=false;
    assistantOldestMessageAt=null;
    selectedAssistantDocumentIds.clear();
    renderAssistantDocumentPicker();
    renderAssistantHistory();
    renderAssistantMessages();
    const mode=$('#assistant-mode');
    if(mode)mode.textContent='New conversation · messages save when you send';
    $('#assistant-question')?.focus();
  }
  async function sendAssistantMessage(event){
    event.preventDefault();
    if(assistantBusy)return;
    const question=$('#assistant-question').value.trim();
    if(question.length<3){toast('Write at least 3 characters before sending.');return}
    if(question.length>8000){toast('A message can contain up to 8,000 characters.');return}
    const selectedDocumentIds=[...selectedAssistantDocumentIds];
    if(selectedDocumentIds.length>4){toast('Select no more than four documents for one AI review.');return}
    selectedAssistantDocumentIds.clear();
    renderAssistantDocumentPicker();
    const submit=$('#assistant-submit');
    const mode=$('#assistant-mode');
    const previousConversationId=assistantActiveConversationId;
    const pendingId='pending-'+Date.now();
    assistantMessages.push({id:pendingId,role:'user',content:question});
    $('#assistant-question').value='';
    renderAssistantMessages();
    assistantBusy=true;
    submit.disabled=true;
    submit.textContent='Sending…';
    if(mode)mode.textContent='Saving message and continuing your conversation…';
    try{
      const {data,error}=await supabase.functions.invoke('procurement-assistant',{
        body:{workspaceId,question,conversationId:assistantActiveConversationId,documentIds:selectedDocumentIds}
      });
      if(error){
        let message=error.message||'The assistant could not complete your request.';
        try{
          const response=error.context?.clone?.();
          if(response){
            const details=await response.json();
            if(details?.conversationId)assistantActiveConversationId=details.conversationId;
            if(details?.error)message=details.error;
          }
        }catch{}
        throw new Error(message);
      }
      if(!data?.answer||!data?.conversationId)throw new Error(data?.error||'The assistant returned an incomplete response.');
      assistantActiveConversationId=data.conversationId;
      await refreshAssistantConversations();
      await openAssistantConversation(data.conversationId);
      if(mode)mode.textContent='Saved conversation · Groq AI · '+(selectedDocumentIds.length?selectedDocumentIds.length+' selected document(s) analysed':'workspace metadata only');
    }catch(error){
      if(assistantActiveConversationId){
        try{
          await refreshAssistantConversations();
          await openAssistantConversation(assistantActiveConversationId);
        }catch{
          assistantMessages=assistantMessages.filter(message=>message.id!==pendingId);
          renderAssistantMessages();
        }
      }else{
        assistantMessages=assistantMessages.filter(message=>message.id!==pendingId);
        renderAssistantMessages();
      }
      if(mode)mode.textContent='Message not completed · '+(error.message||'Please try again');
      toast(error.message||'The assistant could not complete your request.');
      if(!previousConversationId&&assistantActiveConversationId===null)$('#assistant-question').value=question;
    }finally{
      assistantBusy=false;
      submit.disabled=false;
      submit.textContent='Send message';
    }
  }

  $('#assistant-test-connection')?.addEventListener('click',async()=>{
    const button=$('#assistant-test-connection');
    const mode=$('#assistant-mode');
    button.disabled=true;
    const previous=button.textContent;
    button.textContent='Testing Groq…';
    if(mode)mode.textContent='Sending a minimal connection check. No workspace files or conversation text will be sent.';
    try{
      const {data,error}=await supabase.functions.invoke('procurement-assistant',{body:{workspaceId,testConnection:true}});
      if(error||!data?.success||data.provider!=='groq'||data.responseReceived!==true||data.responseVerified!==true){
        let message=data?.error||error?.message||'Groq did not return a valid response.';
        if(error){try{const details=await error.context?.clone?.().json();message=details?.error||message}catch{}}
        throw new Error(message);
      }
      if(mode)mode.textContent='Groq connection verified · '+data.model+' · '+data.latencyMs+' ms';
      toast('Groq returned a live response successfully.');
    }catch(error){
      if(mode)mode.textContent='Groq connection test failed · '+(error.message||'Please retry');
      toast(error.message||'Groq connection test failed.');
    }finally{
      button.disabled=false;
      button.textContent=previous;
    }
  });
  function openModal(name){$('#'+name).classList.add('open')}
  function closeModal(name){$('#'+name).classList.remove('open')}
  $$('[data-close]').forEach(b=>b.addEventListener('click',()=>closeModal(b.dataset.close)));
  $$('.modal-backdrop').forEach(m=>m.addEventListener('click',e=>{if(e.target===m)m.classList.remove('open')}));
  function go(page){$$('.page').forEach(p=>p.classList.toggle('active',p.id==='page-'+page));$$('.nav button[data-page]').forEach(b=>b.classList.toggle('active',b.dataset.page===page));$('#crumb-name').textContent=({overview:'Overview',records:'Activity records',vault:'Evidence vault',checklists:'Buyer checklists',passport:'Vendor Passport',assistant:'Procurement assistant',notifications:'Notifications',billing:'Plans & billing',settings:'Settings & backup',help:'Help & support'})[page]||page;window.scrollTo({top:0,behavior:'smooth'});if(page==='assistant')refreshAssistantConversations().then(()=>{if(assistantActiveConversationId&&assistantConversations.some(item=>item.id===assistantActiveConversationId))return openAssistantConversation(assistantActiveConversationId);if(assistantConversations.length)return openAssistantConversation(assistantConversations[0].id)}).catch(error=>toast('Conversation history unavailable: '+error.message));if(page==='passport')renderPassport();if(page==='notifications'){renderRenewalCalendar();refreshNotifications().catch(error=>toast(error.message));}if(page==='settings'&&['owner','admin'].includes(activeRole))refreshTeamMembers().catch(error=>toast(error.message));if(page==='billing')renderBilling()}
  $$('.nav button[data-page]').forEach(b=>b.addEventListener('click',()=>go(b.dataset.page)));$$('[data-goto]').forEach(b=>b.addEventListener('click',()=>go(b.dataset.goto)));
  $('#onboarding-steps')?.addEventListener('click',event=>{const button=event.target.closest('[data-goto]');if(button)go(button.dataset.goto)});
  function expiryInfo(doc){return getExpiryInfo(doc,today())}
  function documentStats(){
    const statuses=state.documents.map(expiryInfo);
    return {total:statuses.length,current:statuses.filter(x=>x.key==='current').length,expiring:statuses.filter(x=>x.key==='warn').length,expired:statuses.filter(x=>x.key==='expired').length,unknown:statuses.filter(x=>x.key==='unknown').length,healthy:statuses.filter(x=>x.key==='current'||x.key==='unknown').length};
  }
  function totals(){const inc=state.records.filter(r=>r.type==='income').reduce((a,r)=>a+Number(r.amount),0);const exp=state.records.filter(r=>r.type==='expense').reduce((a,r)=>a+Number(r.amount),0);const backed=state.records.filter(r=>r.documentId).length;return {inc,exp,net:inc-exp,backed,coverage:state.records.length?Math.round(backed/state.records.length*100):0}}
  function badge(r){if(r.documentId)return '<span class="pill doc">▣ Document attached</span>';return '<span class="pill self">◌ Self-reported</span>'}
  function render(){
    const t=totals(),p=state.profile,d=documentStats(),readiness=calculateReadiness(p,state.documents,state.checklists,today());
    $('#demo-notice').style.display=(p.name==='Northstar Trading Co.'&&state.records.some(r=>(r.note||'').includes('Sample record')))?'flex':'none';
    $('#welcome-title').textContent=p.name?`Vendor workspace · ${p.name}`:'Get your supplier documents ready.';
    $('#hero-name').textContent=p.name||'One organised supplier profile. Many opportunities.';
    $('#hero-coverage').textContent=readiness.score+'%';
    $('#hero-stat-caption').textContent=`${readiness.band} · ${d.expired} expired · ${d.expiring} expiring soon`;
    $('#metric-revenue').textContent=d.total;
    $('#metric-expenses').textContent=`${readiness.missingEvidence.length}/5`;
    $('#metric-net').textContent=d.expiring;
    $('#metric-docs').textContent=d.expired;
    $('#metric-records').textContent=`${d.unknown} without expiry dates · ${state.checklists.length} buyer checklist(s)`;
    $('#coverage-ring').style.setProperty('--coverage',readiness.score+'%');
    $('#ring-value').textContent=readiness.score+'%';
    $('#coverage-title').textContent=readiness.band;
    $('#coverage-copy').textContent=`Profile ${readiness.profileScore}/20 · core evidence ${readiness.evidenceScore}/45 · document freshness ${readiness.freshnessScore}/20${readiness.checklistScore===null?' · buyer-specific scoring begins when you add a checklist':` · buyer requirements ${readiness.checklistScore}/15`}`;
    const checks=[
      ['Supplier profile completed',readiness.missingProfile.length===0],
      ['Five core evidence categories',readiness.missingEvidence.length===0],
      ['No expired documents',d.total>0&&d.expired===0],
      ['Expiry dates recorded',d.total>0&&d.unknown===0],
      ['Buyer requirements mapped',state.checklists.length>0&&readiness.checklistGaps.length===0],
    ];
    $('#readiness-checks').innerHTML=checks.map(([label,ok])=>`<div class="check-row"><span class="check-dot ${ok?'done':''}">${ok?'✓':'·'}</span>${label}</div>`).join('');
    const detail=$('#readiness-details');
    if(detail)detail.textContent=readiness.actions.slice(0,3).join(' ' )||'Your saved supplier profile and current documents are in good shape. Recheck the buyer’s latest notice before submission.';
    const onboarding=[['Set up business profile',!!(p.name&&p.registrationRef&&p.offering),'settings'],['Add core evidence',state.documents.length>0,'vault'],['Prepare for a buyer',state.checklists.length>0,'checklists']];
    const completed=onboarding.filter(item=>item[1]).length;
    const progress=$('#onboarding-progress');
    if(progress)progress.textContent=`${completed}/3 steps completed · ${completed===3?'Your first supplier setup is complete.':'Complete these steps to build a stronger supplier record.'}`;
    const onboardingHost=$('#onboarding-steps');
    if(onboardingHost)onboardingHost.innerHTML=onboarding.map(([label,done,page],i)=>`<div class="onboarding-step"><b>${done?'✓ ':String(i+1).padStart(2,'0')+' · '}${label}</b><span>${done?'Completed':'Recommended next step'}</span><button class="btn small" data-goto="${page}" style="margin-top:9px">${done?'Review':'Continue'}</button></div>`).join('');

    $('#avatar').textContent=(p.name||'PP').split(/\s+/).map(x=>x[0]).join('').slice(0,2).toUpperCase();
    $('#settings-business').textContent=p.name||'Business name not set';$('#settings-sector').textContent=p.sector||'Not set';$('#settings-country').textContent=p.country||'Not set';$('#settings-start').textContent=p.start?fmtDate(p.start):'Not set';
    renderRetentionSettings();
    const recent=[...state.records].sort((a,b)=>b.date.localeCompare(a.date)).slice(0,5);
    $('#recent-activity').innerHTML=recent.length?recent.map(r=>`<div class="activity"><div class="activity-icon ${r.type==='income'?'in':'out'}">${r.type==='income'?'↗':'↘'}</div><div class="activity-main"><b>${escapeHtml(r.description)}</b><span>${escapeHtml(r.party||r.category)} · ${fmtDate(r.date)} ${r.documentId?'· document attached':''}</span></div><div class="activity-amount ${r.type==='income'?'in':'out'}">${r.type==='income'?'+':'−'}${money(r.amount)}</div></div>`).join(''):'<div class="empty"><strong>No activity history yet</strong>Add a completed project, sale or supplier purchase if it helps support your vendor profile.</div>';
    renderRecords();renderVault();renderChecklists();renderPassport();renderIssuedPassports();renderNotifications();renderRenewalCalendar();renderWorkspaceControls();renderTeamMembers();renderBilling();
  }
  function renderRecords(){const q=($('#record-search')?.value||'').toLowerCase(),f=$('#record-filter')?.value||'all';let rows=[...state.records].sort((a,b)=>b.date.localeCompare(a.date)).filter(r=>{const text=[r.description,r.party,r.category,r.reference].join(' ').toLowerCase();return (!q||text.includes(q))&&(f==='all'||(f==='income'&&r.type==='income')||(f==='expense'&&r.type==='expense')||(f==='document'&&r.documentId)||(f==='self'&&!r.documentId))});$('#record-count').textContent=`(${rows.length})`;$('#records-body').innerHTML=rows.map(r=>`<tr><td class="muted">${fmtDate(r.date)}</td><td><b>${escapeHtml(r.description)}</b><div class="muted" style="font-size:9px;margin-top:3px">${escapeHtml(r.party||'No counterparty')}${r.reference?' · '+escapeHtml(r.reference):''}</div></td><td>${escapeHtml(r.category)}</td><td>${badge(r)}</td><td style="font-weight:800;color:${r.type==='income'?'#0a9a79':'#253149'}">${r.type==='income'?'+':'−'}${money(r.amount)}</td><td><button class="btn small" data-delete-record="${r.id}">Remove</button></td></tr>`).join('');$('#records-empty').classList.toggle('hide',rows.length>0);$$('[data-delete-record]').forEach(b=>b.addEventListener('click',()=>deleteRecord(b.dataset.deleteRecord)))}
  async function deleteRecord(rid){const r=state.records.find(x=>x.id===rid);if(!r)return;if(!confirm('Remove this record? The supporting file will remain in the document vault.'))return;state.records=state.records.filter(x=>x.id!==rid);save();toast('Saving record removal…')}
  function renderVault(){
    const allDocs=[...state.documents].sort((a,b)=>b.createdAt.localeCompare(a.createdAt));
    const stats={expired:0,warn:0,unknown:0,current:0};
    allDocs.forEach(doc=>{const key=expiryInfo(doc).key;if(stats[key]!==undefined)stats[key]++});
    const summary=$('#vault-expiry-summary');
    if(summary)summary.innerHTML=[
      ['Current',stats.current,'current'],['Renew within 30 days',stats.warn,'warn'],['Expired',stats.expired,'expired'],['Date not recorded',stats.unknown,'self']
    ].map(([label,value,key])=>`<div class="metric"><div class="metric-top">${label}</div><strong>${value}</strong><small class="${key==='current'?'good':''}">${key==='expired'?'Action required':key==='warn'?'Renewal window':key==='unknown'?'Check source date':'More than 30 days left'}</small></div>`).join('');
    const query=($('#vault-search')?.value||'').trim().toLowerCase();
    const filter=$('#vault-status')?.value||'all';
    const docs=allDocs.filter(doc=>{
      const status=expiryInfo(doc).key;
      const text=[doc.name,doc.category,doc.issuer,doc.note].join(' ').toLowerCase();
      return (!query||text.includes(query))&&(filter==='all'||(filter==='needs-action'&&(status==='expired'||status==='warn'))||(filter===status));
    });
    $('#vault-grid').innerHTML=docs.map(d=>{
      const status=expiryInfo(d);const sizeLabel=d.size<1024?'<1':(d.size/1024).toFixed(0);
      const linked=state.records.find(r=>r.documentId===d.id);
      const canDelete=['owner','admin'].includes(activeRole);
      const canEdit=['owner','admin','member'].includes(activeRole);
      return `<div class="doc-card" data-doc-id="${escapeHtml(d.id)}"><div class="doc-icon">▤</div><div class="doc-info"><b title="${escapeHtml(d.name)}">${escapeHtml(d.name)}</b><span>${escapeHtml(d.category||'Other evidence')} · ${sizeLabel} KB · Version ${d.versionNumber||1}</span><span>${escapeHtml(d.issuer|| (linked?linked.description:'Owner-supplied document'))}</span><span>Issue date: ${d.issueDate?fmtDate(d.issueDate):'Not recorded'} · Expiry: ${d.expiryDate?fmtDate(d.expiryDate):'Not recorded'}</span><span><i class="pill ${status.key==='unknown'?'self':status.key}">${status.label}</i></span><div class="doc-actions"><button class="btn small" data-download-doc="${d.id}">Download</button><button class="btn small" data-doc-versions="${d.id}">Version history</button>${canEdit?`<button class="btn small" data-new-doc-version="${d.id}">Upload version</button>`:''}${canDelete?`<button class="btn small" data-delete-doc="${d.id}">Delete</button>`:''}</div></div></div>`;
    }).join('');
    $('#vault-empty').classList.toggle('hide',docs.length>0);
    $$('[data-download-doc]').forEach(b=>b.addEventListener('click',()=>downloadDoc(b.dataset.downloadDoc)));
    $$('[data-doc-versions]').forEach(b=>b.addEventListener('click',()=>showDocumentVersions(b.dataset.docVersions)));
    $$('[data-new-doc-version]').forEach(b=>b.addEventListener('click',()=>chooseDocumentVersionFile(b.dataset.newDocVersion)));
    $$('[data-delete-doc]').forEach(b=>b.addEventListener('click',()=>removeDoc(b.dataset.deleteDoc)));
  }
  function safeObjectName(value){
    return String(value||'document').normalize('NFKD').replace(/[^a-zA-Z0-9._-]+/g,'-').replace(/^[.-]+|[.-]+$/g,'').slice(0,100)||'document';
  }
  async function refreshDocumentVersions(){
    documentVersions=await checked(supabase.from('proofport_document_versions')
      .select('id,document_id,version_number,storage_path,size_bytes,mime_type,change_note,created_at')
      .eq('workspace_id',workspaceId).order('version_number',{ascending:false}),'Document version history');
  }
  async function uploadDocumentVersion(documentId,file){
    if(!['owner','admin','member'].includes(activeRole))throw new Error('Your workspace role cannot upload a document version.');
    const doc=state.documents.find(item=>item.id===documentId);
    if(!doc)throw new Error('The document no longer exists in this workspace.');
    if(!isAcceptedDocument({type:file.type,size:file.size}))throw new Error('Use a supported PDF, JPEG, PNG, DOCX, XLSX or CSV file no larger than 10 MB.');
    const inspection=await inspectDuplicateDocument(file,documentId);
    if(inspection.duplicate)throw new Error(`This file already exists as "${inspection.duplicate.name}" in this workspace.`);
    const path=`${workspaceId}/${documentId}/versions/${crypto.randomUUID().replaceAll('-','')}-${safeObjectName(file.name||doc.name)}`;
    await uploadScannedFile(file,path,file.type,doc.name+' version');
    const previous={storagePath:doc.storagePath,size:doc.size,type:doc.type};
    const {error:updateError}=await supabase.from('documents').update({
      storage_path:path,size_bytes:file.size,mime_type:file.type,content_sha256:inspection.hash,updated_at:new Date().toISOString()
    }).eq('workspace_id',workspaceId).eq('id',documentId);
    if(updateError){
      await supabase.storage.from(BUCKET).remove([path]).catch(()=>{});
      if(updateError.code==='23505'&&String(updateError.message||'').includes('content_sha256'))throw new Error('Another workspace member added this exact file while you were updating it. Refresh the evidence vault and use the existing document.');
      throw new Error(`Document version could not be recorded: ${updateError.message}`);
    }
    doc.storagePath=path;doc.size=file.size;doc.type=file.type;doc.contentSha256=inspection.hash;
    documentHashCache.set(documentId,inspection.hash);
    try{
      await refreshDocumentVersions();
      const latest=documentVersions.filter(row=>row.document_id===doc.id).sort((a,b)=>b.version_number-a.version_number)[0];
      if(latest)doc.versionNumber=Number(latest.version_number);
    }catch(error){console.error('Could not refresh document version history',error)}
    renderVault();
    toast('New document version saved. Previous originals remain in private storage.');
    return previous;
  }
  function chooseDocumentVersionFile(documentId){
    const input=document.createElement('input');input.type='file';
    input.accept='.pdf,.jpg,.jpeg,.png,.docx,.xlsx,.csv';
    input.addEventListener('change',async()=>{
      const file=input.files?.[0];if(!file)return;
      try{await uploadDocumentVersion(documentId,file)}
      catch(error){toast(error.message||'Document version upload failed')}
      finally{input.remove()}
    },{once:true});
    input.click();
  }
  async function showDocumentVersions(documentId){
    const doc=state.documents.find(item=>item.id===documentId);if(!doc)return;
    await refreshDocumentVersions();
    const rows=documentVersions.filter(item=>item.document_id===documentId).sort((a,b)=>b.version_number-a.version_number);
    $('#version-modal-title').textContent=`Version history · ${doc.name}`;
    $('#version-list').innerHTML=rows.length?rows.map(row=>{
      const current=row.storage_path===doc.storagePath;
      return `<article class="card" style="padding:12px;margin-bottom:8px"><div class="card-head"><div><b>Version ${row.version_number}${current?' · Current':''}</b><p>${fmtDate(String(row.created_at).slice(0,10))} · ${Math.round(Number(row.size_bytes||0)/1024)} KB · ${escapeHtml(row.mime_type)}</p></div><div style="display:flex;gap:6px;flex-wrap:wrap"><button class="btn small" data-download-version="${row.id}">Download</button>${current||!['owner','admin','member'].includes(activeRole)?'':`<button class="btn small" data-restore-version="${row.id}">Restore as new version</button>`}</div></div><small>${escapeHtml(row.change_note||'Stored private version')}</small></article>`;
    }).join(''):'<p>No version records were found for this document.</p>';
    $$('[data-download-version]').forEach(button=>button.addEventListener('click',()=>downloadStoredVersion(button.dataset.downloadVersion,doc.name)));
    $$('[data-restore-version]').forEach(button=>button.addEventListener('click',()=>restoreStoredVersion(button.dataset.restoreVersion,doc)));
    openModal('versions-modal');
  }
  async function downloadStoredVersion(versionId,filename){
    const version=documentVersions.find(item=>item.id===versionId);if(!version)return;
    const {data,error}=await supabase.storage.from(BUCKET).download(version.storage_path);
    if(error||!data)throw new Error(`Private version download failed: ${error?.message||'file unavailable'}`);
    download(filename,data);
  }
  async function restoreStoredVersion(versionId,doc){
    const version=documentVersions.find(item=>item.id===versionId);if(!version)return;
    if(!confirm(`Restore version ${version.version_number} of "${doc.name}" as a new current version? The existing current file will remain in version history.`))return;
    const {data,error}=await supabase.storage.from(BUCKET).download(version.storage_path);
    if(error||!data)throw new Error(`Private version download failed: ${error?.message||'file unavailable'}`);
    const file=new File([data],doc.name,{type:version.mime_type||doc.type||'application/octet-stream'});
    await uploadDocumentVersion(doc.id,file);
    closeModal('versions-modal');
  }
  async function downloadDoc(did){const d=state.documents.find(x=>x.id===did);if(!d||!d.storagePath){toast('The private file is not available yet');return}const {data,error}=await supabase.storage.from(BUCKET).createSignedUrl(d.storagePath,60);if(error){toast(`Could not create private download link: ${error.message}`);return}const a=document.createElement('a');a.href=data.signedUrl;a.download=d.name;a.rel='noopener';a.click()}
  async function removeDoc(did){if(!['owner','admin'].includes(activeRole)){toast('Only workspace owners and admins can delete stored files.');return}if(!confirm('Delete this document? The related record will remain but lose its attachment.'))return;await fileDelete(did).catch(()=>{});state.documents=state.documents.filter(x=>x.id!==did);state.records.forEach(r=>{if(r.documentId===did)r.documentId=null});save();toast('Saving document deletion…')}
  function requirementStatus(requirement){
    if(requirement.manualOverrideStatus){
      const key=requirement.manualOverrideStatus==='Expired'?'expired':requirement.manualOverrideStatus==='Expiring soon'?'warn':requirement.manualOverrideStatus==='Matched'?'doc':'self';
      return {key,label:requirement.manualOverrideStatus,reason:'Human review: '+(requirement.manualOverrideReason||'No reason recorded.'),manual:true};
    }
    const doc=state.documents.find(d=>d.id===requirement.documentId);
    if(!doc)return {key:'self',label:'Missing',reason:'No business document is linked to this requirement.'};
    const status=expiryInfo(doc);
    if(status.key==='expired')return {key:'expired',label:'Expired',reason:'The linked document is expired. Replace it with current evidence.'};
    if(status.key==='warn')return {key:'warn',label:'Expiring soon',reason:'The linked document is within the ProofPort 30-day expiry warning window.'};
    if(status.key==='unknown'||!doc.expiryDate)return {key:'self',label:'Insufficient information',reason:'No expiration date is recorded. Confirm validity with the issuer and the buyer.'};
    return {key:'self',label:'Needs manual review',reason:'A file is linked, but ProofPort has not verified its contents or buyer-specific acceptability.'};
  }
  function renderChecklists(){
    const host=$('#checklist-grid');if(!host)return;
    const docs=[...state.documents].sort((a,b)=>a.name.localeCompare(b.name));
    $('#checklist-count').textContent=`${state.checklists.length} checklist${state.checklists.length===1?'':'s'}`;
    host.innerHTML=[...state.checklists].sort((a,b)=>(b.createdAt||'').localeCompare(a.createdAt||'')).map(c=>{
      const linked=c.requirements.filter(r=>r.documentId&&docs.some(d=>d.id===r.documentId)).length;
      const mandatory=c.requirements.filter(r=>r.isMandatory!==false);
      const optionalCount=c.requirements.length-mandatory.length;
      const matchedMandatory=mandatory.filter(r=>requirementStatus(r).label==='Matched').length;
      const missing=mandatory.length-matchedMandatory;
      const completion=evaluateChecklistCompletion(c.requirements,c.completionRules,r=>requirementStatus(r).label);
      const requirementRows=c.requirements.map(r=>{
        const status=requirementStatus(r);
        const options=docs.map(d=>`<option value="${d.id}" ${r.documentId===d.id?'selected':''}>${escapeHtml(d.name)} · ${escapeHtml(d.category||'Uncategorised')}</option>`).join('');
        const linkedDoc=docs.find(d=>d.id===r.documentId);
        const suggestion=suggestDocumentMatches(r.label,docs,today())[0];
        const suggestionHtml=!linkedDoc&&suggestion&&suggestion.score>=28?`<small style="display:block;color:#5866a0;font-size:9px;margin-top:5px">Suggested: ${escapeHtml(suggestion.document.name)} · ${suggestion.score}% heuristic match · ${escapeHtml(suggestion.reason)} <button class="btn small" data-suggest-requirement data-checklist-id="${c.id}" data-requirement-id="${r.id}" data-document-id="${suggestion.document.id}">Use suggestion</button></small>`:''; 
        const reviewStatusOptions='<option value="" '+(!r.manualOverrideStatus?'selected':'')+'>Automatic result (clear override)</option>'+['Matched','Missing','Expired','Expiring soon','Needs manual review','Insufficient information'].map(value=>'<option value="'+value+'" '+(r.manualOverrideStatus===value?'selected':'')+'>'+value+'</option>').join('');
        const reviewHistory=(r.reviewHistory||[]).slice(0,3).map(event=>'<small style="display:block;color:var(--muted);font-size:9px;margin-top:3px">Review '+escapeHtml(event.previous_status||'None')+' → '+escapeHtml(event.new_status||'Automatic')+' · '+fmtDate(String(event.created_at||'').slice(0,10))+' · '+escapeHtml(event.reason||'')+'</small>').join('');
        const linkedMarkup=linkedDoc?`<small style="display:block;color:var(--muted);font-size:9px;margin-top:4px">${escapeHtml(linkedDoc.name)} · ${escapeHtml(linkedDoc.issuer||'Issuer not recorded')}</small>`:suggestionHtml;
        return `<div class="requirement-row" style="display:grid;grid-template-columns:minmax(0,1fr);gap:8px;padding:13px 0;border-top:1px solid #eff1f5"><div><div style="display:flex;align-items:center;gap:8px;flex-wrap:wrap"><b style="font-size:11px">${escapeHtml(r.label)}</b><span class="pill ${r.isMandatory===false?'self':'warn'}">${r.isMandatory===false?'Optional':'Mandatory'}</span><span class="pill ${status.key}">${escapeHtml(status.label)}</span></div><small style="display:block;color:var(--muted);font-size:9px;margin-top:4px">${escapeHtml(status.reason)}</small>${r.validityRule?'<small style="display:block;color:var(--muted);font-size:9px;margin-top:3px">Validity rule: '+escapeHtml(r.validityRule)+'</small>':''}${r.additionalConditions?'<small style="display:block;color:var(--muted);font-size:9px;margin-top:3px">Buyer conditions: '+escapeHtml(r.additionalConditions)+'</small>':''}${linkedMarkup}${reviewHistory}</div><div><select class="field" style="width:100%" data-map-requirement data-checklist-id="${c.id}" data-requirement-id="${r.id}"><option value="">Not linked</option>${options}</select></div><div style="display:grid;grid-template-columns:minmax(0,1fr) minmax(0,2fr) auto;gap:7px;align-items:center"><select class="field" data-review-status>${reviewStatusOptions}</select><input class="field" data-review-reason minlength="6" maxlength="1000" placeholder="Reviewer reason (6–1000 characters)" value="${escapeHtml(r.manualOverrideReason||'')}"/><button class="btn small" data-save-requirement-review data-checklist-id="${c.id}" data-requirement-id="${r.id}">Save review</button></div></div>`;
      }).join('');
      return `<article class="card"><div class="card-head"><div><h3>${escapeHtml(c.buyer)}</h3><p>${escapeHtml(c.opportunity)}${c.deadline?' · Deadline '+fmtDate(c.deadline):''}</p></div><div style="display:flex;gap:6px;flex-wrap:wrap"><button class="btn small" data-edit-checklist="${c.id}">Edit</button><button class="btn small" data-duplicate-checklist="${c.id}">Duplicate</button><button class="btn small" data-download-pack="${c.id}">Download pack</button><button class="btn small" data-print-checklist="${c.id}">Print report</button><button class="btn small danger" data-delete-checklist="${c.id}">Delete</button></div></div>${c.description?'<p class="sub">'+escapeHtml(c.description)+'</p>':''}<div class="provenance-row"><span>Source / notice</span><b>${escapeHtml(c.source)}</b></div><div class="provenance-row"><span>Requirements checked</span><b>${c.reviewedOn?fmtDate(c.reviewedOn):'Not recorded'}</b></div>${c.validityRule?'<div class="provenance-row"><span>Validity rule</span><b>'+escapeHtml(c.validityRule)+'</b></div>':''}${c.additionalConditions?'<div class="provenance-row"><span>Additional conditions</span><b>'+escapeHtml(c.additionalConditions)+'</b></div>':''}<div class="provenance-row"><span>Checklist status</span><b>${escapeHtml(c.status||'draft')}</b></div><div class="provenance-row"><span>Evidence review</span><b>${matchedMandatory}/${mandatory.length} mandatory marked matched · ${missing} outstanding · ${optionalCount} optional</b></div><div class="provenance-row"><span>Configured planning progress</span><b>${completion.completedRequirements}/${completion.totalRequirements} counted · ${completion.percentage}% (target ${completion.minimumCompletionPercent}%) · ${completion.thresholdMet?'Tracking target met':'Target not met'}${completion.excludedOptionalRequirements?` · ${completion.excludedOptionalRequirements} optional excluded`:''}</b></div><div style="height:7px;background:#edf0f5;border-radius:99px;overflow:hidden;margin-top:6px"><div style="height:100%;width:${completion.percentage}%;background:${completion.thresholdMet?'#11a887':'#526dff'};border-radius:99px"></div></div><small style="display:block;color:var(--muted);font-size:9px;margin-top:5px">Planning indicator only. Buyer acceptance, document authenticity and tender eligibility are assessed separately.</small><div style="margin-top:12px"><b style="font-size:11px">Requirement mapping</b>${requirementRows}</div><div class="callout">A linked file is owner-supplied evidence only. Review its contents, date and buyer-specific acceptability before submission.</div></article>`;
    }).join('');
    $('#checklist-empty').classList.toggle('hide',state.checklists.length>0);
    $$('[data-map-requirement]').forEach(el=>el.addEventListener('change',async()=>{
      const checklist=state.checklists.find(item=>item.id===el.dataset.checklistId);
      const requirement=checklist?.requirements.find(item=>item.id===el.dataset.requirementId);
      if(!requirement)return;
      if(requirement.manualOverrideStatus){
        const {error}=await supabase.rpc('proofport_set_requirement_review',{
          p_workspace_id:workspaceId,p_requirement_id:requirement.id,p_status:null,
          p_reason:'Linked evidence changed; the previous human review is no longer current.'
        });
        if(error){toast('Could not clear the previous review: '+error.message);renderChecklists();return}
        requirement.manualOverrideStatus=null;
        requirement.manualOverrideReason='';
        requirement.manualReviewedAt=null;
        requirement.reviewHistory=[{previous_status:'Previously reviewed',new_status:null,reason:'Linked evidence changed; the previous human review is no longer current.',created_at:new Date().toISOString()},...(requirement.reviewHistory||[])];
      }
      requirement.documentId=el.value||null;
      await save();
      toast('Requirement evidence mapping saved. Any previous review was cleared.');
    }));
    $$('[data-suggest-requirement]').forEach(btn=>btn.addEventListener('click',async()=>{
      const checklist=state.checklists.find(item=>item.id===btn.dataset.checklistId);
      const requirement=checklist?.requirements.find(item=>item.id===btn.dataset.requirementId);
      if(!requirement)return;
      if(requirement.manualOverrideStatus){
        const {error}=await supabase.rpc('proofport_set_requirement_review',{
          p_workspace_id:workspaceId,p_requirement_id:requirement.id,p_status:null,
          p_reason:'Suggested evidence changed the mapping; the previous human review is no longer current.'
        });
        if(error){toast('Could not clear the previous review: '+error.message);return}
        requirement.manualOverrideStatus=null;
        requirement.manualOverrideReason='';
        requirement.manualReviewedAt=null;
      }
      requirement.documentId=btn.dataset.documentId;
      await save();
      toast('Suggested evidence linked. The previous review was cleared; review the new file before submission.');
    }));
    $$('[data-save-requirement-review]').forEach(btn=>btn.addEventListener('click',async()=>{
      const checklist=state.checklists.find(item=>item.id===btn.dataset.checklistId);
      const requirement=checklist?.requirements.find(item=>item.id===btn.dataset.requirementId);
      const row=btn.closest('.requirement-row');
      const selectedStatus=row?.querySelector('[data-review-status]')?.value||null;
      const reason=row?.querySelector('[data-review-reason]')?.value.trim()||'';
      if(!requirement||reason.length<6){toast('Enter a review reason of at least 6 characters.');return}
      if(selectedStatus==='Matched'){
        const linkedDocument=state.documents.find(document=>document.id===requirement.documentId);
        if(!linkedDocument){toast('Link the supporting document before marking this requirement Matched.');return}
        if(expiryInfo(linkedDocument).key==='expired'){toast('An expired document cannot be marked Matched. Replace it or record a different review status.');return}
      }
      btn.disabled=true;
      try{
        const {data,error}=await supabase.rpc('proofport_set_requirement_review',{
          p_workspace_id:workspaceId,p_requirement_id:requirement.id,p_status:selectedStatus,p_reason:reason
        });
        if(error)throw error;
        requirement.manualOverrideStatus=data?.status||null;
        requirement.manualOverrideReason=data?.status?data.reason:'';
        requirement.manualReviewedAt=data?.reviewed_at||null;
        requirement.reviewHistory=[{previous_status:data?.previous_status||null,new_status:data?.status||null,reason,created_at:data?.reviewed_at||new Date().toISOString()},...(requirement.reviewHistory||[])];
        renderChecklists();
        toast(data?.status?'Requirement review saved to its audit history.':'Manual review cleared and audit event recorded.');
      }catch(error){toast('Could not save requirement review: '+error.message)}
      finally{btn.disabled=false}
    }));

    $$('[data-edit-checklist]').forEach(btn=>btn.addEventListener('click',()=>{
      if(activeRole==='viewer'){toast('Your workspace role is read-only.');return}
      const checklist=state.checklists.find(item=>item.id===btn.dataset.editChecklist);if(!checklist)return;
      editingChecklistId=checklist.id;
      $('#c-cancel-edit').hidden=false;
      $('#c-buyer').value=checklist.buyer||'';
      $('#c-opportunity').value=checklist.opportunity||'';
      $('#c-description').value=checklist.description||'';
      $('#c-deadline').value=checklist.deadline||'';
      $('#c-reviewed').value=checklist.reviewedOn||today();
      $('#c-source').value=checklist.source||'';
      $('#c-validity-rule').value=checklist.validityRule||'';
      $('#c-additional-conditions').value=checklist.additionalConditions||'';
      if($('#c-status'))$('#c-status').value=checklist.status||'draft';
      const completionRules=normalizeChecklistCompletionRules(checklist.completionRules);
      $('#c-completion-target').value=String(completionRules.minimumCompletionPercent);
      $('#c-include-optional').value=completionRules.includeOptionalRequirements?'yes':'no';
      $('#c-allow-expiring').value=completionRules.allowExpiringSoon?'yes':'no';
      $('#c-requirements').value=(checklist.requirements||[]).map(item=>(item.isMandatory===false?'[Optional] ':'')+item.label).join('\n');
      $('#checklist-form button[type="submit"]').textContent='Save checklist changes';
      $('#checklist-form').scrollIntoView({behavior:'smooth',block:'center'});
      $('#c-buyer').focus();
    }));
    $$('[data-duplicate-checklist]').forEach(btn=>btn.addEventListener('click',async()=>{
      if(activeRole==='viewer'){toast('Your workspace role is read-only.');return}
      const checklist=state.checklists.find(item=>item.id===btn.dataset.duplicateChecklist);if(!checklist)return;
      state.checklists.push({
        ...checklist,id:id(),status:'draft',createdAt:new Date().toISOString(),
        requirements:(checklist.requirements||[]).map(item=>({
          id:id(),label:item.label,isMandatory:item.isMandatory!==false,
          validityRule:item.validityRule||checklist.validityRule||'',
          additionalConditions:item.additionalConditions||checklist.additionalConditions||'',
          documentId:null,manualOverrideStatus:null,manualOverrideReason:'',
          manualReviewedAt:null,reviewHistory:[]
        }))
      });
      await save();
      toast('Checklist duplicated without linked evidence or prior approvals.');
    }));
    $$('[data-delete-checklist]').forEach(btn=>btn.addEventListener('click',()=>{if(!confirm('Delete this buyer checklist? Your original documents remain in the vault.'))return;state.checklists=state.checklists.filter(x=>x.id!==btn.dataset.deleteChecklist);save();toast('Saving checklist deletion…')}));
    $$('[data-print-checklist]').forEach(btn=>btn.addEventListener('click',()=>printChecklist(btn.dataset.printChecklist)));
    $$('[data-download-pack]').forEach(btn=>btn.addEventListener('click',async()=>{
      const previous=btn.textContent;btn.disabled=true;btn.textContent='Preparing…';
      try{await downloadSubmissionPack(btn.dataset.downloadPack)}
      catch(error){toast(`Could not build submission pack: ${error.message}`)}
      finally{btn.disabled=false;btn.textContent=previous}
    }));
  }
  function printChecklist(cid){
    const c=state.checklists.find(x=>x.id===cid);if(!c)return;
    const completion=evaluateChecklistCompletion(c.requirements,c.completionRules,r=>requirementStatus(r).label);
    const lines=c.requirements.map(r=>{
      const doc=state.documents.find(d=>d.id===r.documentId),status=requirementStatus(r);
      return `<li><b>${escapeHtml(r.label)}</b> · ${r.isMandatory===false?'Optional':'Mandatory'}<br/>Status: ${escapeHtml(status.label)} — ${escapeHtml(status.reason)}${doc?' · File: '+escapeHtml(doc.name)+' · Category: '+escapeHtml(doc.category||'Not recorded'):' '}${r.validityRule?' · Validity: '+escapeHtml(r.validityRule):''}${r.additionalConditions?' · Conditions: '+escapeHtml(r.additionalConditions):''}${r.manualOverrideReason?' · Reviewer note: '+escapeHtml(r.manualOverrideReason):''}</li>`;
    }).join('');
    $('#print-sheet').innerHTML=`<div style="font-size:11px;color:#526dff;font-weight:800;letter-spacing:1.4px">PROOFPORT · BUYER READINESS REPORT</div><h1>${escapeHtml(c.buyer)}</h1><p><b>Opportunity:</b> ${escapeHtml(c.opportunity)}<br/><b>Description:</b> ${escapeHtml(c.description||'Not recorded')}<br/><b>Deadline:</b> ${c.deadline?fmtDate(c.deadline):'Not recorded'}<br/><b>Requirements checked:</b> ${c.reviewedOn?fmtDate(c.reviewedOn):'Not recorded'}<br/><b>Source:</b> ${escapeHtml(c.source)}<br/><b>Validity rule:</b> ${escapeHtml(c.validityRule||'Not specified')}<br/><b>Additional conditions:</b> ${escapeHtml(c.additionalConditions||'None recorded')}<br/><b>Configured planning progress:</b> ${completion.completedRequirements}/${completion.totalRequirements} counted (${completion.percentage}%; target ${completion.minimumCompletionPercent}%) — ${completion.thresholdMet?'tracking target met':'target not met'}<br/><b>Optional requirements:</b> ${completion.includedOptionalRequirements?'included':'excluded'}<br/><b>Expiring-soon evidence:</b> ${completion.allowExpiringSoon?'counted for planning only':'not counted'}</p><ol>${lines}</ol><div class="notice"><b>Important:</b> This report is a user-generated preparation aid. A linked file is not independently verified, and this report does not establish eligibility or buyer acceptance. Review the current notice and submit all original documents through the buyer's required channel.</div><p style="color:#77839a">Generated locally by ProofPort · ${fmtDate(today())}</p>`;
    document.body.classList.add('print-checklist');
    const cleanup=()=>document.body.classList.remove('print-checklist');
    window.addEventListener('afterprint',cleanup,{once:true});
    window.print();setTimeout(cleanup,1500);
  }
  function archiveName(value){
    return String(value||'supplier').toLowerCase().replace(/[^a-z0-9._-]+/g,'-').replace(/^-+|-+$/g,'').slice(0,70)||'supplier';
  }
  async function downloadSubmissionPack(checklistId){
    const checklist=state.checklists.find(item=>item.id===checklistId);
    if(!checklist)throw new Error('The selected checklist is no longer available.');
    const linked=checklist.requirements.map(requirement=>({
      requirement,
      document:state.documents.find(document=>document.id===requirement.documentId)||null
    }));
    const uniqueDocuments=[...new Map(linked.filter(item=>item.document).map(item=>[item.document.id,item.document])).values()];
    const available=uniqueDocuments.filter(document=>document.storagePath);
    const unavailable=uniqueDocuments.length-available.length;
    const missing=linked.filter(item=>!item.document).length;
    const expired=uniqueDocuments.filter(document=>expiryInfo(document).key==='expired').length;
    const expiring=uniqueDocuments.filter(document=>expiryInfo(document).key==='warn').length;
    const unknown=uniqueDocuments.filter(document=>expiryInfo(document).key==='unknown').length;
    if(!available.length)throw new Error('No mapped original files are available to include. Map and upload at least one document first.');
    if(available.length>50)throw new Error('A checklist pack can include at most 50 original files.');
    const expectedBytes=available.reduce((sum,document)=>sum+Math.max(0,Number(document.size)||0),0);
    if(expectedBytes>50*1024*1024)throw new Error('The selected originals exceed the 50 MB pack limit. Download fewer documents at a time.');
    const summary=[
      `This pack will include ${available.length} original file(s).`,
      missing?`${missing} requirement(s) have no linked document.`:null,
      unavailable?`${unavailable} linked document(s) have no stored original file.`:null,
      expired?`${expired} included document(s) are marked expired.`:null,
      expiring?`${expiring} included document(s) are marked as expiring soon.`:null,
      unknown?`${unknown} included document(s) have no expiry date.`:null,
      'Files are downloaded using your current workspace access and bundled locally on this device.',
      'ProofPort does not verify authenticity, legal validity, completeness or buyer acceptance. Review every original before submission.'
    ].filter(Boolean).join('\n');
    if(!confirm(summary+'\n\nContinue?'))return;

    const filePaths=new Map();
    const archiveFiles=[];
    let downloadedBytes=0;
    for(let index=0;index<available.length;index+=1){
      const document=available[index];
      const {data,error}=await supabase.storage.from(BUCKET).download(document.storagePath);
      if(error||!data)throw new Error(`${document.name}: private download failed. ${error?.message||''}`.trim());
      const bytes=new Uint8Array(await data.arrayBuffer());
      if(bytes.length>10*1024*1024)throw new Error(`${document.name}: the downloaded file exceeds ProofPort's 10 MB per-file limit.`);
      if(Number(document.size)>0&&bytes.length!==Number(document.size))throw new Error(`${document.name}: downloaded size does not match its saved metadata. The pack was stopped to avoid exporting a potentially incomplete file.`);
      downloadedBytes+=bytes.length;
      if(downloadedBytes>50*1024*1024)throw new Error('The downloaded originals exceed the 50 MB pack limit.');
      const safeName=String(document.name||'document').split(/[\\/]/).pop().replace(/[^a-z0-9._-]+/gi,'-').slice(0,100)||'document';
      const archivePath=`documents/${String(index+1).padStart(2,'0')}_${safeName}`;
      filePaths.set(document.id,archivePath);
      archiveFiles.push({name:archivePath,data:bytes});
    }

    const csvRows=[
      ['requirement','status','document_name','category','expiry_date','included_archive_path'],
      ...linked.map(({requirement,document})=>{
        const status=requirementStatus(requirement).label;
        return [requirement.label,status,document?.name||'',document?.category||'',document?.expiryDate||'',document?filePaths.get(document.id)||'Original file unavailable':''];
      })
    ];
    const csv=csvRows.map(row=>row.map(csvCell).join(',')).join('\r\n');
    const indexText=[
      'PROOFPORT BUYER SUBMISSION PACK',
      '',
      `Buyer: ${checklist.buyer}`,
      `Opportunity: ${checklist.opportunity}`,
      `Deadline: ${checklist.deadline||'Not recorded'}`,
      `Requirements checked: ${checklist.reviewedOn||'Not recorded'}`,
      `Source / notice: ${checklist.source||'Not recorded'}`,
      `Generated: ${new Date().toISOString()}`,
      '',
      `Original files included: ${available.length}`,
      `Requirements without a linked document: ${missing}`,
      `Linked documents without an available stored original: ${unavailable}`,
      '',
      'See requirements.csv for the per-requirement status and included file path.',
      '',
      'IMPORTANT: All original documents are supplied by the workspace owner or members. ProofPort has not independently authenticated, certified or validated any file. Expiry labels are calculated from dates entered by the supplier. This pack does not establish legal compliance, tender eligibility or buyer acceptance. Check the live buyer notice and review every original before sending.'
    ].join('\n');
    archiveFiles.unshift({name:'INDEX.txt',data:indexText});
    archiveFiles.push({name:'requirements.csv',data:csv});
    const filename=`${archiveName(checklist.buyer)}-${archiveName(checklist.opportunity)}-submission-pack-${today()}.zip`;
    download(filename,createZipStore(archiveFiles));
    toast(`Submission pack downloaded · ${available.length} original file(s) included. Review before sending.`);
  }

  $('#checklist-form').addEventListener('submit',e=>{
    e.preventDefault();
    const validityRule=$('#c-validity-rule').value.trim().slice(0,500);
    const additionalConditions=$('#c-additional-conditions').value.trim().slice(0,1000);
    const parsed=[...new Set($('#c-requirements').value.split(/\r?\n/).map(value=>value.trim()).filter(Boolean))].map(raw=>{
      const optional=/^\[optional\]\s*/i.test(raw);
      const label=raw.replace(/^\[(?:optional|mandatory)\]\s*/i,'').trim().slice(0,220);
      return {label,isMandatory:!optional,validityRule,additionalConditions};
    }).filter(item=>item.label);
    if(!parsed.length){toast('Add at least one requirement');return}
    if(parsed.length>50){toast('A checklist can contain up to 50 requirements');return}
    const source=$('#c-source').value.trim(),reviewedOn=$('#c-reviewed').value,deadline=$('#c-deadline').value;
    const buyer=$('#c-buyer').value.trim(),opportunity=$('#c-opportunity').value.trim();
    if(!buyer||!opportunity||!source||!isValidDateISO(reviewedOn)||deadline&&!isValidDateISO(deadline)){toast('Enter the buyer, opportunity, source and valid checked/deadline dates');return}
    const previous=editingChecklistId?state.checklists.find(item=>item.id===editingChecklistId):null;
    const existingByLabel=new Map((previous?.requirements||[]).map(item=>[item.label.trim().toLowerCase(),item]));
    const requirements=parsed.map(item=>{
      const existing=existingByLabel.get(item.label.toLowerCase());
      const unchanged=existing&&existing.isMandatory===(item.isMandatory!==false)
        &&(existing.validityRule||'')===item.validityRule
        &&(existing.additionalConditions||'')===item.additionalConditions;
      return unchanged?{...existing,...item}:{...item,id:id(),documentId:null,manualOverrideStatus:null,manualOverrideReason:'',manualReviewedAt:null,reviewHistory:[]};
    });
    const rawTarget=Number($('#c-completion-target').value);
    if(!Number.isInteger(rawTarget)||rawTarget<1||rawTarget>100){toast('Completion target must be a whole number from 1 to 100.');return}
    const completionRules=normalizeChecklistCompletionRules({minimumCompletionPercent:rawTarget,includeOptionalRequirements:$('#c-include-optional').value==='yes',allowExpiringSoon:$('#c-allow-expiring').value==='yes'});
    const updatedChecklist={
      id:editingChecklistId||id(),buyer:buyer.slice(0,160),opportunity:opportunity.slice(0,200),completionRules,
      description:$('#c-description').value.trim().slice(0,1500),validityRule,additionalConditions,
      status:$('#c-status')?.value||'draft',deadline,reviewedOn,source:source.slice(0,500),
      createdAt:previous?.createdAt||new Date().toISOString(),requirements
    };
    if(previous)Object.assign(previous,updatedChecklist);else state.checklists.push(updatedChecklist);
    editingChecklistId=null;
    $('#c-cancel-edit').hidden=true;
    $('#checklist-form').reset();
    $('#checklist-form button[type="submit"]').textContent='Create checklist';
    $('#c-reviewed').value=today();
    $('#c-completion-target').value='100';$('#c-include-optional').value='no';$('#c-allow-expiring').value='no';
    save();
    toast(previous?'Buyer checklist updated':'Buyer checklist created');
  });
  $('#c-cancel-edit').addEventListener('click',()=>{
    editingChecklistId=null;
    $('#checklist-form').reset();
    $('#checklist-form button[type="submit"]').textContent='Create checklist';
    $('#c-cancel-edit').hidden=true;
    $('#c-completion-target').value='100';$('#c-include-optional').value='no';$('#c-allow-expiring').value='no';
    $('#c-reviewed').value=today();
  });
  $('#checklist-starter').onclick=()=>{$('#c-requirements').value=['CAC incorporation / business registration evidence','Tax clearance / TIN evidence','Bank reference or capability letter','Audited accounts, if required','Pension / ITF / NSITF compliance, if required','Professional licence or sector permit, if required','Insurance / HSE documents, if required','Company profile and key personnel','Evidence of similar past projects'].join('\n');$('#c-reviewed').value=today();if(!$('#c-source').value)$('#c-source').value='Replace with the buyer’s current notice URL / reference';toast('Illustrative list loaded · verify against the live buyer notice')};
  $('#c-reviewed').value=today();
  function buildPassportSnapshot(){
    const readiness=calculateReadiness(state.profile,state.documents,state.checklists,today());
    return {
      schema:'proofport-vendor-passport-v1',
      generatedAt:new Date().toISOString(),
      business:JSON.parse(JSON.stringify(state.profile)),
      readiness,
      documents:state.documents.map(doc=>({
        name:doc.name,category:doc.category||'Other',issuer:doc.issuer||'',
        issueDate:doc.issueDate||null,expiryDate:doc.expiryDate||null,
        sizeBytes:Number(doc.size||0),mimeType:doc.type||'',versionNumber:Number(doc.versionNumber||1),
        expiryStatus:expiryInfo(doc)
      })),
      checklists:state.checklists.map(checklist=>({
        buyer:checklist.buyer,opportunity:checklist.opportunity,description:checklist.description||'',source:checklist.source,
        validityRule:checklist.validityRule||'',additionalConditions:checklist.additionalConditions||'',status:checklist.status||'draft',
        reviewedOn:checklist.reviewedOn,deadline:checklist.deadline||null,
        requirements:checklist.requirements.map(requirement=>{
          const doc=state.documents.find(item=>item.id===requirement.documentId),status=requirementStatus(requirement);
          return {label:requirement.label,isMandatory:requirement.isMandatory!==false,validityRule:requirement.validityRule||'',additionalConditions:requirement.additionalConditions||'',documentName:doc?.name||null,status:status.label,reason:status.reason,manualOverrideReason:requirement.manualOverrideReason||''};
        })
      })),
      activity:state.records.slice().sort((a,b)=>b.date.localeCompare(a.date)).slice(0,20).map(record=>({
        date:record.date,type:record.type,amount:record.amount,currency:state.profile.currency,
        description:record.description,counterparty:record.party||'',documentAttached:Boolean(record.documentId)
      })),
      declaration:'Supplier-generated preparation snapshot. ProofPort does not authenticate documents, certify legal compliance, decide tender eligibility or guarantee buyer acceptance.'
    };
  }
  function renderIssuedPassports(){
    const host=$('#passport-issuance-list');if(!host)return;
    const canRevoke=['owner','admin'].includes(activeRole);
    host.innerHTML=passports.length?passports.map(passport=>`<div class="provenance-row"><span><b>${escapeHtml(passport.passport_number)}</b><small style="display:block;color:#77839a;margin-top:3px">Issued ${fmtDate(String(passport.issued_at).slice(0,10))}${passport.revoked_at?' · Revoked '+fmtDate(String(passport.revoked_at).slice(0,10)):''}</small>${passport.revoke_reason?`<small style="display:block;color:#77839a">${escapeHtml(passport.revoke_reason)}</small>`:''}</span><span style="display:flex;align-items:center;gap:8px"><i class="pill ${passport.status==='active'?'current':'expired'}">${passport.status==='active'?'Active':'Revoked'}</i><button class="btn small" data-print-issued-passport="${passport.id}">Print snapshot</button>${canRevoke&&passport.status==='active'?`<button class="btn small danger" data-revoke-passport="${passport.id}">Revoke</button>`:''}</span></div>`).join(''):'<p>No Vendor Passport has been issued for this workspace yet.</p>';
    $$('[data-revoke-passport]').forEach(button=>button.addEventListener('click',()=>revokePassport(button.dataset.revokePassport)));
    $$('[data-print-issued-passport]').forEach(button=>button.addEventListener('click',()=>printIssuedPassport(button.dataset.printIssuedPassport)));
  }
  function printIssuedPassport(passportId){
    const passport=passports.find(item=>item.id===passportId);if(!passport)return;
    const snapshot=passport.snapshot||{},business=snapshot.business||{},readiness=snapshot.readiness||{};
    const documents=Array.isArray(snapshot.documents)?snapshot.documents:[];
    const checklists=Array.isArray(snapshot.checklists)?snapshot.checklists:[];
    const activity=Array.isArray(snapshot.activity)?snapshot.activity:[];
    const documentRows=documents.length?documents.map(document=>`<tr><td>${escapeHtml(document.name)}</td><td>${escapeHtml(document.category||'')}</td><td>${escapeHtml(document.issuer||'')}</td><td>${escapeHtml(document.expiryDate||'Not recorded')}</td><td>${escapeHtml(document.expiryStatus?.label||'Unknown')}</td></tr>`).join(''):'<tr><td colspan="5">No documents were recorded in this issue.</td></tr>';
    const checklistRows=checklists.length?checklists.map(checklist=>`<li><b>${escapeHtml(checklist.buyer||'Buyer')}</b> · ${escapeHtml(checklist.opportunity||'')}: ${(checklist.requirements||[]).length} requirement(s)</li>`).join(''):'<li>No buyer checklist recorded.</li>';
    const activityRows=activity.length?activity.map(item=>`<li>${escapeHtml(item.date||'')} · ${escapeHtml(item.description||'')}: ${escapeHtml(item.currency||'NGN')} ${escapeHtml(item.amount??'')}</li>`).join(''):'<li>No activity references recorded.</li>';
    const host=$('#issued-passport-print-sheet');if(!host)throw new Error('Vendor Passport print surface is not available.');
    const isRevoked=passport.status==='revoked';
    host.innerHTML=`<div class="eyebrow">ProofPort · Issued Vendor Passport</div><h1>${escapeHtml(passport.passport_number)}</h1><div class="notice"><b>Status at export:</b> ${isRevoked?'REVOKED':'ACTIVE'} · Issued ${fmtDate(String(passport.issued_at).slice(0,10))}${passport.revoked_at?' · Revoked '+fmtDate(String(passport.revoked_at).slice(0,10)):''}${passport.revoke_reason?' · Reason: '+escapeHtml(passport.revoke_reason):''}<br/>This printout reflects the stored issue snapshot and the database revocation status as of this export. It cannot recall or invalidate copies already printed or downloaded.</div><h2>${escapeHtml(business.name||'Supplier business')}</h2><p>${escapeHtml(business.sector||'')} · ${escapeHtml([business.location,business.country].filter(Boolean).join(', '))}</p><p>${escapeHtml(business.offering||'')}</p><p><b>Readiness:</b> ${escapeHtml(readiness.score??'—')}/100 · ${escapeHtml(readiness.band||'Not assessed')}</p><h3>Supplier document register</h3><table><thead><tr><th>Document</th><th>Category</th><th>Issuer</th><th>Expiry</th><th>Status at issue</th></tr></thead><tbody>${documentRows}</tbody></table><h3>Buyer preparation</h3><ul>${checklistRows}</ul><h3>Activity references</h3><ul>${activityRows}</ul><p class="notice">${escapeHtml(snapshot.declaration||'Supplier-generated preparation snapshot. Documents are not independently authenticated or certified by ProofPort.')}</p><small>Snapshot created ${escapeHtml(snapshot.generatedAt||passport.issued_at)} · Passport ${escapeHtml(passport.passport_number)}</small>`;
    host.style.display='block';
    document.body.classList.add('print-issued-passport');
    const cleanup=()=>{document.body.classList.remove('print-issued-passport');host.style.display='none';};
    window.addEventListener('afterprint',cleanup,{once:true});
    window.print();setTimeout(cleanup,1800);
  }
  async function issuePassport(){
    if(!['owner','admin'].includes(activeRole)){toast('Only a workspace owner or admin can issue a Vendor Passport.');return}
    if(!state.profile.name.trim()){toast('Complete the business profile before issuing a Vendor Passport.');return}
    if(!confirm('Issue a dated, immutable Vendor Passport snapshot for this workspace? You can revoke it later.'))return;
    const {data,error}=await supabase.from('proofport_vendor_passports').insert({
      workspace_id:workspaceId,created_by:user.id,snapshot:buildPassportSnapshot()
    }).select('id,passport_number,status,issued_at,revoked_at,revoke_reason,snapshot').single();
    if(error)throw new Error(`Vendor Passport issuance failed: ${error.message}`);
    passports=[data,...passports];renderIssuedPassports();
    toast(`Vendor Passport ${data.passport_number} issued.`);
  }
  async function revokePassport(passportId){
    if(!['owner','admin'].includes(activeRole)){toast('Only a workspace owner or admin can revoke a Vendor Passport.');return}
    const passport=passports.find(item=>item.id===passportId);if(!passport||passport.status!=='active')return;
    if(!confirm(`Permanently revoke Vendor Passport ${passport.passport_number}? This cannot be undone.`))return;
    const reason=prompt('Reason for revocation (optional):')||'';
    const {data,error}=await supabase.from('proofport_vendor_passports').update({
      status:'revoked',revoked_at:new Date().toISOString(),revoked_by:user.id,revoke_reason:reason.trim().slice(0,500)
    }).eq('workspace_id',workspaceId).eq('id',passportId)
      .select('id,passport_number,status,issued_at,revoked_at,revoke_reason,snapshot').single();
    if(error)throw new Error(`Vendor Passport revocation failed: ${error.message}`);
    passports=passports.map(item=>item.id===passportId?data:item);
    renderIssuedPassports();toast(`Vendor Passport ${data.passport_number} revoked permanently.`);
  }

  async function renderPassport(){
    const p=state.profile,readiness=calculateReadiness(p,state.documents,state.checklists,today());
    let logoMarkup='';
    if(p.logoStoragePath){
      try{
        const {data,error}=await supabase.storage.from(BUCKET).createSignedUrl(p.logoStoragePath,300);
        if(!error&&data?.signedUrl)logoMarkup='<img class="passport-business-logo" style="max-width:120px;max-height:64px;object-fit:contain;display:block;margin:0 0 12px" src="'+escapeHtml(data.signedUrl)+'" alt="Business logo"/>';
      }catch(error){console.warn('Could not create a private business-logo preview URL',error)}
    }
    const docs=[...state.documents].sort((a,b)=>(a.category||'').localeCompare(b.category||''));
    const docRows=docs.length?docs.map(d=>{
      const status=expiryInfo(d);
      return `<div class="provenance-row"><span><b>${escapeHtml(d.name)}</b><small style="display:block;color:#77839a;margin-top:3px">${escapeHtml(d.category||'Other evidence')} · Issuer: ${escapeHtml(d.issuer||'Not recorded')}</small><small style="display:block;color:#77839a;margin-top:3px">Issued: ${d.issueDate?fmtDate(d.issueDate):'Not recorded'} · Expiry: ${d.expiryDate?fmtDate(d.expiryDate):'Not recorded'}</small></span><b><span class="pill ${status.key==='unknown'?'self':status.key}">${status.label}</span></b></div>`;
    }).join(''):'<p>No vendor documents have been added yet.</p>';
    const checklistRows=state.checklists.length?state.checklists.map(c=>{
      const total=c.requirements.length;
      const usable=c.requirements.filter(r=>{const d=state.documents.find(item=>item.id===r.documentId);return d&&['current','warn'].includes(expiryInfo(d).key)}).length;
      return `<div class="provenance-row"><span>${escapeHtml(c.buyer)}<small style="display:block;color:#77839a;margin-top:3px">${escapeHtml(c.opportunity)} · Checked ${c.reviewedOn?fmtDate(c.reviewedOn):'date not recorded'}</small></span><b>${usable}/${total} usable mappings</b></div>`;
    }).join(''):'<p>No buyer-specific checklist has been added.</p>';
    const projectRows=state.records.length?state.records.slice().sort((a,b)=>b.date.localeCompare(a.date)).slice(0,8).map(r=>`<div class="provenance-row"><span>${escapeHtml(r.description)}<small style="display:block;color:#77839a;margin-top:3px">${fmtDate(r.date)} · ${escapeHtml(r.party||r.category||'Business activity')}</small></span><b>${r.documentId?'File attached':'Owner-reported'}</b></div>`).join(''):'<p>No project or activity records have been added.</p>';
    $('#passport-preview').innerHTML=`<div class="passport-cover">${logoMarkup}<div class="eyebrow">ProofPort · Supplier evidence profile</div><h2>${escapeHtml(p.name||'Your business name')}</h2><p>${escapeHtml(p.sector||'Business sector not set')} · ${escapeHtml([p.location,p.country].filter(Boolean).join(', ')||'Location not set')}</p><p style="margin-top:8px">${escapeHtml(p.offering||'Goods / services not provided')}</p><p style="margin-top:16px">Vendor Passport · Generated ${fmtDate(today())}</p></div><div class="passport-stats"><div class="passport-stat"><span>Readiness score</span><b>${readiness.score}/100</b></div><div class="passport-stat"><span>Documents indexed</span><b>${docs.length}</b></div><div class="passport-stat"><span>Renewal warnings</span><b>${readiness.expiring.length}</b></div><div class="passport-stat"><span>Expired documents</span><b>${readiness.expired.length}</b></div></div><div class="passport-section"><h3>1. Supplier identity and business details</h3><div class="provenance-row"><span>Business / trading name</span><b>${escapeHtml(p.name||'Not provided')}</b></div><div class="provenance-row"><span>Registered business name</span><b>${escapeHtml(p.legalName||'Not provided')}</b></div><div class="provenance-row"><span>Registration reference</span><b>${escapeHtml(p.registrationRef||'Not provided')}</b></div><div class="provenance-row"><span>Industry / category</span><b>${escapeHtml(p.industryCategory||'Not provided')}</b></div><div class="provenance-row"><span>Goods / services supplied</span><b>${escapeHtml(p.offering||'Not provided')}</b></div><div class="provenance-row"><span>Sector</span><b>${escapeHtml(p.sector||'Not provided')}</b></div><div class="provenance-row"><span>Business address</span><b>${escapeHtml([p.streetAddress,p.city||p.location,p.state,p.country].filter(Boolean).join(', ')||'Not provided')}</b></div><div class="provenance-row"><span>Country / location</span><b>${escapeHtml([p.city||p.location,p.state,p.country].filter(Boolean).join(', ')||'Not provided')}</b></div><div class="provenance-row"><span>Business email</span><b>${escapeHtml(p.contactEmail||'Not provided')}</b></div><div class="provenance-row"><span>Business telephone</span><b>${escapeHtml(p.telephone||p.contact||'Not provided')}</b></div><div class="provenance-row"><span>Website</span><b>${escapeHtml(p.website||'Not provided')}</b></div><div class="provenance-row"><span>Operating since</span><b>${p.start?fmtDate(p.start):'Not provided'}</b></div><div class="provenance-row"><span>Business contact</span><b>${escapeHtml(p.contact||'Not provided')}</b></div></div><div class="passport-section"><h3>2. Supplier readiness overview</h3><p><b>${readiness.band}</b> · ${readiness.score}/100. Profile details ${readiness.profileScore}/20; core evidence ${readiness.evidenceScore}/45; document freshness ${readiness.freshnessScore}/20${readiness.checklistScore===null?'':`; buyer checklist mapping ${readiness.checklistScore}/15`}.</p><p>Open gaps: ${escapeHtml([...readiness.missingProfile,...readiness.missingEvidence].join('; ')||'No profile or core evidence gaps detected')}. ${readiness.checklistGaps.length} buyer checklist item(s) need review.</p></div><div class="passport-section"><h3>3. Vendor document register</h3>${docRows}<p>The index describes files supplied by the business owner. It does not certify that a document is authentic, legally valid, sufficient or accepted by any buyer. Original source files must be submitted separately when requested.</p></div><div class="passport-section"><h3>4. Buyer-specific procurement preparation</h3>${checklistRows}<p>Each checklist is based on the source or notice entered by the supplier. Re-check the buyer's current instructions before relying on it.</p></div><div class="passport-section"><h3>5. Selected project / activity references</h3>${projectRows}<p>Project and activity details are owner-supplied descriptions. ProofPort does not confirm delivery, contract value, payment, or client endorsement.</p></div><div class="notice"><b>Important declaration</b><br/>This Vendor Passport is a supplier-generated summary for organising onboarding information. It is not an official vendor approval, statutory certificate, procurement prequalification, independent audit, document authenticity check or guarantee of contract award. Recipients should validate original files with the issuer and apply their own procurement rules.</div><div style="margin-top:16px;font-size:8px;color:#8b95a6">Generated by ProofPort · ${fmtDate(today())} · Supplier-owned workspace · Currency: ${escapeHtml(p.currency||'NGN')}</div>`;
    renderIssuedPassports();
  }
  function fillProfile(){const p=state.profile;$('#p-logo').value='';$('#p-logo-status').textContent=p.logoStoragePath?'A business logo is currently stored privately. Select a PNG or JPEG to replace it.':'PNG or JPEG, maximum 2 MB. Stored in your private ProofPort workspace.';$('#p-name').value=p.name||'';$('#p-legal-name').value=p.legalName||'';$('#p-registration').value=p.registrationRef||'';$('#p-offering').value=p.offering||'';$('#p-sector').value=p.sector||'Retail & trade';$('#p-industry-category').value=p.industryCategory||'';$('#p-country').value=p.country||'Nigeria';$('#p-state').value=p.state||'';$('#p-city').value=p.city||p.location||'';$('#p-address').value=p.streetAddress||'';$('#p-currency').value=p.currency||'NGN';$('#p-start').value=p.start||'';$('#p-contact').value=p.contact||'';$('#p-contact-email').value=p.contactEmail||'';$('#p-telephone').value=p.telephone||'';$('#p-website').value=p.website||'';$('#p-identification').value=p.identificationDetails||'';openModal('profile-modal')}
  function fillRecord(){ $('#record-form').reset();$('#r-date').value=today();$('#record-modal-title').textContent='Add business record';openModal('record-modal')}
  $('#record-form').addEventListener('submit',async e=>{
    e.preventDefault();const amount=Number($('#r-amount').value);
    if(!Number.isFinite(amount)||amount<=0){toast('Enter a valid amount');return}
    const file=$('#r-file').files[0];
    if(file&&file.size>10*1024*1024){toast('Please attach a file smaller than 10 MB');return}
    let docId=null;
    if(file){
      let inspection;
      try{inspection=await inspectDuplicateDocument(file)}catch(error){toast(`Duplicate check failed: ${error.message}`);return}
      if(inspection.duplicate){toast(`Upload cancelled: this file already exists as "${inspection.duplicate.name}".`);return}
      docId=id();
      try{await filePut(docId,file);documentHashCache.set(docId,inspection.hash)}catch(err){toast('Could not prepare the file for upload');return}
      state.documents.push({id:docId,name:file.name,size:file.size,type:file.type,contentSha256:inspection.hash,createdAt:new Date().toISOString()})
    }
    state.records.push({id:id(),type:$('#r-type').value,date:$('#r-date').value,amount,category:$('#r-category').value,party:$('#r-party').value.trim(),description:$('#r-description').value.trim(),reference:$('#r-reference').value.trim(),note:$('#r-note').value.trim(),documentId:docId,createdAt:new Date().toISOString()});
    save();closeModal('record-modal');toast('Saving business record…')
  });
  function fillDocument(){$('#document-form').reset();openModal('document-modal')}
  $('#document-form').addEventListener('submit',async e=>{
    e.preventDefault();const file=$('#d-file').files[0];
    if(!file){toast('Choose the original document file');return}
    if(file.size>10*1024*1024){toast('Please attach a file smaller than 10 MB');return}
    const issueDate=$('#d-issue-date').value,expiryDate=$('#d-expiry-date').value;
    if(issueDate&&!isValidDateISO(issueDate)||expiryDate&&!isValidDateISO(expiryDate)){toast('Enter valid issue and expiry dates');return}
    if(issueDate&&expiryDate&&expiryDate<issueDate){toast('Expiry date cannot be earlier than issue date');return}
    let inspection;
    try{inspection=await inspectDuplicateDocument(file)}catch(error){toast(`Duplicate check failed: ${error.message}`);return}
    if(inspection.duplicate){toast(`Upload cancelled: this file already exists as "${inspection.duplicate.name}".`);return}
    const docId=id();
    try{await filePut(docId,file);documentHashCache.set(docId,inspection.hash)}catch(err){toast('Could not prepare the file for upload');return}
    state.documents.push({id:docId,name:$('#d-name').value.trim().slice(0,180),size:file.size,type:file.type,contentSha256:inspection.hash,createdAt:new Date().toISOString(),category:$('#d-category').value,issuer:$('#d-issuer').value.trim().slice(0,160),issueDate,expiryDate,note:$('#d-note').value.trim().slice(0,1000)});
    save();closeModal('document-modal');toast('Saving document to private workspace…');
  });
  $('#profile-form').addEventListener('submit',async e=>{
    e.preventDefault();
    const website=$('#p-website').value.trim();
    if(website){try{const url=new URL(website);if(!['http:','https:'].includes(url.protocol))throw new Error('Use an HTTPS or HTTP website URL.')}catch{toast('Enter a valid website URL, including https://');return}}
    const contactEmail=$('#p-contact-email').value.trim();
    if(contactEmail&&!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(contactEmail)){toast('Enter a valid business contact email.');return}
    const logoFile=$('#p-logo').files[0]||null;
    if(logoFile&&(!['image/png','image/jpeg'].includes(logoFile.type)||logoFile.size>2*1024*1024)){toast('Business logo must be a PNG or JPEG no larger than 2 MB.');return}
    const previousLogoPath=state.profile.logoStoragePath||'';
    let nextLogoPath=previousLogoPath;
    if(logoFile){
      const extension=logoFile.type==='image/png'?'png':'jpg';
      nextLogoPath=workspaceId+'/branding/'+id()+'/business-logo.'+extension;
      try{await uploadScannedFile(logoFile,nextLogoPath,logoFile.type,'business logo')}
      catch(error){toast('Could not upload business logo: '+error.message);return}
    }
    state.profile={...state.profile,name:$('#p-name').value.trim(),legalName:$('#p-legal-name').value.trim(),registrationRef:$('#p-registration').value.trim(),offering:$('#p-offering').value.trim(),sector:$('#p-sector').value,industryCategory:$('#p-industry-category').value.trim(),country:$('#p-country').value.trim(),state:$('#p-state').value.trim(),city:$('#p-city').value.trim(),streetAddress:$('#p-address').value.trim(),currency:$('#p-currency').value,start:$('#p-start').value,contact:$('#p-contact').value.trim(),contactEmail,telephone:$('#p-telephone').value.trim(),website,identificationDetails:$('#p-identification').value.trim(),logoStoragePath:nextLogoPath,location:$('#p-city').value.trim()};
    closeModal('profile-modal');
    await save();
    if($('#sync-status').textContent==='Saved'){
      if(previousLogoPath&&previousLogoPath!==nextLogoPath){const {error:deleteError}=await supabase.storage.from(BUCKET).remove([previousLogoPath]);if(deleteError)console.warn('Previous business logo could not be removed',deleteError)}
      $('#p-logo-status').textContent=nextLogoPath?'Business logo stored privately.':'No business logo uploaded.';
      toast('Supplier profile saved.');
    }else{
      if(logoFile){state.profile.logoStoragePath=previousLogoPath;const {error:cleanupError}=await supabase.storage.from(BUCKET).remove([nextLogoPath]);if(cleanupError)console.warn('Could not clean up an uncommitted business logo',cleanupError)}
      render();
      toast('Business profile changes were not saved. Please retry.');
    }
  });
  $('#add-record-main').onclick=fillRecord;$('#add-record-page').onclick=fillRecord;$('#vault-upload').onclick=()=>{fillDocument()};$('#passport-edit').onclick=fillProfile;$('#settings-edit').onclick=fillProfile;
  $('#record-search').addEventListener('input',renderRecords);$('#record-filter').addEventListener('change',renderRecords);
  $('#vault-search')?.addEventListener('input',renderVault);$('#vault-status')?.addEventListener('change',renderVault);
  $('#renewal-prev')?.addEventListener('click',()=>{renewalCalendarCursor=new Date(renewalCalendarCursor.getFullYear(),renewalCalendarCursor.getMonth()-1,1);renderRenewalCalendar()});
  $('#renewal-next')?.addEventListener('click',()=>{renewalCalendarCursor=new Date(renewalCalendarCursor.getFullYear(),renewalCalendarCursor.getMonth()+1,1);renderRenewalCalendar()});
  $('#renewal-current')?.addEventListener('click',()=>{renewalCalendarCursor=new Date();renderRenewalCalendar()});
  $('#renewal-export')?.addEventListener('click',downloadRenewalTaskList);
  $('#renewal-calendar-grid')?.addEventListener('click',event=>{
    const button=event.target.closest('[data-renewal-document]');
    if(!button)return;
    const doc=state.documents.find(item=>item.id===button.dataset.renewalDocument);
    if(!doc)return;
    go('vault');
    $('#vault-search').value=doc.name;
    $('#vault-status').value='all';
    renderVault();
    const target=[...$('#vault-grid').querySelectorAll('[data-doc-id]')].find(item=>item.dataset.docId===doc.id);
    if(target){
      target.style.outline='2px solid #526dff';
      target.style.outlineOffset='3px';
      target.scrollIntoView({behavior:'smooth',block:'center'});
      target.setAttribute('tabindex','-1');
      target.focus({preventScroll:true});
    }
  });
  $('#print-passport').onclick=async()=>{await renderPassport();window.print()};
  $('#issue-passport')?.addEventListener('click',()=>issuePassport().catch(error=>toast(error.message)));
  function download(name,blob){const url=URL.createObjectURL(blob),a=document.createElement('a');a.href=url;a.download=name;a.click();setTimeout(()=>URL.revokeObjectURL(url),1000)}
  function isValidDateISO(value){if(typeof value!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(value))return false;const date=new Date(value+'T00:00:00Z');return Number.isFinite(date.getTime())&&date.toISOString().slice(0,10)===value}
  async function exportBackup(){
    if(state.documents.length>1000||state.records.length>20000||state.checklists.length>500)throw new Error('This workspace exceeds the backup limits of 1,000 documents, 20,000 activity records or 500 buyer checklists.');
    if(state.documents.some(document=>!document.storagePath))throw new Error('Every document must finish syncing before a full backup can be created.');
    const archiveFiles=[];
    const documentManifest=[];
    let totalBytes=0;
    for(const doc of state.documents){
      const {data,error}=await supabase.storage.from(BUCKET).download(doc.storagePath);
      if(error||!data)throw new Error(`Could not back up ${doc.name}: ${error?.message||'private file unavailable'}`);
      const bytes=new Uint8Array(await data.arrayBuffer());
      if(bytes.length>10*1024*1024||Number(doc.size)>0&&bytes.length!==Number(doc.size))throw new Error(`${doc.name}: source file size check failed; the backup was stopped.`);
      totalBytes+=bytes.length;
      if(totalBytes>50*1024*1024)throw new Error('Workspace originals exceed the 50 MB backup limit. Export a smaller workspace or divide it into separate workspaces.');
      const path=`documents/${doc.id}/${safeObjectName(doc.name)}`;
      archiveFiles.push({name:path,data:bytes});
      const {storagePath, ...metadata}=doc;
      documentManifest.push({...metadata,archivePath:path});
    }
    const payload={
      format:'proofport-full-backup-v1',
      exportedAt:new Date().toISOString(),
      businessProfile:state.profile,
      documents:documentManifest,
      records:state.records,
      checklists:state.checklists,
      note:'This portable backup contains the current original file for each document. Older document versions remain in the source workspace version history and are not included in this portable archive.'
    };
    const manifestBytes=new TextEncoder().encode(JSON.stringify(payload,null,2));
    if(totalBytes+manifestBytes.byteLength>50*1024*1024)throw new Error('Original files plus backup metadata exceed the 50 MB ZIP limit. Remove files or export a smaller workspace.');
    archiveFiles.unshift({name:'backup.json',data:manifestBytes});
    download(`proofport-full-backup-${today()}.zip`,createZipStore(archiveFiles));
    toast(`Full backup downloaded · ${documentManifest.length} original file(s) included.`);
  }
  async function restoreBackupFile(file){
    if(!['owner','admin'].includes(activeRole)){throw new Error('Only a workspace owner or admin can restore workspace data.')}
    let payload;let files=new Map();
    if(file.name.toLowerCase().endsWith('.json')){
      payload=JSON.parse(await file.text());
      if(payload.format!=='proofport-metadata-export-v1')throw new Error('Unsupported JSON backup format.');
    }else{
      const entries=await readZipStore(file,{maxBytes:50*1024*1024,maxEntries:1001});
      files=new Map(entries.map(entry=>[entry.name,entry.data]));
      const metadata=files.get('backup.json');
      if(!metadata)throw new Error('The ZIP does not contain backup.json.');
      payload=JSON.parse(new TextDecoder().decode(metadata));
      if(payload.format!=='proofport-full-backup-v1')throw new Error('Unsupported ProofPort backup archive.');
    }
    if(!payload||!payload.businessProfile&&!payload.profile||!Array.isArray(payload.documents)||!Array.isArray(payload.records)||!Array.isArray(payload.checklists)){
      if(payload?.format==='proofport-metadata-export-v1'){
        if(!payload.profile||!Array.isArray(payload.documents)||!Array.isArray(payload.records)||!Array.isArray(payload.checklists))throw new Error('The metadata backup structure is incomplete.');
      }else throw new Error('The backup structure is incomplete.');
    }
    if(payload.documents.length>1000||payload.records.length>20000||payload.checklists.length>500)throw new Error('The backup exceeds ProofPort restore limits.');
    const legacy=payload.format==='proofport-metadata-export-v1';
    const sourceProfile=payload.businessProfile||payload.profile||{};
    const sourceDocuments=payload.documents;
    const docIdMap=new Map();
    const restoredDocuments=[];
    const uploadedPaths=[];
    let totalBytes=0;
    try{
      for(const source of sourceDocuments){
        const archivePath=source.archivePath;
        const bytes=archivePath?files.get(archivePath):null;
        if(!bytes)continue; // Legacy metadata-only exports contain no source files.
        const fileType=String(source.type||source.mimeType||source.mime_type||'');
        const fileBlob=new Blob([bytes],{type:fileType});
        if(!isAcceptedDocument({type:fileType,size:bytes.length}))throw new Error(`${source.name||'Document'}: unsupported file type or size in backup.`);
        totalBytes+=bytes.length;
        if(totalBytes>50*1024*1024)throw new Error('Restored originals exceed the 50 MB limit.');
        const newDocumentId=id();
        const path=getStoragePath(workspaceId,newDocumentId,source.name||'restored-document');
        await uploadScannedFile(fileBlob,path,fileType,source.name||'restored document');
        uploadedPaths.push(path);
        docIdMap.set(source.id,newDocumentId);
        restoredDocuments.push({
          id:newDocumentId,name:String(source.name||'Restored document').slice(0,180),
          size:bytes.length,type:fileType,category:source.category||'Other',issuer:source.issuer||'',
          issueDate:source.issueDate||source.issue_date||'',expiryDate:source.expiryDate||source.expiry_date||'',
          note:source.note||'Restored from a ProofPort backup',storagePath:path,
          versionNumber:1,createdAt:source.createdAt||new Date().toISOString()
        });
      }

      const restoredRecords=payload.records.map(record=>({
        ...record,id:id(),documentId:record.documentId&&docIdMap.has(record.documentId)?docIdMap.get(record.documentId):null
      }));
      const restoredChecklists=payload.checklists.map(checklist=>({
        ...checklist,id:id(),
        requirements:(checklist.requirements||[]).map(requirement=>({
          ...requirement,id:id(),
          documentId:requirement.documentId&&docIdMap.has(requirement.documentId)?docIdMap.get(requirement.documentId):null
        }))
      }));
      const profile=sourceProfile;
      const confirmation=[
        `Backup date: ${payload.exportedAt||'not recorded'}`,
        `Original files to restore: ${restoredDocuments.length}`,
        `Activity records to add: ${restoredRecords.length}`,
        `Buyer checklists to add: ${restoredChecklists.length}`,
        legacy?'This is an older metadata-only export. It restores the profile, activity records and checklists only; document metadata and original files cannot be recreated from this format.':'Current original document files will be uploaded to this workspace’s private bucket.',
        'Restore merges the backup into the active workspace and replaces its business profile. Existing records are not deleted. Document IDs are regenerated to avoid collisions.'
      ].join('\n');
      if(!confirm(confirmation+'\n\nContinue restoring into this workspace?')){
        if(uploadedPaths.length)await supabase.storage.from(BUCKET).remove(uploadedPaths);
        return;
      }
      const previousState=state;
      state={
        ...state,
        profile:{
          name:profile.name||'',
          legalName:profile.legalName||profile.legal_name||'',
          registrationRef:profile.registrationRef||profile.registration_ref||'',
          offering:profile.offering||'',
          sector:profile.sector||'Retail & trade',
          industryCategory:profile.industryCategory||profile.industry_category||'',
          country:profile.country||'Nigeria',
          state:profile.state||'',
          city:profile.city||profile.location||'',
          streetAddress:profile.streetAddress||profile.street_address||'',
          currency:profile.currency||'NGN',
          start:profile.start||profile.operating_since||'',
          contact:profile.contact||'',
          contactEmail:profile.contactEmail||profile.contact_email||'',
          telephone:profile.telephone||'',
          website:profile.website||'',
          identificationDetails:profile.identificationDetails||profile.identification_details||'',
          // Preserve a logo only when it already belongs to this destination workspace.
          // A backup from another workspace must never retain an inaccessible foreign storage path.
          logoStoragePath:(typeof profile.logoStoragePath==='string'
            && profile.logoStoragePath.startsWith(workspaceId + '/branding/')
            && !profile.logoStoragePath.includes('..'))?profile.logoStoragePath:'',
          location:profile.location||profile.city||''
        },
        documents:[...state.documents,...restoredDocuments],
        records:[...state.records,...restoredRecords],
        checklists:[...state.checklists,...restoredChecklists]
      };
      render();
      setSyncStatus('Restoring…');
      try{
        await syncCloudState();
        setSyncStatus('Saved');
        try{await refreshDocumentVersions()}catch{}
        toast(`Backup restored · ${restoredDocuments.length} original file(s), ${restoredRecords.length} records and ${restoredChecklists.length} checklists added.`);
      }catch(error){
        // Keep the imported in-memory state and uploaded files so the owner can retry;
        // deleting objects after a partial database write could orphan metadata.
        setSyncStatus('Restore needs retry');
        console.error('ProofPort backup restore incomplete',error);
        throw new Error(`Restore was only partially saved. Do not remove the uploaded backup objects. Retry syncing or inspect this workspace before retrying: ${error.message}`);
      }
    }catch(error){
      if(!state.documents.some(document=>uploadedPaths.includes(document.storagePath))&&uploadedPaths.length){
        await supabase.storage.from(BUCKET).remove(uploadedPaths).catch(()=>{});
      }
      throw error;
    }
  }
  $('#backup-export').onclick=()=>exportBackup().catch(error=>toast(error.message));
  $('#quick-export').onclick=()=>exportBackup().catch(error=>toast(error.message));
  $('#backup-restore')?.addEventListener('click',()=>$('#backup-restore-file').click());
  $('#backup-restore-file')?.addEventListener('change',async event=>{
    const file=event.target.files?.[0];if(!file)return;
    try{await restoreBackupFile(file)}catch(error){toast(error.message||'Backup restore failed')}
    finally{event.target.value=''}
  });
  $('#csv-export').onclick=()=>{const rows=[['date','type','amount','currency','category','counterparty','description','reference','document_attached'],...state.records.map(r=>[r.date,r.type,r.amount,state.profile.currency,r.category,r.party,r.description,r.reference,!!r.documentId])];const csv=rows.map(row=>row.map(csvCell).join(',')).join('\r\n');download('proofport-records-'+today()+'.csv',new Blob([csv],{type:'text/csv;charset=utf-8'}));toast('CSV exported')};
  async function clearWorkspace(confirmFirst=true){if(!['owner','admin'].includes(activeRole)){toast('Only workspace owners and admins can clear all workspace data.');return}if(confirmFirst&&!confirm('Delete all ProofPort records, documents, document versions and profile data from this workspace? Create a full ZIP backup first if needed.'))return;state={profile:{name:'',registrationRef:'',offering:'',sector:'Retail & trade',country:'Nigeria',currency:'NGN',start:'',contact:'',location:''},records:[],documents:[],checklists:[]};save();toast('Workspace changes queued')};
  $('#reset-data').onclick=()=>clearWorkspace(true);
  // CSV import: supported columns include date, amount, type/direction, description/narration, category, counterparty/party, reference.
  const importBtn=document.createElement('input');importBtn.type='file';importBtn.accept='.csv,text/csv';importBtn.className='hide';document.body.append(importBtn);const importControl=document.createElement('button');importControl.className='btn small';importControl.textContent='↑ Import CSV';$('#csv-export').before(importControl);importControl.onclick=()=>importBtn.click();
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

  function renderRetentionSettings(){
    const canManage=['owner','admin'].includes(activeRole);
    const deleteCard=$('#delete-account-card');
    if(deleteCard)deleteCard.hidden=!retentionSchemaReady;
    const fields=[['#retention-documents','documents_after_days'],['#retention-activity','activity_after_days'],['#retention-checklists','checklists_after_days']];
    for(const [selector,key] of fields){const control=$(selector);if(control){control.value=retentionPolicy[key]===null||retentionPolicy[key]===undefined?'':String(retentionPolicy[key]);control.disabled=!canManage;}}
    const button=$('#retention-save');if(button)button.disabled=!canManage||!retentionSchemaReady;
    const note=$('#retention-policy-status');
    if(note)note.textContent=!retentionSchemaReady
      ?'Data retention controls are not installed in this environment yet. No records are automatically deleted.'
      :canManage
        ?'No automatic deletion is applied to categories set to “Keep until manually deleted”.'
        :'Only workspace owners and admins can change retention settings.';
    for(const [selector] of fields){const control=$(selector);if(control)control.disabled=!canManage||!retentionSchemaReady;}
  }
  $('#retention-policy-form')?.addEventListener('submit',async event=>{
    event.preventDefault();
    if(!retentionSchemaReady){toast('Data retention controls are not installed in this environment yet.');return}
    if(!['owner','admin'].includes(activeRole)){toast('Only workspace owners and admins can change data retention.');return}
    const parse=selector=>{const raw=$(selector).value;if(raw==='')return null;const value=Number(raw);if(!Number.isInteger(value)||value<30||value>3650)throw new Error('Choose a retention period from 30 to 3,650 days.');return value};
    const button=$('#retention-save');button.disabled=true;
    try{
      const next={documents_after_days:parse('#retention-documents'),activity_after_days:parse('#retention-activity'),checklists_after_days:parse('#retention-checklists'),workspace_id:workspaceId,updated_by:user.id,updated_at:new Date().toISOString()};
      const {data,error}=await supabase.from('proofport_retention_policies').upsert(next,{onConflict:'workspace_id'}).select('documents_after_days,activity_after_days,checklists_after_days,updated_at').single();
      if(error)throw new Error(error.message);
      retentionPolicy=data;renderRetentionSettings();toast('Data retention policy saved. Scheduled cleanup only applies to data older than the selected periods.');
    }catch(error){toast('Retention settings were not saved: '+error.message);renderRetentionSettings()}
    finally{button.disabled=false}
  });
  $('#delete-account-form')?.addEventListener('submit',async event=>{
    event.preventDefault();
    const password=$('#delete-account-password').value;
    const phrase=$('#delete-account-confirmation').value.trim();
    if(phrase!=='DELETE'){toast('Type DELETE to confirm account removal.');return}
    if(!password){toast('Enter your current password to re-authenticate.');return}
    if(!user.email){toast('This account has no password-based email identity. Contact support to request deletion.');return}
    if(!confirm('This permanently deletes your ProofPort account and any sole-member workspaces. Shared workspaces are protected. Download your ZIP backup first. Continue?'))return;
    const button=$('#delete-account-submit');button.disabled=true;const previous=button.textContent;button.textContent='Verifying and deleting…';
    try{
      const {error:reauthError}=await supabase.auth.signInWithPassword({email:user.email,password});
      if(reauthError)throw new Error('Password verification failed. Check your current password and retry.');
      const {data,error}=await supabase.functions.invoke('proofport-delete-account',{body:{confirmation:'DELETE'}});
      if(error||!data?.success){
        let message=data?.error||error?.message||'Account deletion could not be completed.';
        if(error){try{const body=await error.context?.json();message=body?.error||message}catch{}}
        throw new Error(message);
      }
      await supabase.auth.signOut({scope:'local'}).catch(()=>{});
      window.location.replace('/');
    }catch(error){toast(error.message||'Account deletion failed. Your account was not confirmed as deleted.')}
    finally{button.disabled=false;button.textContent=previous;$('#delete-account-password').value=''}
  });
  function renderWorkspaceControls(){
    const select=$('#workspace-select');
    if(select){
      select.innerHTML=availableWorkspaces.map(item=>`<option value="${escapeHtml(item.id)}">${escapeHtml(item.name)} · ${escapeHtml(item.role)}</option>`).join('');
      select.value=workspaceId;
    }
    const notice=$('#workspace-role-notice');
    if(notice)notice.hidden=activeRole!=='viewer';
    const createButton=$('#workspace-create');
    if(createButton)createButton.disabled=activeRole==='viewer';
    const canEdit=activeRole!=='viewer';
    ['#profile-form','#record-form','#document-form','#checklist-form'].forEach(selector=>{
      const form=$(selector);if(!form)return;
      form.querySelectorAll('input,select,textarea,button[type="submit"]').forEach(control=>{control.disabled=!canEdit});
    });
    ['#add-record-main','#add-record-page','#vault-upload','#checklist-starter','#passport-edit','#settings-edit'].forEach(selector=>{
      const control=$(selector);if(control)control.disabled=!canEdit;
    });
  }
  async function refreshTeamMembers(){
    if(!['owner','admin'].includes(activeRole)){teamMembers=[];renderTeamMembers();return}
    const {data,error}=await supabase.functions.invoke('proofport-manage-members',{body:{workspaceId,action:'list'}});
    if(error||!Array.isArray(data?.members))throw new Error(error?.message||data?.error||'Workspace members could not be loaded');
    teamMembers=data.members;renderTeamMembers();
  }
  function renderTeamMembers(){
    const host=$('#team-member-list');if(!host)return;
    const canManage=['owner','admin'].includes(activeRole);
    host.dataset.workspaceRole=activeRole;
    const inviteForm=$('#team-invite-form');
    if(inviteForm){
      inviteForm.hidden=false;
      inviteForm.style.display='grid';
      inviteForm.querySelectorAll('input,select,button').forEach(control=>{control.disabled=!canManage});
    }
    const adminOption=$('#team-invite-role')?.querySelector('option[value="admin"]');if(adminOption)adminOption.hidden=activeRole!=='owner';
    if(!canManage){host.innerHTML='<p class="footer-note">Only workspace owners and admins can view or manage the team roster.</p>';return}
    host.innerHTML=teamMembers.length?teamMembers.map(member=>{
      const protectedMember=member.is_owner||(activeRole==='admin'&&member.role==='admin');
      const roleOptions=(member.is_owner?['owner']:['member','viewer',...(activeRole==='owner'?['admin']:[])]).map(role=>`<option value="${role}" ${member.role===role?'selected':''}>${role}</option>`).join('');
      return `<div class="provenance-row"><span><b>${escapeHtml(member.display_name||member.email||member.user_id)}</b><small style="display:block;color:#77839a;margin-top:3px">${escapeHtml(member.email||'Email not recorded')} · Added ${fmtDate(String(member.created_at).slice(0,10))}</small></span><span style="display:flex;align-items:center;gap:7px;flex-wrap:wrap"><select class="field" data-member-role="${member.user_id}" ${protectedMember?'disabled':''}>${roleOptions}</select>${protectedMember?'':`<button class="btn small danger" data-remove-member="${member.user_id}">Remove</button>`}</span></div>`;
    }).join(''):'<p>No team members found.</p>';
    $$('[data-member-role]').forEach(control=>control.addEventListener('change',()=>manageWorkspaceMember('update_role',control.dataset.memberRole,control.value).catch(error=>toast(error.message))));
    $$('[data-remove-member]').forEach(button=>button.addEventListener('click',()=>manageWorkspaceMember('remove',button.dataset.removeMember).catch(error=>toast(error.message))));
  }
  async function manageWorkspaceMember(action,userId,role){
    if(!['owner','admin'].includes(activeRole))throw new Error('Only workspace owners and admins can manage members.');
    const text=action==='remove'?'Remove this person’s access to the selected workspace?':'Change this member’s workspace role?';
    if(!confirm(text))return;
    const {data,error}=await supabase.functions.invoke('proofport-manage-members',{body:{workspaceId,action,userId,role}});
    if(error||!data?.success)throw new Error(error?.message||data?.error||'Workspace membership update failed');
    await refreshTeamMembers();toast(action==='remove'?'Workspace access removed.':'Workspace role updated.');
  }
  $('#team-invite-form')?.addEventListener('submit',async event=>{
    event.preventDefault();
    if(!['owner','admin'].includes(activeRole)){toast('Only workspace owners and admins can invite members.');return}
    const email=$('#team-invite-email').value.trim().toLowerCase(),role=$('#team-invite-role').value;
    if(!email){toast('Enter the member email address.');return}
    const button=$('#team-invite-submit');button.disabled=true;const previous=button.textContent;button.textContent='Adding…';
    try{
      const {data,error}=await supabase.functions.invoke('proofport-manage-members',{body:{workspaceId,action:'invite',email,role}});
      if(error||!data?.success)throw new Error(error?.message||data?.error||'Member invitation failed');
      $('#team-invite-email').value='';await refreshTeamMembers();
      toast(data.invitation_sent?'Invitation email sent. The new member must accept and sign in.':'Existing ProofPort account added to this workspace.');
    }catch(error){toast(error.message||'Member invitation failed')}
    finally{button.disabled=false;button.textContent=previous}
  });

  async function refreshNotifications(){
    notifications=await checked(supabase.from('proofport_notifications').select('*')
      .eq('workspace_id',workspaceId).order('created_at',{ascending:false}).limit(100),'Workspace notifications');
    renderNotifications();
  }
  function renderNotifications(){
    const host=$('#notification-list');if(!host)return;
    const visible=notifications.filter(item=>!item.dismissed_at&&item.in_app_enabled!==false);
    const unread=visible.filter(item=>!item.read_at).length;
    const count=$('#notification-count');if(count)count.textContent=unread?String(unread):'';
    const pageCount=$('#notification-unread-count');if(pageCount)pageCount.textContent=unread+' unread';
    const preferenceToggle=$('#notification-inapp-enabled');
    if(preferenceToggle)preferenceToggle.checked=notificationPreference.in_app_enabled!==false;
    const emailPreferenceToggle=$('#notification-email-enabled');
    if(emailPreferenceToggle)emailPreferenceToggle.checked=notificationPreference.email_enabled===true;
    const selectedExpiryDays=Array.isArray(notificationPreference.expiry_alert_days)?notificationPreference.expiry_alert_days:[30,7,0];
    $$('[data-expiry-alert-day]').forEach(input=>{input.checked=selectedExpiryDays.includes(Number(input.value));});
    const kindLabels={
      document_uploaded:'Evidence upload',document_replaced:'Evidence replacement',
      document_metadata_updated:'Evidence details',business_profile_created:'Business profile',
      profile_updated:'Business profile',checklist_created:'Buyer checklist',
      checklist_updated:'Buyer checklist',requirement_added:'Buyer requirement',
      requirement_updated:'Buyer requirement',evidence_mapped:'Evidence matching',
      requirement_reviewed:'Requirement review',subscription_changed:'Billing update',
      expires_in_30_days:'Renewal reminder',expires_in_7_days:'Renewal reminder',expired:'Expired evidence'
    };
    function destinationFor(item){
      if(item.entity_type==='document')return 'vault';
      if(item.entity_type==='checklist'||item.entity_type==='requirement')return 'checklists';
      if(item.entity_type==='subscription')return 'billing';
      return 'overview';
    }
    host.innerHTML=visible.length?visible.map(item=>{
      const customReminder=item.notification_type.match(/^expires_in_(\\d+)_days$/);
      const detail=item.expiry_date?'Expires '+fmtDate(item.expiry_date):(kindLabels[item.notification_type]||(customReminder?'Renewal reminder · '+customReminder[1]+' days':'Workspace activity'));
      const destination=item.entity_type?destinationFor(item):'vault';
      const destinationLabel=destination==='vault'?'Open evidence vault':destination==='checklists'?'Open buyer checklists':destination==='billing'?'Open billing':'Open dashboard';
      const readButton=item.read_at?'':'<button class="btn small" data-read-notification="'+escapeHtml(item.id)+'">Mark read</button>';
      return '<article class="card" style="padding:14px;margin-bottom:10px"><div class="card-head"><div><b>'+escapeHtml(item.title)+'</b><p>'+fmtDate(String(item.created_at).slice(0,10))+' · '+escapeHtml(detail)+'</p></div><i class="pill '+(item.read_at?'self':'warn')+'">'+(item.read_at?'Read':'Unread')+'</i></div><p style="font-size:11px;line-height:1.6;margin:8px 0">'+escapeHtml(item.message)+'</p><div style="display:flex;gap:8px;flex-wrap:wrap">'+readButton+'<button class="btn small" data-dismiss-notification="'+escapeHtml(item.id)+'">Dismiss</button><button class="btn small" data-goto="'+destination+'">'+destinationLabel+'</button></div></article>';
    }).join(''):'<div class="empty"><strong>No notifications yet</strong>Workspace events and document-expiry reminders will appear here for the active business.</div>';
    $$('[data-read-notification]').forEach(button=>button.addEventListener('click',()=>updateNotification(button.dataset.readNotification,{read_at:new Date().toISOString()})));
    $$('[data-dismiss-notification]').forEach(button=>button.addEventListener('click',()=>updateNotification(button.dataset.dismissNotification,{dismissed_at:new Date().toISOString()})));
    host.querySelectorAll('[data-goto]').forEach(button=>button.addEventListener('click',()=>go(button.dataset.goto)));
  }
  $('#notification-expiry-days')?.addEventListener('change',async()=>{
    const container=$('#notification-expiry-days');
    const selected=[...container.querySelectorAll('[data-expiry-alert-day]:checked')].map(input=>Number(input.value)).sort((a,b)=>b-a);
    if(selected.length>8){toast('Choose up to eight expiry reminder windows.');renderNotifications();return}
    const {data,error}=await supabase.from('proofport_notification_preferences').upsert({
      workspace_id:workspaceId,user_id:user.id,expiry_alert_days:selected,updated_at:new Date().toISOString()
    },{onConflict:'workspace_id,user_id'}).select('*').single();
    if(error){toast('Expiry reminder settings were not saved: '+error.message);renderNotifications();return}
    notificationPreference=data;
    toast(selected.length?'Expiry reminder windows saved.':'Expiry reminders disabled for this workspace member.');
  });
  $('#notification-email-enabled')?.addEventListener('change',async event=>{
    const enabled=Boolean(event.target.checked);
    const {data,error}=await supabase.from('proofport_notification_preferences').upsert({
      workspace_id:workspaceId,user_id:user.id,email_enabled:enabled,updated_at:new Date().toISOString()
    },{onConflict:'workspace_id,user_id'}).select('*').single();
    if(error){event.target.checked=!enabled;toast('Email preference was not saved: '+error.message);return}
    notificationPreference=data;
    toast(enabled?'Email alerts enabled. Delivery will begin after the ProofPort sender is configured.':'Email alerts disabled for this workspace.');
  });
  $('#notification-inapp-enabled')?.addEventListener('change',async event=>{
    const enabled=Boolean(event.target.checked);
    const {data,error}=await supabase.from('proofport_notification_preferences').upsert({
      workspace_id:workspaceId,user_id:user.id,in_app_enabled:enabled,updated_at:new Date().toISOString()
    },{onConflict:'workspace_id,user_id'}).select('*').single();
    if(error){event.target.checked=!enabled;toast('Notification preference was not saved: '+error.message);return}
    notificationPreference=data;
    toast(enabled?'In-app activity alerts enabled.':'New in-app activity alerts paused for this workspace.');
  });
  function renderRenewalCalendar(){
    const host=$('#renewal-calendar-grid');if(!host)return;
    const year=renewalCalendarCursor.getFullYear(),month=renewalCalendarCursor.getMonth();
    const calendar=buildRenewalCalendar(state.documents,year,month);
    $('#renewal-month-label').textContent=new Intl.DateTimeFormat('en-NG',{month:'long',year:'numeric'}).format(new Date(Date.UTC(year,month,1)));
    const weekdayLabels=['Sun','Mon','Tue','Wed','Thu','Fri','Sat'];
    const cells=[];
    for(let blank=0;blank<calendar.firstWeekday;blank++)cells.push('<div aria-hidden="true" style="min-height:82px;border:1px solid #eff1f5;border-radius:9px;background:#fafbfe"></div>');
    for(let day=1;day<=calendar.daysInMonth;day++){
      const date=`${year}-${String(month+1).padStart(2,'0')}-${String(day).padStart(2,'0')}`;
      const events=calendar.eventsByDate[date]||[];
      const todayCell=date===today();
      const items=events.map(event=>`<button type="button" class="btn small" title="${escapeHtml(event.name)} · ${escapeHtml(event.category)}" data-renewal-document="${escapeHtml(event.id)}" style="display:block;width:100%;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;margin-top:4px;padding:4px 5px;font-size:9px">${escapeHtml(event.name)}</button>`).join('');
      cells.push(`<div style="min-height:82px;min-width:0;padding:6px;border:1px solid ${todayCell?'#526dff':'#eff1f5'};border-radius:9px;background:${todayCell?'#f3f5ff':'#fff'}"><b style="font-size:10px">${day}</b>${items||'<div style="font-size:9px;color:#a0a8b7;margin-top:8px">—</div>'}</div>`);
    }
    host.innerHTML=weekdayLabels.map(day=>`<div style="padding:5px 2px;text-align:center;color:#6f7b91;font-size:10px;font-weight:700">${day}</div>`).join('')+cells.join('');
    const dueCount=calendar.events.length;
    $('#renewal-calendar-summary').textContent=dueCount?`${dueCount} document expiry date${dueCount===1?'':'s'} this month. Select a document to open it in the vault.`:'No documents have expiry dates in this month.';
  }
  function downloadRenewalTaskList(){
    const tasks=buildRenewalTasks(state.documents,today(),90);
    const csv=renewalTasksToCsv(tasks);
    download(`proofport-renewal-tasks-${today()}.csv`,new Blob([csv],{type:'text/csv;charset=utf-8'}));
    toast(tasks.length?`Renewal task list downloaded · ${tasks.length} task(s).`:'Downloaded an empty renewal task template; no expired or next-90-day expiries are recorded.');
  }
  async function updateNotification(notificationId,changes){
    const {data,error}=await supabase.from('proofport_notifications').update(changes)
      .eq('workspace_id',workspaceId).eq('id',notificationId)
      .select('*').single();
    if(error)throw new Error(`Notification update failed: ${error.message}`);
    notifications=notifications.map(item=>item.id===notificationId?data:item);
    renderNotifications();
  }

  function renderBilling(){
    const plan=(activePlan.plan_key||'free').toLowerCase();
    const status=(activePlan.status||'free').replaceAll('_',' ');
    const current=$('#billing-current-plan');
    if(current)current.textContent=({free:'Founding pilot',supplier:'Supplier',team:'Business team',consultant:'Consultant'})[plan]||'Founding pilot';
    const stateLabel=$('#billing-status');
    if(stateLabel)stateLabel.textContent=status==='free'?'No paid subscription':status.charAt(0).toUpperCase()+status.slice(1);
    const period=$('#billing-period-end');
    if(period)period.textContent=activePlan.current_period_end?fmtDate(activePlan.current_period_end.slice(0,10)):'Not scheduled';
    const host=$('#billing-plans');
    if(host){
      host.innerHTML=availablePlans.map(item=>{
        const amount=Number(item.amount_minor);
        const priced=item.is_active&&Number.isSafeInteger(amount)&&amount>0;
        let price='Pricing not configured';
        if(priced){
          try{price=new Intl.NumberFormat('en-NG',{style:'currency',currency:item.currency,maximumFractionDigits:0}).format(amount/100)+` / ${item.billing_period_days} days`}
          catch{price=`${item.currency} ${(amount/100).toLocaleString()} / ${item.billing_period_days} days`}
        }
        const already=activePlan.plan_key===item.plan_key&&activePlan.status==='active'&&activePlan.current_period_end&&new Date(activePlan.current_period_end).getTime()>Date.now();
        return `<article class="billing-card"><span class="pill ${priced?'current':'self'}">${priced?'Available in configured mode':'Not enabled'}</span><h3>${escapeHtml(item.display_name)}</h3><p>${escapeHtml(item.description||'ProofPort supplier tools.')}</p><b>${escapeHtml(price)}</b><button class="btn ${priced?'primary':''} small" style="margin-top:12px;width:100%;justify-content:center" data-buy-plan="${escapeHtml(item.plan_key)}" ${!priced||already||!['owner','admin'].includes(activeRole)?'disabled':''}>${already?'Current plan active':priced?'Continue to secure checkout':'Price not approved yet'}</button></article>`;
      }).join('');
    }
    const attempts=$('#billing-attempts');
    if(attempts){
      attempts.innerHTML=recentPaymentAttempts.length?recentPaymentAttempts.map(item=>{
        const amount=new Intl.NumberFormat('en-NG',{style:'currency',currency:item.currency||'NGN',maximumFractionDigits:0}).format(Number(item.amount_minor||0)/100);
        const label=item.status==='succeeded'?'Paid':item.status==='pending'?'Awaiting provider confirmation':item.status==='failed'?'Failed':'Expired';
        return `<div class="provenance-row"><span>${escapeHtml(item.plan_key)} · ${fmtDate(item.created_at.slice(0,10))}<small style="display:block;color:#77839a;margin-top:3px">${escapeHtml(item.reference)}</small></span><b>${escapeHtml(amount)} · ${escapeHtml(label)}</b></div>`;
      }).join(''):'<p>No payment attempts yet.</p>';
    }
  }
  $('#workspace-select')?.addEventListener('change',event=>{
    if(!availableWorkspaces.some(item=>item.id===event.target.value))return;
    localStorage.setItem(`proofport-active-workspace:${user.id}`,event.target.value);
    window.location.reload();
  });
  $('#workspace-create')?.addEventListener('click',async()=>{
    if(activeRole==='viewer'){toast('A read-only member cannot create a business workspace.');return}
    const name=prompt('Enter the supplier business name (2–100 characters):');
    if(name===null)return;
    if(name.trim().length<2||name.trim().length>100){toast('Business name must be between 2 and 100 characters.');return}
    const button=$('#workspace-create');button.disabled=true;
    try{
      const {data,error}=await supabase.rpc('proofport_create_workspace',{p_name:name.trim()});
      if(error)throw error;
      if(!data)throw new Error('The database did not return a new workspace ID.');
      localStorage.setItem(`proofport-active-workspace:${user.id}`,data);
      window.location.reload();
    }catch(error){
      const detail=String(error?.message||'').includes('Free accounts can own one supplier workspace')
        ?'Free accounts can own one supplier workspace. Activate a paid plan on an existing workspace to unlock the account-level workspace allowance.'
        :String(error?.message||'').includes('five-workspace limit')
          ?'This account has reached its five-workspace limit.'
          :`Could not create business: ${error.message}`;
      toast(detail);button.disabled=false
    }
  });
  $('#billing-plans')?.addEventListener('click',async event=>{
    const button=event.target.closest('[data-buy-plan]');
    if(!button)return;
    if(!['owner','admin'].includes(activeRole)){toast('Only the workspace owner or admin can manage billing.');return}
    const planKey=button.dataset.buyPlan;
    const plan=availablePlans.find(item=>item.plan_key===planKey);
    if(!plan||!plan.is_active||!(Number(plan.amount_minor)>0)){toast('This plan is not priced or enabled yet.');return}
    button.disabled=true;const previousText=button.textContent;button.textContent='Preparing secure checkout…';
    try{
      const {data,error}=await supabase.functions.invoke('paystack-initialize',{body:{workspaceId,planKey}});
      if(error)throw new Error(await getPaystackCheckoutErrorMessage(error,data));
      if(!data?.authorization_url)throw new Error(data?.error||'Paystack checkout was not initialized');
      const checkoutUrl=new URL(data.authorization_url);
      if(checkoutUrl.protocol!=='https:'||checkoutUrl.hostname!=='checkout.paystack.com')throw new Error('The checkout URL did not pass host validation');
      window.location.assign(checkoutUrl.toString());
    }catch(error){
      const message=error.message||'Checkout could not be started. Please try again.';
      const notice=$('#billing-checkout-message');
      if(notice)notice.textContent=message;
      toast(message);
      button.disabled=false;
      button.textContent=previousText;
    }
  });
  $('#assistant-form')?.addEventListener('submit',sendAssistantMessage);
  $('#assistant-new-chat')?.addEventListener('click',startNewAssistantConversation);
  $('#assistant-load-older')?.addEventListener('click',loadOlderAssistantMessages);
  render();
  renderAssistantDocumentPicker();
  const returnedParams=new URLSearchParams(location.search);
  const returnedReference=returnedParams.get('reference')||returnedParams.get('trxref');
  if(returnedReference){
    const attempt=recentPaymentAttempts.find(item=>item.reference===returnedReference);
    const notice=$('#billing-checkout-message');
    if(notice)notice.textContent=attempt?.status==='succeeded'
      ? 'Payment verified. Your workspace plan is active.'
      : attempt?.status==='failed'
        ? 'The payment attempt was not completed. No plan was activated.'
        : 'Payment return received. ProofPort activates paid plans only after the signed Paystack webhook confirms the transaction.';
    returnedParams.delete('reference');returnedParams.delete('trxref');
    history.replaceState({},'',location.pathname+(returnedParams.toString()?'?'+returnedParams.toString():'')+location.hash);
  }
  setSyncStatus('Connected');
  if('serviceWorker' in navigator && location.protocol.startsWith('http'))navigator.serviceWorker.register('./sw.js').catch(()=>{});
};
