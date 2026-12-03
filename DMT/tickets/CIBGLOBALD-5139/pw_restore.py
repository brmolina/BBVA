"""CIBGLOBALD-5139 - Restore default view without confirmation bar: Restore -> Cancel changes nothing; Restore -> Save
shows the 17 default columns at once and deletes the saved view."""
import json, os, subprocess, sys
from playwright.sync_api import sync_playwright
OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True)
CHROME = os.path.expandvars(r"%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe")
r = subprocess.run("sf org open --url-only --target-org DMT_TCM_DEV --json", shell=True, capture_output=True, text=True)
url = json.loads(r.stdout[r.stdout.index("{"):])["result"]["url"]; base = url.split("/secur/")[0]
errors = []


def headers(page):
    return [h.strip() for h in page.locator("table[role=treegrid]:visible").first.locator("thead th[data-field]").all_inner_texts()]


def open_tasks(page):
    page.goto(base + "/lightning/n/Case_Tasks", wait_until="domcontentloaded")
    page.locator("table[role=treegrid]").first.wait_for(timeout=90000); page.wait_for_timeout(6000)


def restore_in_modal(page):
    page.locator("button[title^='Table settings']").first.click(); page.wait_for_timeout(3000)
    footer = page.locator("lightning-modal-footer")
    footer.get_by_role("button", name="Restore default view").click(); page.wait_for_timeout(500)
    print("footer text:", footer.inner_text().replace("\n", " | "))
    print("visible list in modal:", page.locator("lightning-modal-body lightning-dual-listbox").locator("ul").nth(1).locator("li").all_inner_texts()[:20])
    print("reset widths ticked:", page.locator("lightning-modal-body lightning-input").last.locator("input").is_checked())
    return footer


with sync_playwright() as p:
    b = p.chromium.launch(executable_path=CHROME, headless=True)
    page = b.new_context(viewport={"width": 1600, "height": 900}).new_page()
    page.on("pageerror", lambda e: errors.append("PAGEERROR " + str(e)[:200] + " | " + page.url))
    page.goto(url, wait_until="domcontentloaded", timeout=120000); page.wait_for_timeout(8000)
    page.goto(base + "/lightning/app/06m58000000faEYAAY", wait_until="domcontentloaded"); page.wait_for_timeout(6000)
    open_tasks(page)
    start = headers(page); print("start:", len(start), start)
    footer = restore_in_modal(page)
    footer.get_by_role("button", name="Cancel").click(); page.wait_for_timeout(1500)
    print("after Restore + Cancel unchanged:", headers(page) == start)
    footer = restore_in_modal(page)
    footer.get_by_role("button", name="Save").click(); page.wait_for_timeout(300)
    print("0.3s after Restore + Save:", len(headers(page)), headers(page))
    page.wait_for_timeout(3000)
    print("toasts:", page.locator("div.forceToastMessage, .toastMessage").count())
    open_tasks(page)
    print("after reload:", len(headers(page)))
    print("page errors:", [e for e in errors if "dES_lwc_DynamicButtons" not in e])
    b.close()
