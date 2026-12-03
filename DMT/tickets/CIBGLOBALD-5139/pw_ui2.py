"""CIBGLOBALD-5139 - UI test 2: settings save (columns, order, formats), persistence after reload, resize persistence, restore default."""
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

def open_case_tasks(page):
    page.goto(base + "/lightning/n/Case_Tasks", wait_until="domcontentloaded")
    page.locator("table[role=treegrid]").first.wait_for(timeout=90000); page.wait_for_timeout(5000)

def first_row_cells(page):
    return [c.strip() for c in grid(page).locator("c-dmt_custom_tree_row tr").nth(2).locator("td").all_inner_texts()]

def move_to_visible(modal, label):
    modal.locator("lightning-dual-listbox li", has_text=label).first.click()
    modal.locator("lightning-dual-listbox button[title^='Move selection to Visible']").click()

def move_to_hidden(modal, label):
    modal.locator("lightning-dual-listbox li", has_text=label).first.click()
    modal.locator("lightning-dual-listbox button[title^='Move selection to Hidden']").click()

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
    open_case_tasks(page)
    print("before:", headers(page)[:6])

    page.locator("button[title^='Table settings']").first.click(); page.wait_for_timeout(3000)
    modal = page.locator("lightning-modal-body").first
    move_to_hidden(modal, "RESULT"); page.wait_for_timeout(400)
    move_to_visible(modal, "AMOUNT"); page.wait_for_timeout(400)
    move_to_visible(modal, "BOOKING GEOGRAPHY"); page.wait_for_timeout(400)
    # TASK down two positions (it can move, not be hidden)
    modal.locator("lightning-dual-listbox li", has_text="TASK STATUS").first.click()
    modal.locator("lightning-dual-listbox button[title^='Move selection up']").click(); page.wait_for_timeout(300)
    page.wait_for_timeout(800)
    print("format rows:", [t.split("\n")[0] for t in modal.locator(".format-row__label").all_inner_texts()][:6])
    pick_format(modal, "Start_Date", "Date only"); page.wait_for_timeout(400)
    pick_format(modal, "Amount", "compact"); page.wait_for_timeout(400)
    pick_format(modal, "Client", "Full text"); page.wait_for_timeout(400)
    print("previews:", modal.locator(".format-row__preview").all_inner_texts()[:4])
    shot(page, "10-modal-edited")
    page.locator("lightning-modal-footer").get_by_role("button", name="Save").click(); page.wait_for_timeout(4000)
    shot(page, "11-after-save")
    print("after save:", headers(page))
    print("row cells:", first_row_cells(page)[:8])
    print("amount values:", [v for v in grid(page).locator("c-dmt_custom_tree_row td").all_inner_texts() if 'EUR' in v][:5])
    task_link = grid(page).locator("lightning-formatted-url a").first
    print("TASK link target:", task_link.get_attribute("target"), "| position of TASK:", headers(page).index("TASK") if "TASK" in headers(page) else None)

    # Resize CLIENT
    h = grid(page).locator("th[data-field='cv_Client'] .resize-handle")
    bb = h.bounding_box(); h.hover(); page.mouse.down()
    for i in range(1, 16):
        page.mouse.move(bb["x"] + bb["width"] / 2 + i * 10, bb["y"] + bb["height"] / 2); page.wait_for_timeout(30)
    page.mouse.up(); page.wait_for_timeout(2500)
    client_width = round(grid(page).locator("th[data-field='cv_Client']").bounding_box()["width"])
    print("client width after resize:", client_width)
    shot(page, "12-resized")

    # Reload: preferences persist
    open_case_tasks(page)
    print("after reload:", headers(page))
    print("client width after reload:", round(grid(page).locator("th[data-field='cv_Client']").bounding_box()["width"]))
    print("row cells after reload:", first_row_cells(page)[:8])
    shot(page, "13-after-reload")

    # Restore default
    page.locator("button[title^='Table settings']").first.click(); page.wait_for_timeout(3000)
    page.locator("lightning-modal-footer").get_by_role("button", name="Restore default view").click(); page.wait_for_timeout(800)
    shot(page, "14-restore-confirm")
    page.get_by_role("button", name="Yes, restore").click(); page.wait_for_timeout(4000)
    print("after restore:", headers(page))
    print("console errors:", errors[:10])
    b.close()
