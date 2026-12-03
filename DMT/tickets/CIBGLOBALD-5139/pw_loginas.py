"""CIBGLOBALD-5139 - Login as another user (DMT Soporte Funcional, BBVA Standard User): default view, save creates the
user's own preference record, reload keeps it, Restore default deletes it. Phase argument: save | restore."""
import json, os, subprocess, sys
from playwright.sync_api import sync_playwright
OUT = sys.argv[1]; PHASE = sys.argv[2]; os.makedirs(OUT, exist_ok=True)
ORG_ID = "00DKE000000LOOU2A4"; USER_ID = "005gN00000BgvWbQAJ"
CHROME = os.path.expandvars(r"%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe")
r = subprocess.run("sf org open --url-only --target-org DMT_TCM_DEV --json", shell=True, capture_output=True, text=True)
url = json.loads(r.stdout[r.stdout.index("{"):])["result"]["url"]; base = url.split("/secur/")[0]
errors = []


def headers(page):
    return [h.strip() for h in page.locator("table[role=treegrid]:visible").first.locator("thead th[data-field]").all_inner_texts()]


def open_tasks(page):
    page.goto(base + "/lightning/n/Case_Tasks", wait_until="domcontentloaded")
    page.locator("table[role=treegrid]").first.wait_for(timeout=90000); page.wait_for_timeout(6000)


with sync_playwright() as p:
    b = p.chromium.launch(executable_path=CHROME, headless=True)
    page = b.new_context(viewport={"width": 1600, "height": 900}).new_page()
    page.on("pageerror", lambda e: errors.append("PAGEERROR " + str(e)[:200] + " | STACK " + (e.stack or "")[:600] + " | URL " + page.url))
    page.on("console", lambda m: errors.append("CONSOLE " + m.text[:300] + " | URL " + page.url) if m.type == "error" else None)
    page.goto(url, wait_until="domcontentloaded", timeout=120000); page.wait_for_timeout(8000)
    page.goto(f"{base}/servlet/servlet.su?oid={ORG_ID}&suorgadminid={USER_ID}&retURL=%2F&targetURL=%2Flightning%2Fapp%2F06m58000000faEYAAY",
              wait_until="domcontentloaded", timeout=120000); page.wait_for_timeout(12000)
    banner = page.get_by_text("Logged in as").first
    print("login-as banner:", banner.inner_text().strip()[:120] if banner.count() else "NOT FOUND")
    open_tasks(page)
    print("rows:", page.locator("table[role=treegrid]:visible c-dmt_custom_tree_row tr").count())
    print("headers at open:", len(headers(page)), headers(page))
    if PHASE == "save":
        page.locator("button[title^='Table settings']").first.click(); page.wait_for_timeout(3000)
        modal = page.locator("lightning-modal-body")
        modal.locator("lightning-dual-listbox li", has_text="RESULT").first.click()
        modal.locator("lightning-dual-listbox button[title^='Move selection to Hidden']").click(); page.wait_for_timeout(300)
        page.locator("lightning-modal-footer").get_by_role("button", name="Save").click(); page.wait_for_timeout(5000)
        print("headers after save:", len(headers(page)))
        print("error toasts:", page.locator("div.forceToastMessage, .toastMessage").count())
        open_tasks(page)
        print("headers after reload:", len(headers(page)), "RESULT shown:", "RESULT" in headers(page))
        page.screenshot(path=os.path.join(OUT, "loginas-after-save.png"))
    else:
        page.locator("button[title^='Table settings']").first.click(); page.wait_for_timeout(3000)
        page.locator("lightning-modal-footer").get_by_role("button", name="Restore default view").click(); page.wait_for_timeout(600)
        page.get_by_role("button", name="Yes, restore").click(); page.wait_for_timeout(5000)
        print("headers after restore:", len(headers(page)))
        print("error toasts:", page.locator("div.forceToastMessage, .toastMessage").count())
        open_tasks(page)
        print("headers after reload:", len(headers(page)), "RESULT shown:", "RESULT" in headers(page))
    print("page errors:", errors)
    b.close()
