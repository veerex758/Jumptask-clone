"""Browser-level signup to first supplier business onboarding test.
All Supabase calls are mocked; live Auth triggers/RLS are covered by the SQL test.
No real credentials or users are created by this browser test.
"""
from __future__ import annotations
import base64, io, json, os, shutil, socket, subprocess, tempfile, time, urllib.request, zipfile
from pathlib import Path
from playwright.sync_api import sync_playwright

DOCUMENT_BYTES = b"%PDF-1.4\\nProofPort synthetic test document\\n%%EOF\\n"

ROOT=Path(__file__).resolve().parent
HOST="127.0.0.1"
def available_port():
    with socket.socket() as sock:
        sock.bind((HOST,0))
        return sock.getsockname()[1]
PORT=available_port()
BASE_URL=f"http://{HOST}:{PORT}"
SUPABASE_ORIGIN="https://cszkhqmdfvhvyxfqpcyv.supabase.co"
USER_ID="12121212-1212-4121-8121-121212121212"
WORKSPACE_ID="34343434-3434-4434-8434-343434343434"
created_profiles=[]
requests_seen=[]
membership_actions=[]
review_actions=[]
issued_passports=[]
scanned_uploads=[]
team_members=[{
  "user_id":USER_ID,"role":"owner","created_at":"2026-12-11T12:00:00Z",
  "email":"onboarding@example.invalid","display_name":"Onboarding Supplier","is_owner":True
}]
TEAM_MEMBER_ID="53535353-5353-4353-8353-535353535353"

def base64url_json(value):
    encoded=base64.urlsafe_b64encode(json.dumps(value,separators=(",",":")).encode()).decode()
    return encoded.rstrip("=")

RECOVERY_ACCESS_TOKEN=(
    base64url_json({"alg":"HS256","typ":"JWT"})+"."
    +base64url_json({"sub":USER_ID,"aud":"authenticated","role":"authenticated","exp":1893456000,"email":"onboarding@example.invalid"})
    +".mock-signature"
)
RECOVERY_REFRESH_TOKEN=base64.urlsafe_b64encode(os.urandom(24)).decode().rstrip("=")
SIGNUP_TEST_PASSWORD="SignupTest-"+os.urandom(8).hex()+"!Aa9"
RECOVERY_TEST_PASSWORD="RecoveryTest-"+os.urandom(8).hex()+"!Aa9"
password_update_count=0

def wait_for_server(process,timeout=30):
    deadline=time.monotonic()+timeout
    last_error=None
    while time.monotonic()<deadline:
        if process.poll() is not None:
            log_file.seek(0)
            raise RuntimeError("Vite exited before the onboarding test origin became ready:\\n"+log_file.read())
        try:
            with urllib.request.urlopen(BASE_URL,timeout=2) as response:
                if response.status==200:return
        except Exception as error:
            last_error=error
            time.sleep(.25)
    raise TimeoutError(f"Vite did not start at {BASE_URL}: {last_error}")

def supabase_route(route):
    global password_update_count
    request=route.request
    path=request.url.removeprefix(SUPABASE_ORIGIN)
    method=request.method.upper()
    requests_seen.append((method,path))
    if method=="OPTIONS":
        route.fulfill(status=200,headers={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"*","Access-Control-Allow-Methods":"GET,POST,PATCH,DELETE,OPTIONS"},body="")
        return
    if path.startswith("/auth/v1/signup") and method=="POST":
        body=json.loads(request.post_data or "{}")
        name=body.get("data",{}).get("full_name","New Supplier Owner")
        route.fulfill(status=200,content_type="application/json",body=json.dumps({
          "access_token":RECOVERY_ACCESS_TOKEN,"token_type":"bearer","expires_in":3600,
          "expires_at":1893456000,"refresh_token":RECOVERY_REFRESH_TOKEN,
          "user":{"id":USER_ID,"aud":"authenticated","role":"authenticated","email":body.get("email","onboarding@example.invalid"),
          "email_confirmed_at":"2026-12-11T12:00:00Z","app_metadata":{"provider":"email","providers":["email"]},
          "user_metadata":{"full_name":name},"identities":[],"created_at":"2026-12-11T12:00:00Z","updated_at":"2026-12-11T12:00:00Z"}
        }))
        return
    if path.startswith("/auth/v1/user") and method in ("PUT","PATCH"):
        # Count the request only; never inspect or retain the submitted password.
        password_update_count += 1
        route.fulfill(status=200,content_type="application/json",body=json.dumps({
          "id":USER_ID,"aud":"authenticated","role":"authenticated","email":"onboarding@example.invalid",
          "email_confirmed_at":"2026-12-11T12:00:00Z","app_metadata":{"provider":"email","providers":["email"]},
          "user_metadata":{"full_name":"Onboarding Supplier"},"identities":[],"updated_at":"2026-12-11T13:00:00Z"
        }))
        return
    if path.startswith("/auth/v1/user") and method=="GET":
        route.fulfill(status=200,content_type="application/json",body=json.dumps({
          "id":USER_ID,"aud":"authenticated","role":"authenticated","email":"onboarding@example.invalid",
          "email_confirmed_at":"2026-12-11T12:00:00Z","app_metadata":{"provider":"email","providers":["email"]},
          "user_metadata":{"full_name":"Onboarding Supplier"},"identities":[]
        }))
        return
    if path.startswith("/auth/v1/recover") and method=="POST":
        payload=json.loads(request.post_data or "{}")
        if payload.get("email")!="onboarding@example.invalid":
            route.fulfill(status=400,content_type="application/json",body=json.dumps({"message":"Unexpected test email"}))
            return
        route.fulfill(status=200,content_type="application/json",body=json.dumps({}))
        return
    if path.startswith("/functions/v1/proofport-scan-document") and method=="POST":
        body=json.loads(request.post_data or "{}")
        assert body.get("workspaceId")==WORKSPACE_ID
        assert str(body.get("quarantinePath","")).startswith(WORKSPACE_ID+"/_quarantine/")
        assert str(body.get("destinationPath","")).startswith(WORKSPACE_ID+"/")
        scanned_uploads.append(body)
        route.fulfill(status=200,content_type="application/json",body=json.dumps({
          "success":True,"status":"clean","engine":"ClamAV"
        }))
        return
    if path.startswith("/functions/v1/proofport-manage-members") and method=="POST":
        body=json.loads(request.post_data or "{}")
        membership_actions.append(body)
        action=body.get("action")
        if action=="list":
            route.fulfill(status=200,content_type="application/json",body=json.dumps({"members":team_members}))
            return
        if action=="invite":
            member={"user_id":TEAM_MEMBER_ID,"role":body.get("role","member"),"created_at":"2026-12-11T12:30:00Z","email":body.get("email"),"display_name":"Workspace Collaborator","is_owner":False}
            team_members.append(member)
            route.fulfill(status=201,content_type="application/json",body=json.dumps({"success":True,"invitation_sent":False,"member":member,"message":"Existing account added to this workspace."}))
            return
        if action=="update_role":
            for member in team_members:
                if member["user_id"]==body.get("userId"): member["role"]=body.get("role")
            route.fulfill(status=200,content_type="application/json",body=json.dumps({"success":True,"user_id":body.get("userId"),"role":body.get("role")}))
            return
        if action=="remove":
            team_members[:]=[member for member in team_members if member["user_id"]!=body.get("userId")]
            route.fulfill(status=200,content_type="application/json",body=json.dumps({"success":True,"removed_user_id":body.get("userId")}))
            return
        route.fulfill(status=400,content_type="application/json",body=json.dumps({"error":"Unsupported action"}))
        return
    if path.startswith("/storage/v1/object/") and method=="GET":
        route.fulfill(status=200,content_type="application/pdf",body=DOCUMENT_BYTES,headers={"Cache-Control":"private, max-age=60"})
        return
    if path.startswith("/storage/v1/object/") and method in ("POST","PUT"):
        route.fulfill(status=200,content_type="application/json",body=json.dumps({"Key":path.removeprefix("/storage/v1/object/")}))
        return
    if path.startswith("/rest/v1/"):
        table=path.split("?",1)[0].removeprefix("/rest/v1/")
        if table=="rpc/proofport_set_requirement_review" and method=="POST":
            payload=json.loads(request.post_data or "{}")
            review_actions.append(payload)
            route.fulfill(status=200,content_type="application/json",body=json.dumps({
              "workspace_id":payload.get("p_workspace_id"),
              "requirement_id":payload.get("p_requirement_id"),
              "previous_status":None,"status":payload.get("p_status"),
              "reason":payload.get("p_reason"),"reviewed_by":USER_ID,
              "reviewed_at":"2026-12-11T13:00:00Z",
              "requirement_label":"CAC registration evidence"
            }))
            return
        if method=="GET":
            rows={
              "workspace_members":[{"workspace_id":WORKSPACE_ID,"role":"owner"}],
              "workspaces":[{"id":WORKSPACE_ID,"name":"Onboarding Supplier workspace"}],
              "proofport_subscriptions":[{"plan_key":"free","status":"free","current_period_end":None}],
              "proofport_plan_catalog":[
                {"plan_key":"supplier","display_name":"Supplier","description":"Supplier plan","amount_minor":None,"currency":"NGN","billing_period_days":30,"is_active":False},
                {"plan_key":"team","display_name":"Business team","description":"Team plan","amount_minor":None,"currency":"NGN","billing_period_days":30,"is_active":False},
                {"plan_key":"consultant","display_name":"Consultant","description":"Consultant plan","amount_minor":None,"currency":"NGN","billing_period_days":30,"is_active":False}
              ],
              "proofport_payment_attempts":[],"supplier_profiles":[],"documents":[],"activity_records":[],
              "procurement_checklists":[],"procurement_requirements":[],"checklist_requirement_documents":[],
              "proofport_document_versions":[],"proofport_notifications":[],"proofport_vendor_passports":issued_passports
            }.get(table,[])
            route.fulfill(status=200,content_type="application/json",body=json.dumps(rows))
            return
        if table=="supplier_profiles" and method=="POST":
            payload=json.loads(request.post_data or "{}")
            created_profiles.extend(payload if isinstance(payload,list) else [payload])
            route.fulfill(status=201,headers={"Content-Type":"application/json"},body="[]")
            return
        if table=="proofport_vendor_passports" and method=="POST":
            payload=json.loads(request.post_data or "{}")
            passport={"id":"64646464-6464-4464-8464-646464646464","passport_number":"PP-TEST-646464646464","workspace_id":WORKSPACE_ID,"status":"active","issued_at":"2026-12-11T12:45:00Z","revoked_at":None,"revoke_reason":"","snapshot":payload.get("snapshot",{})}
            issued_passports.append(passport)
            route.fulfill(status=201,content_type="application/json",body=json.dumps(passport))
            return
        if table=="proofport_vendor_passports" and method=="PATCH":
            payload=json.loads(request.post_data or "{}")
            for passport in issued_passports:
                if passport["id"] in path:
                    passport.update(payload)
                    break
            route.fulfill(status=200,content_type="application/json",body=json.dumps(passport))
            return
        if method=="DELETE":
            route.fulfill(status=204,body="")
            return
        route.fulfill(status=201,content_type="application/json",body="[]")
        return
    if path.startswith("/auth/v1/logout") and method=="POST":
        route.fulfill(status=204,body="")
        return
    route.fulfill(status=404,content_type="application/json",body=json.dumps({"message":"Unmocked Supabase route"}))

env=os.environ.copy()
env["VITE_SUPABASE_URL"]=SUPABASE_ORIGIN
env["VITE_SUPABASE_PUBLISHABLE_KEY"]="test-publishable-placeholder-not-valid"
log_file=tempfile.TemporaryFile(mode="w+t")
process=subprocess.Popen(["npm","run","dev","--","--host",HOST,"--port",str(PORT),"--strictPort","--bypass-lock"],cwd=ROOT,env=env,stdout=log_file,stderr=subprocess.STDOUT,text=True)
try:
    wait_for_server(process)
    with sync_playwright() as playwright:
        executable=shutil.which("chromium") or shutil.which("chromium-browser")
        options={"headless":True,"args":["--no-sandbox"]}
        if executable:options["executable_path"]=executable
        browser=playwright.chromium.launch(**options)
        page=browser.new_page(viewport={"width":1440,"height":1000})
        errors=[]
        console_errors=[]
        page.on("pageerror",lambda error:errors.append(str(error)))
        page.on("console",lambda message:console_errors.append(message.text) if message.type=="error" else None)
        page.route(f"{SUPABASE_ORIGIN}/**",supabase_route)
        page.goto(BASE_URL,wait_until="networkidle",timeout=30000)
        assert page.locator("#marketing-site").is_visible()
        page.locator("#marketing-start").click()
        page.locator("#auth-mode").select_option("signup")
        page.locator("#auth-name").fill("Onboarding Supplier")
        page.locator("#auth-email").fill("onboarding@example.invalid")
        page.locator("#auth-password").fill(SIGNUP_TEST_PASSWORD)
        page.locator("#auth-form button[type='submit']").click()
        page.locator("#welcome-title").wait_for(state="visible",timeout=20000)
        assert page.locator(".app").is_visible()
        try:
            page.wait_for_function("document.querySelector('#workspace-select')?.options.length > 0",timeout=20000)
        except Exception as error:
            auth_message=page.locator("#auth-message").inner_text()
            print("ONBOARDING DEBUG: auth_message=",auth_message)
            print("ONBOARDING DEBUG: page_errors=",errors)
            print("ONBOARDING DEBUG: console_errors=",console_errors)
            print("ONBOARDING DEBUG: requests_seen=",requests_seen)
            raise AssertionError("Supplier app failed to finish workspace bootstrap") from error
        selected_workspace=page.locator("#workspace-select").input_value()
        assert selected_workspace==WORKSPACE_ID, f"Unexpected active workspace: {selected_workspace}"
        assert "Onboarding Supplier workspace" in page.locator("#workspace-select").inner_text()
        assert page.locator("#billing-current-plan").inner_text()=="Founding pilot"
        page.locator(".nav button[data-page='settings']").click()
        page.get_by_text("onboarding@example.invalid").wait_for(state="visible",timeout=15000)
        page.locator("#settings-edit").click()
        page.locator("#p-name").fill("Northstar Office Supplies Ltd")
        page.locator("#p-legal-name").fill("Northstar Office Supplies Nigeria Limited")
        page.locator("#p-registration").fill("RC-ONBOARD-2026")
        page.locator("#p-offering").fill("Office stationery and procurement supplies")
        page.locator("#p-sector").select_option(label="Retail & trade")
        page.locator("#p-industry-category").fill("Office supplies and wholesale")
        page.locator("#p-state").fill("FCT")
        page.locator("#p-city").fill("Abuja")
        page.locator("#p-address").fill("12 Test Crescent, Central Area")
        page.locator("#p-contact-email").fill("procurement@northstar.example")
        page.locator("#p-telephone").fill("+2348000000000")
        page.locator("#p-website").fill("https://northstar.example")
        page.locator("#p-identification").fill("RC-ONBOARD-2026")
        page.locator("#p-logo").set_input_files({"name":"business-logo.png","mimeType":"image/png","buffer":b"synthetic-logo-content"})
        page.locator("#profile-form button[type='submit']").click()
        page.wait_for_function("() => document.querySelector('#hero-name')?.textContent.includes('Northstar Office Supplies Ltd')",timeout=15000)
        page.wait_for_function("() => document.querySelector('#sync-status')?.textContent === 'Saved'",timeout=15000)
        assert created_profiles,"Supplier profile should have been persisted by the browser app"
        saved=created_profiles[-1]
        assert saved["workspace_id"]==WORKSPACE_ID
        assert saved["business_name"]=="Northstar Office Supplies Ltd"
        assert saved["registration_ref"]=="RC-ONBOARD-2026"
        assert saved["offering"]=="Office stationery and procurement supplies"
        assert saved["legal_name"]=="Northstar Office Supplies Nigeria Limited"
        assert saved["industry_category"]=="Office supplies and wholesale"
        assert saved["state"]=="FCT" and saved["city"]=="Abuja"
        assert saved["street_address"]=="12 Test Crescent, Central Area"
        assert saved["contact_email"]=="procurement@northstar.example"
        assert saved["telephone"]=="+2348000000000"
        assert saved["website"]=="https://northstar.example"
        assert saved["identification_details"]=="RC-ONBOARD-2026"
        assert saved["logo_storage_path"].startswith(WORKSPACE_ID+"/branding/")
        assert len(scanned_uploads)==1 and scanned_uploads[0]["contentType"]=="image/png"

        # Upload a synthetic PDF through the actual document-vault form. The
        # storage request and persisted metadata must be created by the app.
        source_file=tempfile.NamedTemporaryFile(suffix=".pdf",delete=False)
        source_file.write(DOCUMENT_BYTES)
        source_file.close()
        page.locator(".nav button[data-page='vault']").click()
        page.locator("#vault-upload").click()
        page.locator("#d-name").fill("CAC-certificate.pdf")
        page.locator("#d-category").select_option(label="Business registration")
        page.locator("#d-issuer").fill("Corporate Affairs Commission")
        page.locator("#d-issue-date").fill("2026-01-01")
        page.locator("#d-expiry-date").fill("2027-06-30")
        page.locator("#d-file").set_input_files(source_file.name)
        with page.expect_response(lambda response: response.request.method=="POST" and "/storage/v1/object/" in response.url and response.status==200,timeout=20000):
            page.locator("#document-form button[type='submit']").click()
        page.wait_for_function("document.querySelector('#sync-status')?.textContent === 'Saved'",timeout=20000)
        uploaded_document_id=page.locator("[data-download-doc]").first.get_attribute("data-download-doc")
        assert uploaded_document_id, "Uploaded document must appear in the private vault"
        assert len(scanned_uploads)==2 and scanned_uploads[-1]["contentType"]=="application/pdf"

        page.on("dialog", lambda dialog: dialog.accept())
        # Return to Settings before testing the workspace team controls.
        page.locator(".nav button[data-page='settings']").click()
        # Verify owner-controlled workspace invitations, role changes and removal.
        page.locator("#team-invite-email").fill("collaborator@example.invalid")
        page.locator("#team-invite-role").select_option("member")
        page.locator("#team-invite-submit").click()
        page.get_by_text("collaborator@example.invalid").wait_for(state="visible",timeout=15000)
        assert any(item.get("action")=="invite" for item in membership_actions)
        page.locator(f'[data-member-role="{TEAM_MEMBER_ID}"]').select_option("viewer")
        page.wait_for_function("document.querySelector('[data-member-role=\\\"53535353-5353-4353-8353-535353535353\\\"]')?.value === 'viewer'",timeout=15000)
        page.locator(f'[data-remove-member="{TEAM_MEMBER_ID}"]').click()
        page.wait_for_function("!document.querySelector('[data-member-role=\\\"53535353-5353-4353-8353-535353535353\\\"]')",timeout=15000)
        assert any(item.get("action")=="update_role" for item in membership_actions)
        assert any(item.get("action")=="remove" for item in membership_actions)

        # Issue and permanently revoke a persisted Vendor Passport snapshot.
        page.locator(".nav button[data-page='passport']").click()
        page.locator("#issue-passport").click()
        page.locator("#passport-issuance-list").get_by_text("PP-TEST-646464646464",exact=True).wait_for(state="visible",timeout=15000)
        assert issued_passports and issued_passports[0]["status"]=="active"
        page.evaluate("window.print=()=>{document.body.dataset.passportPrinted='true'}")
        page.locator("[data-print-issued-passport]").click()
        page.wait_for_function("document.body.dataset.passportPrinted === 'true'",timeout=10000)
        printed=page.locator("#issued-passport-print-sheet").inner_text()
        assert "PP-TEST-646464646464" in printed
        assert "Status at export: ACTIVE" in printed
        page.evaluate("window.dispatchEvent(new Event('afterprint'))")
        page.locator("[data-revoke-passport]").click()
        page.get_by_text("Revoked",exact=True).wait_for(state="visible",timeout=15000)
        assert issued_passports[0]["status"]=="revoked"

        # Exercise the new buyer-specific ZIP export using one private source file
        # mapped to two requirements. The export must include the file only once.
        page.locator(".nav button[data-page='checklists']").click()
        page.locator("#c-buyer").fill("Northstar Buyer")
        page.locator("#c-opportunity").fill("2027 supplier prequalification")
        page.locator("#c-description").fill("Synthetic buyer checklist used for ProofPort procurement readiness testing.")
        page.locator("#c-source").fill("https://buyer.example.invalid/supplier-notice")
        page.locator("#c-reviewed").fill("2026-12-11")
        page.locator("#c-validity-rule").fill("Valid through the buyer's closing date.")
        page.locator("#c-additional-conditions").fill("Must be issued by the relevant authority.")
        page.locator("#c-requirements").fill("CAC registration evidence\nCompany registration proof\n[Optional] Marketing brochure")
        page.locator("#checklist-form button[type='submit']").click()
        page.wait_for_function("document.querySelectorAll('[data-map-requirement]').length === 3",timeout=15000)
        for selector in page.locator("[data-map-requirement]").all():
            selector.select_option(uploaded_document_id)
        page.wait_for_function("document.querySelector('#sync-status')?.textContent === 'Saved'",timeout=15000)
        checklist_rows=page.locator(".requirement-row")
        assert checklist_rows.count()==3
        assert "Mandatory" in checklist_rows.nth(0).inner_text()
        assert "Optional" in checklist_rows.nth(2).inner_text()
        assert "Needs manual review" in checklist_rows.nth(0).inner_text()

        # Record a reasoned manual match through the secured workspace RPC.
        first_requirement=checklist_rows.nth(0)
        first_requirement.locator("[data-review-status]").select_option("Matched")
        first_requirement.locator("[data-review-reason]").fill("Checked against synthetic buyer clause 4.")
        first_requirement.locator("[data-save-requirement-review]").click()
        page.wait_for_function("document.querySelector('.requirement-row')?.innerText.includes('Matched')",timeout=15000)
        assert review_actions and review_actions[-1].get("p_status")=="Matched"
        assert review_actions[-1].get("p_reason")=="Checked against synthetic buyer clause 4."

        # Edit status and opportunity, then duplicate without copying evidence/reviews.
        page.locator("[data-edit-checklist]").first.click()
        page.locator("#c-opportunity").fill("2027 supplier prequalification (revised)")
        page.locator("#c-status").select_option("in_review")
        page.locator("#checklist-form button[type='submit']").click()
        page.wait_for_function("document.querySelector('#sync-status')?.textContent === 'Saved'",timeout=15000)
        assert page.locator("[data-edit-checklist]").count()==1

        page.locator("[data-duplicate-checklist]").first.click()
        page.wait_for_function("document.querySelectorAll('[data-duplicate-checklist]').length === 2",timeout=15000)
        page.wait_for_function("document.querySelectorAll('[data-map-requirement]').length === 6",timeout=15000)
        assert "Matched" in page.locator(".requirement-row").nth(0).inner_text()
        assert "Missing" in page.locator(".requirement-row").nth(3).inner_text(), "A duplicate must not inherit linked evidence or prior review"

        # The duplicate checklist is newest-first and intentionally has no mapped evidence.
        # Export the original checklist (the second card), which retains the uploaded source file.
        with page.expect_download(timeout=20000) as download_info:
            page.locator("[data-download-pack]").nth(1).click()
        download=download_info.value
        archive_path=tempfile.NamedTemporaryFile(suffix=".zip",delete=False).name
        download.save_as(archive_path)
        with zipfile.ZipFile(archive_path) as archive:
            names=archive.namelist()
            assert "INDEX.txt" in names,names
            assert "requirements.csv" in names,names
            document_entries=[name for name in names if name.startswith("documents/")]
            assert len(document_entries)==1, f"Expected one deduplicated original file, got {document_entries}"
            assert archive.read(document_entries[0])==DOCUMENT_BYTES, "Original document bytes must be preserved"
            index=archive.read("INDEX.txt").decode("utf-8")
            assert "has not independently authenticated" in index.lower()
            rows=archive.read("requirements.csv").decode("utf-8").splitlines()
            assert len(rows)==4, rows
            assert rows[1].split(",")[-1]==rows[2].split(",")[-1]==rows[3].split(",")[-1], "All three linked requirements should point to the single deduplicated original"

        # Export and restore a full ZIP backup that contains the current original PDF.
        page.locator(".nav button[data-page='settings']").click()
        with page.expect_download(timeout=20000) as backup_download:
            page.locator("#backup-export").click()
        backup_path=tempfile.NamedTemporaryFile(suffix=".zip",delete=False).name
        backup_download.value.save_as(backup_path)
        with zipfile.ZipFile(backup_path) as backup:
            backup_names=backup.namelist()
            assert "backup.json" in backup_names,backup_names
            metadata=json.loads(backup.read("backup.json"))
            assert metadata["format"]=="proofport-full-backup-v1"
            original_path=metadata["documents"][0]["archivePath"]
            assert backup.read(original_path)==DOCUMENT_BYTES
        page.locator("#backup-restore-file").set_input_files(backup_path)
        try:
            page.wait_for_function("document.querySelector('#toast')?.textContent.includes('Backup restored')",timeout=15000)
        except Exception:
            print("BACKUP RESTORE DEBUG: toast=",page.locator("#toast").inner_text())
            print("BACKUP RESTORE DEBUG: sync_status=",page.locator("#sync-status").inner_text())
            print("BACKUP RESTORE DEBUG: storage_requests=",[(method,path) for method,path in requests_seen if path.startswith("/storage/v1/object/")])
            raise
        page.wait_for_function("document.querySelector('#sync-status')?.textContent === 'Saved'",timeout=15000)
        restored_profile=created_profiles[-1]
        assert restored_profile["legal_name"]=="Northstar Office Supplies Nigeria Limited"
        assert restored_profile["industry_category"]=="Office supplies and wholesale"
        assert restored_profile["state"]=="FCT" and restored_profile["city"]=="Abuja"
        assert restored_profile["street_address"]=="12 Test Crescent, Central Area"
        assert restored_profile["contact_email"]=="procurement@northstar.example"
        assert restored_profile["telephone"]=="+2348000000000"
        assert restored_profile["website"]=="https://northstar.example"
        assert restored_profile["identification_details"]=="RC-ONBOARD-2026"
        assert restored_profile["logo_storage_path"]==saved["logo_storage_path"], "A same-workspace logo path should remain valid after restore"

        assert any(method=="GET" and path.startswith("/storage/v1/object/") for method,path in requests_seen)
        assert any(method in ("POST","PUT") and path.startswith("/storage/v1/object/") for method,path in requests_seen), requests_seen
        assert any(path.startswith("/auth/v1/signup") for _,path in requests_seen)
        assert any(item.get("action")=="list" for item in membership_actions)
        assert any(method=="POST" and "/proofport_vendor_passports" in path for method,path in requests_seen)
        assert any(path.startswith("/functions/v1/proofport-manage-members") for _,path in requests_seen)
        assert any(method=="GET" and path.startswith("/rest/v1/workspace_members") for method,path in requests_seen)
        # Verify the real browser client sends a recovery request to Supabase
        # and presents a non-enumerating success message. Delivery depends on
        # the configured Supabase Auth SMTP provider.
        # Verify per-member configurable expiry windows in the signed-in notification page.
        page.locator(".nav button[data-page='notifications']").click()
        assert page.locator("#page-notifications").is_visible()
        expiry_days=page.locator("#notification-expiry-days [data-expiry-alert-day]")
        assert expiry_days.count()==8
        assert page.locator("#notification-expiry-days [data-expiry-alert-day][value='30']").is_checked()
        assert page.locator("#notification-expiry-days [data-expiry-alert-day][value='7']").is_checked()
        assert page.locator("#notification-expiry-days [data-expiry-alert-day][value='0']").is_checked()
        assert not page.locator("#notification-expiry-days [data-expiry-alert-day][value='14']").is_checked()

        # Verify the authenticated workspace Help Centre and its navigation shortcuts.
        page.locator(".nav button[data-page='help']").click()
        assert page.locator("#page-help").is_visible()
        assert page.locator("#page-help").locator(".public-faq-list details").count() >= 5
        page.locator("#page-help [data-goto='vault']").click()
        assert page.locator("#page-vault").is_visible()
        page.locator(".nav button[data-page='help']").click()
        page.locator("#page-help [data-goto='checklists']").click()
        assert page.locator("#page-checklists").is_visible()
        page.locator(".nav button[data-page='help']").click()
        page.locator("#page-help [data-goto='passport']").click()
        assert page.locator("#page-passport").is_visible()

        recovery_page=browser.new_page(viewport={"width":390,"height":844})
        recovery_page.route(f"{SUPABASE_ORIGIN}/**",supabase_route)
        recovery_page.goto(BASE_URL,wait_until="networkidle",timeout=30000)
        recovery_page.locator("#marketing-sign-in").click()
        recovery_page.locator("#auth-email").fill("onboarding@example.invalid")
        try:
            with recovery_page.expect_response(lambda response: "/auth/v1/recover" in response.url and response.request.method=="POST",timeout=15000) as reset_response:
                recovery_page.locator("#auth-forgot-password").click()
            assert reset_response.value.status==200, f"Mock recovery endpoint returned {reset_response.value.status}"
        except Exception:
            print("PASSWORD RESET DEBUG: message=",recovery_page.locator("#auth-message").inner_text())
            print("PASSWORD RESET DEBUG: link_visible=",recovery_page.locator("#auth-forgot-password").is_visible())
            print("PASSWORD RESET DEBUG: requests=",requests_seen[-20:])
            print("PASSWORD RESET DEBUG: page_errors=",recovery_page.locator("body").inner_text()[:1800])
            raise
        assert "If an account exists" in recovery_page.locator("#auth-message").inner_text()
        assert recovery_page.locator("#auth-recovery-form").is_hidden()
        recovery_page.locator("#auth-mode").select_option("signup")
        assert recovery_page.locator("#auth-forgot-password").is_hidden()
        assert any(method=="POST" and path.startswith("/auth/v1/recover") for method,path in requests_seen)
        recovery_page.close()

        # Simulate the recovery token redirect and verify that the PASSWORD_RECOVERY
        # event opens the password form and the new password reaches auth.updateUser.
        recovery_page=browser.new_page(viewport={"width":390,"height":844})
        recovery_page.route(f"{SUPABASE_ORIGIN}/**",supabase_route)
        recovery_url=(
            f"{BASE_URL}/#access_token={RECOVERY_ACCESS_TOKEN}"
            "&expires_in=3600&refresh_token=onboarding-recovery-refresh"
            "&token_type=bearer&type=recovery"
        )
        recovery_page.goto(recovery_url,wait_until="networkidle",timeout=30000)
        recovery_page.locator("#auth-recovery-form").wait_for(state="visible",timeout=15000)
        recovery_page.locator("#auth-new-password").fill(RECOVERY_TEST_PASSWORD)
        recovery_page.locator("#auth-confirm-password").fill(RECOVERY_TEST_PASSWORD)
        recovery_page.locator("#auth-recovery-form button[type='submit']").click()
        recovery_page.wait_for_function("document.querySelector('#auth-recovery-form')?.hidden === true",timeout=15000)
        assert password_update_count==1, "The recovery flow should submit exactly one password update."
        recovery_page.close()

        assert not errors,errors
        print("PASS signup, password-reset request, workspace membership, profile save, private document upload, procurement pack export, Vendor Passport issue/revoke, full ZIP backup/restore, configurable expiry-alert defaults, and Help Centre navigation")
        browser.close()
finally:
    process.terminate()
    try:process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait(timeout=5)
