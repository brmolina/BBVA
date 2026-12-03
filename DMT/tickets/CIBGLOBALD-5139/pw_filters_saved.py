"""CIBGLOBALD-5139 - Column filters saved with the view: filter TASK STATUS, reload -> same rows, pill and blue icon;
Clear all, reload -> no filter. Ends with no filter saved (columns unchanged)."""
import json, os, subprocess, sys
from playwright.sync_api import sync_playwright
OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True)
CHROME = os.path.expandvars(r"%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe")
r = subprocess.run("sf org open --url-only --target-org DMT_TCM_DEV --json", shell=True, capture_output=True, text=True)
url = json.loads(r.stdout[r.stdout.index("{"):])["result"]["url"]; base = url.split("/secur/")[0]
errors = []


def grid(page):
    return page.locator("table[role=treegrid]:visible").first


def state(page, tag):
    g = grid(page)
    print(f"[{tag}] rows:", g.locator("c-dmt_custom_tree_row tr").count(),
          "| pills:", page.locator(".column-filter-pills lightning-pill").all_inner_texts(),
          "| active filter icons:", g.locator(".column-filter-button_active").count(),
          "| toasts:", page.locator("div.forceToastMessage, .toastMessage").count())


def open_tasks(page):
    page.goto(base + "/lightning/n/Case_Tasks", wait_until="domcontentloaded")
    page.locator("table[role=treegrid]").first.wait_for(timeout=90000); page.wait_for_timeout(6000)


with sync_playwright() as p:
    b = p.chromium.launch(executable_path=CHROME, headless=True)
    page = b.new_context(viewport={"width": 1600, "height": 900}).new_page()
    page.on("pageerror", lambda e: errors.append("PAGEERROR " + str(e)[:200] + " | " + page.url))
    page.goto(url, wait_until="domcontentloaded", timeout=120000); page.wait_for_timeout(8000)
    page.goto(base + "/lightning/app/06m58000000faEYAAY", wait_until="domcontentloaded"); page.wait_for_timeout(6000)
    open_tasks(page)
    state(page, "start")
    grid(page).locator("th[data-field='cv_Task_Status'] .column-filter-button").click(); page.wait_for_timeout(1500)
    pop = page.locator("c-dmt_column_filter section").first
    print("options:", pop.locator(".column-filter__item").all_inner_texts()[:8])
    pop.locator(".column-filter__select-all .slds-checkbox__label").first.click(); page.wait_for_timeout(300)
    pop.locator(".column-filter__item .slds-checkbox__label").first.click(); page.wait_for_timeout(300)
    pop.get_by_role("button", name="Apply").click(); page.wait_for_timeout(4000)
    state(page, "after apply")
    open_tasks(page)
    state(page, "after reload")
    page.screenshot(path=os.path.join(OUT, "filters-after-reload.png"))
    page.get_by_role("button", name="Clear all filters").click(); page.wait_for_timeout(4000)
    state(page, "after clear all")
    open_tasks(page)
    state(page, "after reload 2")
    print("page errors:", [e for e in errors if "dES_lwc_DynamicButtons" not in e])
    b.close()
