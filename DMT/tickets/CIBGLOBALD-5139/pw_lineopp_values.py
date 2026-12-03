"""CIBGLOBALD-5139 - Values of the 8 Line/Opportunity columns (read from each column filter list), with a saved view that shows them."""
import json, os, subprocess, sys
from playwright.sync_api import sync_playwright
OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True)
CHROME = os.path.expandvars(r"%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe")
r = subprocess.run("sf org open --url-only --target-org DMT_TCM_DEV --json", shell=True, capture_output=True, text=True)
url = json.loads(r.stdout[r.stdout.index("{"):])["result"]["url"]; base = url.split("/secur/")[0]
with sync_playwright() as p:
    b = p.chromium.launch(executable_path=CHROME, headless=True); page = b.new_context(viewport={"width": 1600, "height": 900}).new_page()
    errors = []
    page.on("console", lambda m: errors.append(m.text) if m.type == "error" else None)
    page.goto(url, wait_until="domcontentloaded", timeout=120000); page.wait_for_timeout(8000)
    page.goto(base + "/lightning/app/06m58000000faEYAAY", wait_until="domcontentloaded"); page.wait_for_timeout(6000)
    page.goto(base + "/lightning/n/Case_Tasks", wait_until="domcontentloaded"); page.locator("table[role=treegrid]").first.wait_for(timeout=90000); page.wait_for_timeout(5000)
    t = page.locator("table[role=treegrid]:visible").first
    print("headers:", [h.strip() for h in t.locator("thead th[data-field]").all_inner_texts()])
    page.screenshot(path=os.path.join(OUT, "DMT_TCM_DEV-after-line-opp-columns-CIBGLOBALD-5139.png"))
    ths = t.locator("thead th[data-field]")
    for i in range(1, ths.count()):
        th = ths.nth(i); label = th.inner_text().strip()
        th.locator(".column-filter-button").click(); page.wait_for_timeout(700)
        opts = [o.replace("\n", " x") for o in page.locator("c-dmt_column_filter li, c-dmt_column_filter .filter-option").all_inner_texts()][:6]
        print(f"{label}: {opts}")
        page.keyboard.press("Escape"); page.wait_for_timeout(300)
    print("console errors:", errors)
    b.close()
