"""CIBGLOBALD-5139 - Untick one TASK STATUS value (Not Started), Apply: which statuses stay visible (parent and child
rows), row counts, and what is saved. Ends with Clear all."""
import json, os, subprocess, sys, time, collections
from playwright.sync_api import sync_playwright
OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True)
VALUE = sys.argv[2] if len(sys.argv) > 2 else "Not Started"
CHROME = os.path.expandvars(r"%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe")
r = subprocess.run("sf org open --url-only --target-org DMT_TCM_DEV --json", shell=True, capture_output=True, text=True)
url = json.loads(r.stdout[r.stdout.index("{"):])["result"]["url"]; base = url.split("/secur/")[0]
errors = []


def grid(page):
    return page.locator("table[role=treegrid]:visible").first


def statuses(page):
    g = grid(page)
    idx = [h.get_attribute("data-field") for h in g.locator("thead th[data-field]").all()].index("cv_Task_Status")
    rows = g.locator("c-dmt_custom_tree_row tr")
    out = []
    for i in range(rows.count()):
        tr = rows.nth(i)
        cells = tr.locator("td")
        level = tr.get_attribute("aria-level") or "?"
        # first td may be a selection/expander cell: take the cell aligned with the header index
        texts = [c.strip() for c in cells.all_inner_texts()]
        out.append((level, texts[idx] if idx < len(texts) else "?"))
    return out


with sync_playwright() as p:
    b = p.chromium.launch(executable_path=CHROME, headless=True)
    page = b.new_context(viewport={"width": 1600, "height": 900}).new_page()
    page.on("pageerror", lambda e: errors.append("PAGEERROR " + str(e)[:300]))
    page.on("console", lambda m: errors.append("CONSOLE " + m.text[:300]) if m.type == "error" and "Content Security" not in m.text and "Permissions policy" not in m.text else None)
    page.goto(url, wait_until="domcontentloaded", timeout=120000); page.wait_for_timeout(8000)
    page.goto(base + "/lightning/app/06m58000000faEYAAY", wait_until="domcontentloaded"); page.wait_for_timeout(6000)
    page.goto(base + "/lightning/n/Case_Tasks", wait_until="domcontentloaded")
    grid(page).wait_for(timeout=90000); page.wait_for_timeout(6000)
    before = statuses(page)
    print("before:", len(before), collections.Counter(s for _, s in before))
    grid(page).locator("th[data-field='cv_Task_Status'] .column-filter-button").click(); page.wait_for_timeout(1500)
    pop = page.locator("c-dmt_column_filter section").first
    print("options:", [t.replace("\n", " ") for t in pop.locator(".column-filter__item").all_inner_texts()])
    print("summary before:", pop.locator("p.slds-text-body_small").inner_text())
    pop.locator(".column-filter__item", has_text=VALUE).locator(".slds-checkbox__label").first.click(); page.wait_for_timeout(300)
    print("summary after untick:", pop.locator("p.slds-text-body_small").inner_text(),
          "| checked:", pop.locator(".column-filter__item input[type=checkbox]").evaluate_all("els => els.map(e => e.checked)"))
    page.on("request", lambda req: print("APEX CALL:", (req.post_data or "")[:0] or "saveCaseTasks" in (req.post_data or "")) if "aura" in req.url and "saveCaseTasks" in (req.post_data or "") else None)
    t0 = time.time()
    pop.get_by_role("button", name="Apply").click()
    page.wait_for_timeout(200)
    print("spinner 0.2s after Apply:", page.locator("lightning-spinner:visible").count())
    page.wait_for_timeout(4000)
    after = statuses(page)
    print("after:", len(after), collections.Counter(s for _, s in after))
    print("rows with", VALUE, ":", [(lvl, s) for lvl, s in after if s == VALUE][:10])
    print("pills:", page.locator(".column-filter-pills lightning-pill").all_inner_texts())
    page.screenshot(path=os.path.join(OUT, "exclude.png"))
    if page.get_by_role("button", name="Clear all filters").count():
        page.get_by_role("button", name="Clear all filters").click(); page.wait_for_timeout(3000)
    print("errors:", errors)
    b.close()
