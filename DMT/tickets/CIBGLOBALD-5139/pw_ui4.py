"""CIBGLOBALD-5139 - UI test 4: Case record page grid (personalization off), mass actions with column filter, 1366 px."""
import json, os, subprocess, sys
from playwright.sync_api import sync_playwright

OUT = sys.argv[1]
os.makedirs(OUT, exist_ok=True)
CHROME = os.path.expandvars(r"%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe")
r = subprocess.run("sf org open --url-only --target-org DMT_TCM_DEV --json", shell=True, capture_output=True, text=True)
url = json.loads(r.stdout[r.stdout.index("{"):])["result"]["url"]
base = url.split("/secur/")[0]
errors = []

def shot(page, name):
    page.screenshot(path=os.path.join(OUT, name + ".png"), full_page=False); print("shot", name)

def grid(page):
    return page.locator("table[role=treegrid]:visible").first

with sync_playwright() as p:
    b = p.chromium.launch(executable_path=CHROME, headless=True)
    ctx = b.new_context(viewport={"width": 1366, "height": 768})
    page = ctx.new_page()
    page.on("console", lambda m: m.type == "error" and "Permissions policy" not in m.text and "Content Security" not in m.text and errors.append(m.text[:300]))
    page.on("pageerror", lambda e: errors.append("PAGEERROR " + str(e)[:300]))
    page.goto(url, wait_until="domcontentloaded", timeout=120000); page.wait_for_timeout(8000)
    page.goto(base + "/lightning/app/06m58000000faEYAAY", wait_until="domcontentloaded"); page.wait_for_timeout(6000)
    page.goto(base + "/lightning/n/Case_Tasks", wait_until="domcontentloaded")
    page.locator("table[role=treegrid]").first.wait_for(timeout=90000); page.wait_for_timeout(5000)
    shot(page, "30-1366-default")
    sc = page.locator(".table-scroller:visible").first.evaluate("s => [s.scrollWidth, s.clientWidth, document.documentElement.scrollWidth, window.innerWidth]")
    print("1366: table scrollWidth/clientWidth, page scrollWidth/innerWidth:", sc)

    # Column filter + mass action selection
    grid(page).locator("th[data-field='cv_Line_Opp_Status'] .column-filter-button").click(); page.wait_for_timeout(1500)
    pop = page.locator("c-dmt_column_filter section").first
    print("line/opp status options:", pop.locator(".column-filter__item").all_inner_texts())
    pop.locator(".column-filter__select-all .slds-checkbox__label").first.click(); page.wait_for_timeout(300)
    pop.locator(".column-filter__item", has_text="Draft").locator(".slds-checkbox__label").first.click(); page.wait_for_timeout(300)
    pop.get_by_role("button", name="Apply").click(); page.wait_for_timeout(2500)
    rows = grid(page).locator("c-dmt_custom_tree_row tr").count()
    print("rows with Line/Opp status = Draft:", rows)
    page.get_by_role("button", name="Close the approval").click(); page.wait_for_timeout(1500)
    print("selection checkboxes:", grid(page).locator("c-dmt_custom_tree_row lightning-input").count(), "| footer:", page.locator(".slds-docked-form-footer").count())
    shot(page, "31-mass-action-with-filter")
    page.locator(".slds-docked-form-footer").get_by_role("button", name="Cancel").click(); page.wait_for_timeout(1500)
    print("rows after cancel (filter kept):", grid(page).locator("c-dmt_custom_tree_row tr").count(), "| pills:", page.locator(".column-filter-pills lightning-pill").count())
    page.get_by_role("button", name="Clear all filters").click(); page.wait_for_timeout(1500)

    # Case record page: task history grid (personalization off)
    page.goto(base + "/lightning/r/Case/500gN00000F2cgVQAR/view", wait_until="domcontentloaded")
    try:
        page.locator("c-dmt_case_tasks_recordpage table[role=treegrid], c-dmt_case_parent_tasks_recordpage table[role=treegrid]").first.wait_for(timeout=60000)
        rp = page.locator("c-dmt_case_tasks_recordpage table[role=treegrid], c-dmt_case_parent_tasks_recordpage table[role=treegrid]").first
        rp.scroll_into_view_if_needed(); page.wait_for_timeout(2000)
        print("record page grid headers:", [h.strip() for h in rp.locator("thead th").all_inner_texts()])
        print("record page filter buttons (expected 0):", rp.locator(".column-filter-button").count())
        print("record page rows:", rp.locator("c-dmt_custom_tree_row tr").count())
        shot(page, "32-case-record-page")
    except Exception as e:
        print("record page grid not found:", str(e)[:200])
        shot(page, "32-case-record-page-missing")
    print("console errors:", errors[:10])
    b.close()
