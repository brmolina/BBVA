import json, os, subprocess, sys
from playwright.sync_api import sync_playwright
OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True)
CHROME = os.path.expandvars(r"%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe")
r = subprocess.run("sf org open --url-only --target-org DMT_TCM_DEV --json", shell=True, capture_output=True, text=True)
url = json.loads(r.stdout[r.stdout.index("{"):])["result"]["url"]; base = url.split("/secur/")[0]
errors = []
with sync_playwright() as p:
    b = p.chromium.launch(executable_path=CHROME, headless=True)
    page = b.new_context(viewport={"width": 1600, "height": 900}).new_page()
    page.on("pageerror", lambda e: errors.append("PAGEERROR " + str(e)[:300]))
    page.goto(url, wait_until="domcontentloaded", timeout=120000); page.wait_for_timeout(8000)
    page.goto(base + "/lightning/app/06m58000000faEYAAY", wait_until="domcontentloaded"); page.wait_for_timeout(6000)
    page.goto(base + "/lightning/r/Case/500gN00000F2cgVQAR/view", wait_until="domcontentloaded"); page.wait_for_timeout(12000)
    page.get_by_role("tab", name="Previous Tasks").first.click(); page.wait_for_timeout(5000)
    rp = page.locator("table[role=treegrid]:visible").first
    try:
        rp.wait_for(timeout=30000)
        print("record page grid headers:", [h.strip() for h in rp.locator("thead th").all_inner_texts()])
        print("filter buttons (expected 0):", rp.locator(".column-filter-button").count())
        print("rows:", rp.locator("c-dmt_custom_tree_row tr").count())
        links = rp.locator("lightning-formatted-url a")
        print("first link target:", links.first.get_attribute("target") if links.count() else None)
        modal_links = rp.locator("a.custom-url")
        print("modal links:", modal_links.count())
        if modal_links.count():
            modal_links.first.click(); page.wait_for_timeout(4000)
            t = page.locator(".slds-modal__header:visible h1, .slds-modal__header:visible h2").first
            print("modal:", t.inner_text() if t.count() else "none")
            page.screenshot(path=os.path.join(OUT, "41-record-page-modal.png"))
            page.get_by_role("button", name="Close").last.click(); page.wait_for_timeout(1000)
    except Exception as e:
        print("grid not found", str(e)[:200])
    page.screenshot(path=os.path.join(OUT, "40-record-page.png"))
    print("page errors:", errors)
    b.close()
