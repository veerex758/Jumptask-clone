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
            assert page.locator("#marketing-site").is_visible(), "Public onboarding page should be the default entrypoint"
            assert page.locator("#auth-screen").evaluate("el => el.hidden"), "Authentication should stay hidden until a CTA is selected"
            assert page.locator(".app").evaluate("el => el.hidden"), "Supplier workspace must remain hidden before authentication"
            assert page.locator("#marketing-start").count() == 1
            assert page.locator("#public-features").is_visible()
            assert page.locator("#public-how").is_visible()
            assert page.locator("#public-trust").is_visible()
            assert page.locator("#public-faq").is_visible(), "Public FAQs should be available"
            assert page.locator("#public-faq details").count() >= 8
            assert page.locator("#public-plans").is_visible(), "Public plan status should be transparent"
            assert page.locator("#public-plans").get_by_text("No live charges enabled").is_visible()\n            for approved_price in ["₦4,900", "₦14,900", "₦24,900"]:\n                assert page.locator("#public-plans").get_by_text(approved_price, exact=True).is_visible(), f"Missing approved price: {approved_price}"
            assert page.locator("#page-help").count() == 1, "Signed-in help centre page should exist"
            assert page.locator("#notification-expiry-days input[data-expiry-alert-day]").count() == 8, "All supported expiry reminder windows should exist"
            assert page.locator(".nav button[data-page='help']").count() == 1
            for selector in ["#auth-form", "#auth-email", "#auth-password", "#profile-form", "#document-form", "#checklist-form", "#passport-preview", "#vault-grid", "#checklist-grid", "#assistant-form", "#page-billing", "#page-help", "#workspace-select", "#workspace-create", "#onboarding-steps"]:
                assert page.locator(selector).count() == 1, f"Missing workflow UI: {selector}"
            dimensions = page.evaluate("({viewport: innerWidth, document: document.documentElement.scrollWidth, body: document.body.scrollWidth})")
            assert dimensions["document"] <= dimensions["viewport"], dimensions
            assert dimensions["body"] <= dimensions["viewport"], dimensions
            assert not errors, errors
            print(f"PASS shell {width}x{height}: public landing, FAQs, pricing status, help centre, signup entrypoint, supplier workflows, no horizontal overflow")
            page.close()
    finally:
        browser.close()