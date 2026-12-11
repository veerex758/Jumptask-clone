"""Playwright shell smoke test; deliberately not an authenticated HTTP-origin E2E test.

The execution container blocks navigation to local HTTP origins. We therefore inspect
actual source markup with Chromium's set_content, without claiming storage, auth,
network, or persistence coverage. Full cloud E2E must run against a normal HTTPS origin.
"""
from pathlib import Path
import shutil
from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent
HTML = (ROOT / "index.html").read_text(encoding="utf-8")
HTML = HTML.replace('<script type="module" src="/src/main.js"></script>', "")

with sync_playwright() as playwright:
    executable = shutil.which("chromium") or shutil.which("chromium-browser")
    options = {"headless": True, "args": ["--no-sandbox"]}
    if executable:
        options["executable_path"] = executable
    browser = playwright.chromium.launch(**options)
    try:
        for width, height in [(1440, 1000), (390, 844), (360, 800)]:
            page = browser.new_page(viewport={"width": width, "height": height})
            errors = []
            page.on("pageerror", lambda error: errors.append(str(error)))
            page.set_content(HTML, wait_until="load")
            assert page.locator("#auth-screen").is_visible(), "Authentication gate should be visible before sign-in"
            assert page.locator(".app").evaluate("el => el.hidden"), "Supplier workspace must remain hidden before authentication"
            assert page.locator("#auth-form").is_visible()
            assert page.locator("#auth-email").get_attribute("type") == "email"
            assert page.locator("#auth-password").get_attribute("minlength") == "8"
            for selector in ["#profile-form", "#document-form", "#checklist-form", "#passport-preview", "#vault-grid", "#checklist-grid"]:
                assert page.locator(selector).count() == 1, f"Missing workflow UI: {selector}"
            dimensions = page.evaluate("({viewport: innerWidth, document: document.documentElement.scrollWidth, body: document.body.scrollWidth})")
            assert dimensions["document"] <= dimensions["viewport"], dimensions
            assert dimensions["body"] <= dimensions["viewport"], dimensions
            assert not errors, errors
            print(f"PASS shell {width}x{height}: auth gate, core supplier workflows, no horizontal overflow")
            page.close()
    finally:
        browser.close()