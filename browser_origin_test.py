"""HTTP-origin Chromium smoke test for the built app entrypoint and auth gate.

This test verifies the actual Vite-served application entrypoint and module graph.
It deliberately uses no real user credentials and therefore does not assert that a
user can authenticate or that private records/files can be read or written.
"""
from __future__ import annotations

import os
import shutil
import subprocess
import time
import urllib.error
import urllib.request
from pathlib import Path

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent
HOST = "127.0.0.1"
PORT = 5173
BASE_URL = f"http://{HOST}:{PORT}"


def wait_for_server(process: subprocess.Popen[bytes], base_url: str = BASE_URL, timeout: float = 30.0) -> None:
    deadline = time.monotonic() + timeout
    last_error: Exception | None = None
    while time.monotonic() < deadline:
        if process.poll() is not None:
            raise RuntimeError("Vite exited before the HTTP origin became ready")
        try:
            with urllib.request.urlopen(base_url, timeout=2) as response:
                if response.status == 200:
                    return
        except Exception as error:  # server is still starting
            last_error = error
            time.sleep(0.25)
    raise TimeoutError(f"Vite did not start at {base_url}: {last_error}")


env = os.environ.copy()
env["VITE_SUPABASE_URL"] = "https://cszkhqmdfvhvyxfqpcyv.supabase.co"
env["VITE_SUPABASE_PUBLISHABLE_KEY"] = "sb_publishable_origin_smoke_test_only"
process = subprocess.Popen(
    ["npm", "run", "dev", "--", "--host", HOST, "--port", str(PORT), "--strictPort", "--bypass-lock"],
    cwd=ROOT,
    env=env,
    stdout=subprocess.DEVNULL,
    stderr=subprocess.DEVNULL,
)

try:
    wait_for_server(process)
    with sync_playwright() as playwright:
        executable = shutil.which("chromium") or shutil.which("chromium-browser")
        options = {"headless": True, "args": ["--no-sandbox"]}
        if executable:
            options["executable_path"] = executable
        browser = playwright.chromium.launch(**options)
        try:
            for width, height in [(1440, 1000), (390, 844)]:
                page = browser.new_page(viewport={"width": width, "height": height})
                errors: list[str] = []
                failed_requests: list[str] = []
                bad_responses: list[str] = []
                page.on("pageerror", lambda error: errors.append(str(error)))
                page.on("console", lambda message: errors.append(message.text) if message.type == "error" else None)
                page.on("requestfailed", lambda request: failed_requests.append(f"{request.url}: {request.failure}"))
                page.on("response", lambda response: bad_responses.append(f"{response.status} {response.url}") if response.status >= 400 else None)
                page.goto(BASE_URL, wait_until="networkidle", timeout=30000)
                page.locator("#marketing-site").wait_for(state="visible")
                assert page.locator("#public-faq details").count() >= 8
                assert page.locator("#public-plans").get_by_text("No live charges enabled").is_visible()
                for approved_price in ["₦4,900", "₦14,900", "₦24,900"]:
                    assert page.locator("#public-plans").get_by_text(approved_price, exact=True).is_visible(), f"Missing approved price: {approved_price}"
                assert page.locator("#page-help").count() == 1
                assert page.locator(".nav button[data-page='help']").count() == 1
                assert page.locator(".app").evaluate("element => element.hidden")
                assert page.locator("#auth-screen").evaluate("element => element.hidden")
                page.locator("#marketing-start").click()
                page.locator("#auth-screen").wait_for(state="visible")
                assert page.locator("#marketing-site").evaluate("element => element.hidden")
                assert page.locator("#auth-email").is_visible()
                page.locator("#auth-mode").select_option("signup")
                assert page.locator("#auth-name-wrap").is_visible()
                page.locator("#auth-mode").select_option("signin")
                assert not page.locator("#auth-name-wrap").is_visible()
                page.locator("#auth-back").click()
                page.locator("#marketing-site").wait_for(state="visible")
                assert page.locator("#auth-screen").evaluate("element => element.hidden")
                sizes = page.evaluate("({viewport: innerWidth, document: document.documentElement.scrollWidth, body: document.body.scrollWidth})")
                assert sizes["document"] <= sizes["viewport"], sizes
                assert sizes["body"] <= sizes["viewport"], sizes
                assert not errors, errors
                assert not failed_requests, failed_requests
                assert not bad_responses, bad_responses
                print(f"PASS HTTP origin {width}x{height}: Vite module graph, marketing-to-auth CTA, signup/signin modes and responsive shell")
                page.close()
        finally:
            browser.close()
finally:
    process.terminate()
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait(timeout=5)

# Also verify that an unconfigured preview still presents the public product site.
UNCONFIGURED_PORT = 5174
UNCONFIGURED_URL = f"http://{HOST}:{UNCONFIGURED_PORT}"
unconfigured_env = os.environ.copy()
unconfigured_env.pop("VITE_SUPABASE_URL", None)
unconfigured_env.pop("VITE_SUPABASE_PUBLISHABLE_KEY", None)
unconfigured_process = subprocess.Popen(
    ["npm", "run", "dev", "--", "--host", HOST, "--port", str(UNCONFIGURED_PORT), "--strictPort", "--bypass-lock"],
    cwd=ROOT, env=unconfigured_env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
)
try:
    wait_for_server(unconfigured_process, UNCONFIGURED_URL)
    with sync_playwright() as playwright:
        executable = shutil.which("chromium") or shutil.which("chromium-browser")
        options = {"headless": True, "args": ["--no-sandbox"]}
        if executable:
            options["executable_path"] = executable
        browser = playwright.chromium.launch(**options)
        try:
            for width, height in [(1440, 1000), (390, 844)]:
                page = browser.new_page(viewport={"width": width, "height": height})
                page.goto(UNCONFIGURED_URL, wait_until="networkidle", timeout=30000)
                assert page.locator("#marketing-site").is_visible(), "Unconfigured previews must still show the public landing page"
                assert page.locator("#auth-screen").evaluate("element => element.hidden")
                assert page.locator(".app").evaluate("element => element.hidden")
                page.locator("#marketing-start").click()
                assert page.locator("#auth-screen").is_visible()
                assert page.locator("#auth-form button[type='submit']").is_disabled()
                assert page.locator("#auth-message").get_by_text("Account access is unavailable in this preview").is_visible()
                page.locator("#auth-back").click()
                assert page.locator("#marketing-site").is_visible()
                print(f"PASS unconfigured origin {width}x{height}: public landing remains visible; unavailable auth is explained and disabled")
                page.close()
        finally:
            browser.close()
finally:
    unconfigured_process.terminate()
    try:
        unconfigured_process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        unconfigured_process.kill()
        unconfigured_process.wait(timeout=5)
