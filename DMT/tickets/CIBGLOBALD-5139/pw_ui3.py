"""CIBGLOBALD-5139 - UI test 3: move TASK, link + modal from the new position, month names, child-row alignment, restore."""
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

def grid(page):
    return page.locator("table[role=treegrid]:visible").first

def headers(page):
    return [h.strip() for h in grid(page).locator("thead th").all_inner_texts()]

def open_settings(page):
    page.locator("button[title^='Table settings']").first.click(); page.wait_for_timeout(3000)
    return page.locator("lightning-modal-body").first

def pick_format(modal, key, option_label):
    combo = modal.locator(f"lightning-combobox[data-key='{key}']")
    combo.locator("button, input").first.click()
    combo.locator("lightning-base-combobox-item", has_text=option_label).first.click()

with sync_playwright() as p:
    b = p.chromium.launch(executable_path=CHROME, headless=True)
    page = b.new_context(viewport={"width": 1600, "height": 900}).new_page()
    page.on("console", lambda m: m.type == "error" and "Permissions policy" not in m.text and "Content Security" not in m.text and errors.append(m.text[:300]))
    page.on("pageerror", lambda e: errors.append("PAGEERROR " + str(e)[:300]))
    page.goto(url, wait_until="domcontentloaded", timeout=120000); page.wait_for_timeout(8000)
    page.goto(base + "/lightning/app/06m58000000faEYAAY", wait_until="domcontentloaded"); page.wait_for_timeout(6000)
    page.goto(base + "/lightning/n/Case_Tasks", wait_until="domcontentloaded")
    page.locator("table[role=treegrid]").first.wait_for(timeout=90000); page.wait_for_timeout(5000)

    # Child-row alignment: expand the first case and compare cell lefts of parent and child with headers
    grid(page).locator("c-dmt_custom_tree_row tr button.slds-button_icon").first.click(); page.wait_for_timeout(1200)
    lefts = grid(page).evaluate("""t => {
        const heads = Array.from(t.querySelectorAll('thead th')).slice(0, 5).map(h => Math.round(h.getBoundingClientRect().left));
        const rows = [];
        t.querySelectorAll('c-dmt_custom_tree_row').forEach(r => r.shadowRoot ? r.shadowRoot.querySelectorAll('tr').forEach(tr => rows.push(tr)) : r.querySelectorAll('tr').forEach(tr => rows.push(tr)));
        const cellLefts = tr => Array.from(tr.querySelectorAll('td > div')).slice(0, 5).map(d => Math.round(d.getBoundingClientRect().left));
        return { heads, parent: rows[0] ? cellLefts(rows[0]) : [], child: rows[1] ? cellLefts(rows[1]) : [] };
    }""")
    print("header lefts", lefts["heads"], "| parent text lefts", lefts["parent"], "| child text lefts", lefts["child"])
    shot(page, "20-child-row")

    # Move TASK two positions down, START DATE format date only
    modal = open_settings(page)
    # Try to hide TASK: it must come back with a notice
    modal.locator("lightning-dual-listbox li", has_text="TASK").first.click(); page.wait_for_timeout(300)
    modal.locator("lightning-dual-listbox button[title^='Move selection to Hidden']").click(); page.wait_for_timeout(800)
    notice = modal.locator("p[role=status]")
    print("hide TASK notice:", notice.inner_text() if notice.count() else "none")
    modal.locator("lightning-dual-listbox li", has_text="TASK").first.click(); page.wait_for_timeout(300)
    down = modal.locator("lightning-dual-listbox button[title^='Move selection down']")
    down.click(); page.wait_for_timeout(300); down.click(); page.wait_for_timeout(300)
    pick_format(modal, "Start_Date", "Date only"); page.wait_for_timeout(300)
    print("start date preview:", modal.locator(".format-row__preview").first.inner_text())
    page.locator("lightning-modal-footer").get_by_role("button", name="Save").click(); page.wait_for_timeout(4000)
    hs = headers(page)
    print("headers after moving TASK:", hs[:6])
    task_index = hs.index("TASK")
    first_row = grid(page).locator("c-dmt_custom_tree_row tr").first
    cells = first_row.locator("td")
    print("chevron in first cell:", cells.nth(0).locator("button.slds-button_icon").count() > 0)
    link = cells.nth(task_index).locator("lightning-formatted-url a")
    print("TASK link in column", task_index, "target:", link.get_attribute("target") if link.count() else None, "href:", link.get_attribute("href") if link.count() else None)
    print("start date cell:", cells.nth(hs.index("START DATE")).inner_text())
    shot(page, "21-task-moved")

    # Closed Features: TASK link at the new position opens the Task detail modal
    page.locator(".custom-tabs li", has_text="Closed Features").click(); page.wait_for_timeout(1500)
    modal_link = grid(page).locator("c-dmt_custom_tree_row tr").first.locator("td").nth(task_index).locator("a.custom-url")
    print("closed feature modal link present:", modal_link.count())
    if modal_link.count():
        modal_link.click(); page.wait_for_timeout(4000)
        title = page.locator(".slds-modal__header:visible h1, .slds-modal__header:visible h2").first
        print("modal title:", title.inner_text() if title.count() else "none")
        shot(page, "22-closed-task-modal")
        page.get_by_role("button", name="Close").last.click(); page.wait_for_timeout(1000)

    # Restore default view for the next tests
    page.locator(".custom-tabs li", has_text="Pending Tasks").click(); page.wait_for_timeout(800)
    open_settings(page)
    page.locator("lightning-modal-footer").get_by_role("button", name="Restore default view").click(); page.wait_for_timeout(600)
    page.get_by_role("button", name="Yes, restore").click(); page.wait_for_timeout(4000)
    print("after restore:", headers(page)[:5])
    print("console errors:", errors[:10])
    b.close()
