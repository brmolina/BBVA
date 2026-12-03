"""CIBGLOBALD-5139 - Case record page grids (dmt_case_tasks_recordpage, dmt_case_parent_tasks_recordpage) after the shared
dmt_custom_tree_grid / dmt_custom_tree_row changes: no filter buttons, link targets, resize without sorting, page errors."""
import json, os, subprocess, sys
from playwright.sync_api import sync_playwright
OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True)
CASE_ID = sys.argv[2] if len(sys.argv) > 2 else "500gN00000F2cgVQAR"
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
    page.goto(base + f"/lightning/r/Case/{CASE_ID}/view", wait_until="domcontentloaded"); page.wait_for_timeout(12000)
    tabs = [t.strip() for t in page.get_by_role("tab").all_inner_texts() if t.strip()]
    print("tabs:", tabs)
    for i, name in enumerate(tabs):
        try:
            page.get_by_role("tab", name=name).first.click(); page.wait_for_timeout(5000)
        except Exception:
            continue
        grids = page.locator("c-dmt_custom_tree_grid:visible")
        if not grids.count():
            continue
        host = grids.first.evaluate("e => e.parentElement && e.getRootNode().host ? e.getRootNode().host.tagName : ''")
        rp = page.locator("table[role=treegrid]:visible").first
        print(f"--- tab '{name}' grid inside {host}")
        print("headers:", [h.strip() for h in rp.locator("thead th").all_inner_texts()])
        print("filter buttons (expected 0):", rp.locator(".column-filter-button").count())
        print("resize handles:", rp.locator("th .resize-handle").count())
        rows = rp.locator("c-dmt_custom_tree_row tr")
        print("rows:", rows.count())
        targets = rp.locator("lightning-formatted-url a").evaluate_all(
            "els => els.slice(0, 12).map(a => (a.closest('td') ? a.closest('td').cellIndex : '?') + ':' + a.target)")
        print("link cellIndex:target (old rule: first column _blank, others _self):", targets)
        indents = rp.locator("c-dmt_custom_tree_row td div[style]").evaluate_all("els => els.slice(0, 6).map(d => d.getAttribute('style'))")
        print("indent styles (first cell only):", indents)
        # Resize the 3rd column and check that no sort happened
        before = [h.strip() for h in rp.locator("tbody tr td:nth-child(3)").all_inner_texts()[:5]]
        handle = rp.locator("th .resize-handle").nth(1)
        if handle.count():
            box = handle.bounding_box()
            page.mouse.move(box["x"] + box["width"] / 2, box["y"] + box["height"] / 2); page.mouse.down()
            page.mouse.move(box["x"] + 80, box["y"] + box["height"] / 2, steps=8); page.mouse.up(); page.wait_for_timeout(1500)
            after = [h.strip() for h in rp.locator("tbody tr td:nth-child(3)").all_inner_texts()[:5]]
            print("order unchanged after resize:", before == after, "| spinners:", page.locator("lightning-spinner:visible").count())
        page.screenshot(path=os.path.join(OUT, f"60-record-page-tab{i}.png"))
    print("page errors:", errors)
    b.close()
