"""Browser-level signup to first supplier business onboarding test.
All Supabase calls are mocked; live Auth triggers/RLS are covered by the SQL test.
No real credentials or users are created by this browser test.
"""
from __future__ import annotations
import io, json, os, shutil, socket, subprocess, tempfile, time, urllib.request, zipfile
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
          "access_token":"onboarding-test-access-token","token_type":"bearer","expires_in":3600,
          "expires_at":1893456000,"refresh_token":"onboarding-test-refresh-token",
          "user":{"id":USER_ID,"aud":"authenticated","role":"authenticated","email":body.get("email","onboarding@example.invalid"),
          "email_confirmed_at":"2026-12-11T12:00:00Z","app_metadata":{"provider":"email","providers":["email"]},
          "user_metadata":{"full_name":name},"identities":[],"created_at":"2026-12-11T12:00:00Z","updated_at":"2026-12-11T12:00:00Z"}
        }))
        return
    if path.startswith("/auth/v1/user") and method=="GET":
        route.fulfill(status=200,content_type="application/json",body=json.dumps({
          "id":USER_ID,"aud":"authenticated","role":"authenticated","email":"onboarding@example.invalid",
          "email_confirmed_at":"2026-12-11T12:00:00Z","app_metadata":{"provider":"email","providers":["email"]},
          "user_metadata":{"full_name":"Onboarding Supplier"},"identities":[]
        }))
        return
    if path.startswith("/storage/v1/object/") and method=="GET":
        route.fulfill(status=200,content_type="application/pdf",body=DOCUMENT_BYTES,headers={"Cache-Control":"private, max-age=60"})
        return
    if path.startswith("/rest/v1/"):
        table=path.split("?",1)[0].removeprefix("/rest/v1/")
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
              "proofport_payment_attempts":[],"supplier_profiles":[],"documents":[{
                "id":"doc-proofport-test","workspace_id":WORKSPACE_ID,"name":"CAC-certificate.pdf","size_bytes":len(DOCUMENT_BYTES),
                "mime_type":"application/pdf","category":"Business registration","issuer":"Corporate Affairs Commission",
                "issue_date":"2026-01-01","expiry_date":"2027-06-30","note":"","storage_path":WORKSPACE_ID+"/doc-proofport-test/CAC-certificate.pdf",
                "created_at":"2026-12-11T12:00:00Z","updated_at":"2026-12-11T12:00:00Z"
              }],"activity_records":[],
              "procurement_checklists":[],"procurement_requirements":[],"checklist_requirement_documents":[]
            }.get(table,[])
            route.fulfill(status=200,content_type="application/json",body=json.dumps(rows))
            return
        if table=="supplier_profiles" and method=="POST":
            payload=json.loads(request.post_data or "{}")
            created_profiles.extend(payload if isinstance(payload,list) else [payload])
            route.fulfill(status=201,headers={"Content-Type":"application/json"},body="[]")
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
env["VITE_SUPABASE_PUBLISHABLE_KEY"]="sb_publishable_onboarding_browser_test_only"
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
        page.locator("#auth-password").fill("A-safe-test-password-2026")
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
        page.locator("#settings-edit").click()
        page.locator("#p-name").fill("Northstar Office Supplies Ltd")
        page.locator("#p-registration").fill("RC-ONBOARD-2026")
        page.locator("#p-offering").fill("Office stationery and procurement supplies")
        page.locator("#p-sector").select_option(label="Retail & trade")
        page.locator("#profile-form button[type='submit']").click()
        page.wait_for_function("() => document.querySelector('#hero-name')?.textContent.includes('Northstar Office Supplies Ltd')",timeout=15000)
        page.wait_for_function("() => document.querySelector('#sync-status')?.textContent === 'Saved'",timeout=15000)
        assert created_profiles,"Supplier profile should have been persisted by the browser app"
        saved=created_profiles[-1]
        assert saved["workspace_id"]==WORKSPACE_ID
        assert saved["business_name"]=="Northstar Office Supplies Ltd"
        assert saved["registration_ref"]=="RC-ONBOARD-2026"
        assert saved["offering"]=="Office stationery and procurement supplies"

        # Exercise the new buyer-specific ZIP export using one private source file
        # mapped to two requirements. The export must include the file only once.
        page.locator(".nav button[data-page='checklists']").click()
        page.locator("#c-buyer").fill("Northstar Buyer")
        page.locator("#c-opportunity").fill("2027 supplier prequalification")
        page.locator("#c-source").fill("https://buyer.example.invalid/supplier-notice")
        page.locator("#c-reviewed").fill("2026-12-11")
        page.locator("#c-requirements").fill("CAC registration evidence\nCompany registration proof")
        page.locator("#checklist-form button[type='submit']").click()
        page.wait_for_function("document.querySelectorAll('[data-map-requirement]').length === 2",timeout=15000)
        for selector in page.locator("[data-map-requirement]").all():
            selector.select_option("doc-proofport-test")
        page.wait_for_function("document.querySelector('#sync-status')?.textContent === 'Saved'",timeout=15000)

        page.on("dialog",lambda dialog:dialog.accept())
        with page.expect_download(timeout=20000) as download_info:
            page.locator("[data-download-pack]").click()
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
            assert len(rows)==3, rows
            assert rows[1].split(",")[-1]==rows[2].split(",")[-1], "Both requirements should point to the same included original"

        assert any(method=="GET" and path.startswith("/storage/v1/object/") for method,path in requests_seen)
        assert any(path.startswith("/auth/v1/signup") for _,path in requests_seen)
        assert any(method=="GET" and path.startswith("/rest/v1/workspace_members") for method,path in requests_seen)
        assert not errors,errors
        print("PASS signup-to-first-business browser flow and buyer submission ZIP export: private download, original-byte preservation, requirement index and document deduplication")
        browser.close()
finally:
    process.terminate()
    try:process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait(timeout=5)
