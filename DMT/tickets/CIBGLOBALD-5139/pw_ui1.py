"""CIBGLOBALD-5139 - UI test 1: default view, column filter, pills, settings modal."""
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
    page.screenshot(path=os.path.join(OUT, name + ".png")); print("shot", name)

def headers(page):
    t = page.locator("table[role=treegrid]:visible").first
    return [h.strip() for h in t.locator("thead th").all_inner_texts()]

def visible_rows(page):
    return page.locator("table[role=treegrid]:visible").first.locator("c-dmt_custom_tree_row tr").count()

with sync_playwright() as p:
    b = p.chromium.launch(executable_path=CHROME, headless=True)
    page = b.new_context(viewport={"width": 1600, "height": 900}).new_page()
    page.on("console", lambda m: m.type == "error" and "Permissions policy" not in m.text and "Content Security" not in m.text and errors.append(m.text[:300]))
    page.on("pageerror", lambda e: errors.append("PAGEERROR " + str(e)[:300]))
    page.goto(url, wait_until="domcontentloaded", timeout=120000); page.wait_for_timeout(8000)
    page.goto(base + "/lightning/app/06m58000000faEYAAY", wait_until="domcontentloaded"); page.wait_for_timeout(6000)
    page.goto(base + "/lightning/n/Case_Tasks", wait_until="domcontentloaded")
    page.locator("table[role=treegrid]").first.wait_for(timeout=90000); page.wait_for_timeout(4000)
    shot(page, "01-default")
    print("headers:", headers(page))
    print("settings button:", page.locator("lightning-button-icon[title^='Table settings'] button, button[title^='Table settings']").count())
    print("filter buttons:", page.locator("table[role=treegrid]:visible .column-filter-button").count())
    print("rows (pending tab):", visible_rows(page))

    # Column filter on TASK STATUS
    page.locator("table[role=treegrid]:visible th[data-field='cv_Task_Status'] .column-filter-button").click()
    page.wait_for_timeout(1500)
    pop = page.locator("c-dmt_column_filter section").first
    print("popover visible:", pop.is_visible())
    print("popover options:", pop.locator(".column-filter__item").all_inner_texts()[:12])
    shot(page, "02-filter-open")
    # Untick all, tick the first option, apply
    pop.locator(".column-filter__select-all .slds-checkbox__label").first.click(); page.wait_for_timeout(300)
    first_label = pop.locator(".column-filter__item").first.inner_text().split("\n")[0]
    pop.locator(".column-filter__item .slds-checkbox__label").nth(5).click(); page.wait_for_timeout(300)
    pop.get_by_role("button", name="Apply").click(); page.wait_for_timeout(2500)
    print("filtered on:", first_label, "| rows now:", visible_rows(page))
    print("pills:", page.locator(".column-filter-pills lightning-pill").all_inner_texts())
    print("status column values:", sorted(set(page.locator("table[role=treegrid]:visible c-dmt_custom_tree_row td:nth-child(2)").all_inner_texts()))[:10])
    shot(page, "03-filtered")

    # Second filter on CLIENT combined
    page.locator("table[role=treegrid]:visible th[data-field='cv_Client'] .column-filter-button").click(); page.wait_for_timeout(1500)
    pop = page.locator("c-dmt_column_filter section").first
    print("client options (cascading):", pop.locator(".column-filter__item").all_inner_texts()[:8])
    shot(page, "04-client-filter-open")
    pop.get_by_role("button", name="Cancel").click(); page.wait_for_timeout(800)
    print("popover closed:", page.locator("c-dmt_column_filter").count() == 0)

    # General search combined with the column filter
    page.locator("c-search-bar-datatable input").first.fill("zzzz-no-match"); page.wait_for_timeout(2500)
    print("rows with search no-match:", visible_rows(page))
    page.locator("c-search-bar-datatable input").first.fill(""); page.wait_for_timeout(2500)
    print("rows after clearing search:", visible_rows(page))

    # Clear all
    page.get_by_role("button", name="Clear all filters").click(); page.wait_for_timeout(2500)
    print("pills after clear all:", page.locator(".column-filter-pills").count(), "| rows:", visible_rows(page))

    # Settings modal
    page.locator("button[title^='Table settings']").first.click(); page.wait_for_timeout(3000)
    shot(page, "05-settings-modal")
    modal = page.locator("lightning-modal-body, .slds-modal__content").first
    print("modal text start:", modal.inner_text()[:300].replace("\n", " | "))
    print("console errors:", errors[:10])
    b.close()
