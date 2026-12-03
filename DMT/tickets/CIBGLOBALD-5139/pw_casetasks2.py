"""CIBGLOBALD-5139 - Case Tasks exploration, run 2: resize, scroll, tabs, closed-task modal, row counts."""
import json, os, subprocess, sys
from playwright.sync_api import sync_playwright

OUT = sys.argv[1]
os.makedirs(OUT, exist_ok=True)
CHROME = os.path.expandvars(r"%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe")
res = subprocess.run("sf org open --url-only --target-org DMT_TCM_DEV --json", shell=True, capture_output=True, text=True)
url = json.loads(res.stdout[res.stdout.index("{"):])["result"]["url"]
base = url.split("/secur/")[0]

def shot(page, name):
    page.screenshot(path=os.path.join(OUT, name + ".png")); print("shot", name)

MEASURE = """t => {
  const ths = Array.from(t.querySelectorAll('thead th')).map(h => [h.innerText.trim(), Math.round(h.getBoundingClientRect().width)]);
  const sc = t.closest('.table-scroller');
  const cs = getComputedStyle(t);
  const rows = Array.from(t.querySelectorAll('tbody tr'));
  const firstChild = rows.find(r => !r.className.includes('group') && r.querySelectorAll('td').length > 1);
  const parentCells = rows[0] ? Array.from(rows[0].querySelectorAll('td')).map(td => Math.round(td.getBoundingClientRect().left)) : [];
  const childCells = firstChild ? Array.from(firstChild.querySelectorAll('td')).map(td => Math.round(td.getBoundingClientRect().left)) : [];
  return {headers: ths, tableWidth: Math.round(t.getBoundingClientRect().width), tableLayout: cs.tableLayout, cls: t.className,
          scroller: sc ? {sw: sc.scrollWidth, cw: sc.clientWidth, sh: sc.scrollHeight, ch: sc.clientHeight, ox: getComputedStyle(sc).overflowX} : null,
          rows: rows.length, parentLefts: parentCells.slice(0,6), childLefts: childCells.slice(0,6),
          headerLefts: Array.from(t.querySelectorAll('thead th')).slice(0,6).map(h => Math.round(h.getBoundingClientRect().left))};
}"""

with sync_playwright() as p:
    b = p.chromium.launch(executable_path=CHROME, headless=True)
    page = b.new_context(viewport={"width": 1600, "height": 900}).new_page()
    page.on("console", lambda m: m.type == "error" and print("console error:", m.text[:200]))
    page.goto(url, wait_until="domcontentloaded", timeout=120000); page.wait_for_timeout(8000)
    page.goto(base + "/lightning/app/06m58000000faEYAAY", wait_until="domcontentloaded", timeout=120000); page.wait_for_timeout(6000)
    page.goto(base + "/lightning/n/Case_Tasks", wait_until="domcontentloaded", timeout=120000)
    page.locator("table[role=treegrid]").first.wait_for(timeout=90000); page.wait_for_timeout(4000)

    vis = lambda: page.locator("table[role=treegrid]:visible").first
    print("tables", page.locator("table[role=treegrid]").count())
    print("MEASURE initial", json.dumps(vis().evaluate(MEASURE), ensure_ascii=False))

    # Resize: drag the TASK handle with real mouse events, slowly
    h = vis().locator("th .resize-handle").first
    bb = h.bounding_box(); print("handle", bb)
    x, y = bb["x"] + bb["width"] / 2, bb["y"] + bb["height"] / 2
    page.mouse.move(x, y); page.mouse.down(); page.wait_for_timeout(200)
    for i in range(1, 21):
        page.mouse.move(x + i * 10, y); page.wait_for_timeout(20)
    page.mouse.up(); page.wait_for_timeout(800)
    m = vis().evaluate(MEASURE); print("after drag +200 headers", m["headers"][:4], "tableWidth", m["tableWidth"], "scroller", m["scroller"], "cls", m["cls"])
    shot(page, "10-after-drag")

    # Shrink CLIENT column
    hc = vis().locator("th[data-field=client] .resize-handle")
    bb = hc.bounding_box(); x, y = bb["x"] + bb["width"] / 2, bb["y"] + bb["height"] / 2
    page.mouse.move(x, y); page.mouse.down()
    for i in range(1, 11): page.mouse.move(x - i * 8, y); page.wait_for_timeout(20)
    page.mouse.up(); page.wait_for_timeout(800)
    m = vis().evaluate(MEASURE); print("after shrink client", [hh for hh in m["headers"] if hh[0] == "CLIENT"], "tableWidth", m["tableWidth"])

    # Scroll the table horizontally to see the last columns
    page.locator(".table-scroller:visible").first.evaluate("s => { s.scrollLeft = s.scrollWidth; }"); page.wait_for_timeout(800)
    shot(page, "11-scrolled-right")
    # Scroll down to load more rows (lazy pages of 30)
    page.locator(".table-scroller:visible").first.evaluate("s => { s.scrollTop = s.scrollHeight; }"); page.wait_for_timeout(2000)
    print("rows after scroll down", vis().evaluate("t => t.querySelectorAll('tbody tr').length"))

    # Tabs: rows per tab
    tabs = page.locator(".custom-tabs li")
    for i in range(tabs.count()):
        tabs.nth(i).click(); page.wait_for_timeout(1500)
        t = vis()
        print("tab", tabs.nth(i).inner_text().strip(), "rows", t.evaluate("t => t.querySelectorAll('tbody tr').length"),
              "first row:", t.locator("tbody tr").first.inner_text()[:160].replace("\n", " | "))
        shot(page, f"12-tab{i+1}")

    # Closed Features tab: open a closed task link (should open the history modal, not navigate)
    tabs.nth(2).click(); page.wait_for_timeout(1500)
    links = vis().locator("tbody a.custom-url")
    print("modal links in Closed Features", links.count())
    if links.count():
        links.first.click(); page.wait_for_timeout(4000)
        shot(page, "13-closed-task-modal")
        print("modal header:", page.locator(".slds-modal__header:visible, .slds-modal__title:visible").first.inner_text()[:200] if page.locator(".slds-modal__header:visible, .slds-modal__title:visible").count() else "no modal header found")
        page.keyboard.press("Escape"); page.wait_for_timeout(1000)

    # Pending tab: task link target
    tabs.nth(0).click(); page.wait_for_timeout(1200)
    fu = vis().locator("tbody lightning-formatted-url a").first
    print("pending task link href", fu.get_attribute("href"), "target", fu.get_attribute("target"))

    # Status filter options and date filter inputs
    page.locator("c-dmt_multi_select_combobox").nth(1).click(); page.wait_for_timeout(1000)
    shot(page, "14-status-filter")
    print("status options", page.locator("c-dmt_multi_select_combobox").nth(1).inner_text()[:400].replace("\n", " | "))
    b.close()
