"""CIBGLOBALD-5139 - read-only exploration of the Case Tasks screen in DMT_TCM_DEV."""
import json, os, subprocess, sys, time
from playwright.sync_api import sync_playwright

OUT = sys.argv[1]
os.makedirs(OUT, exist_ok=True)
CHROME = os.path.expandvars(r"%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe")

res = subprocess.run("sf org open --url-only --target-org DMT_TCM_DEV --json", shell=True, capture_output=True, text=True)
url = json.loads(res.stdout[res.stdout.index("{"):])["result"]["url"]
base = url.split("/secur/")[0]

def shot(page, name, full=False):
    page.screenshot(path=os.path.join(OUT, name + ".png"), full_page=full)
    print("shot", name)

# Deep querySelectorAll through shadow roots (LWC synthetic shadow is usually light DOM, but be safe)
DEEP = """
(sel) => { const out=[]; const walk=(root)=>{ root.querySelectorAll(sel).forEach(e=>out.push(e));
  root.querySelectorAll('*').forEach(e=>{ if(e.shadowRoot) walk(e.shadowRoot); }); }; walk(document); return out; }
"""

with sync_playwright() as p:
    b = p.chromium.launch(executable_path=CHROME, headless=True)
    ctx = b.new_context(viewport={"width": 1600, "height": 900})
    page = ctx.new_page()
    page.goto(url, wait_until="domcontentloaded", timeout=120000)
    page.wait_for_timeout(8000)
    page.goto(base + "/lightning/app/06m58000000faEYAAY", wait_until="domcontentloaded", timeout=120000)
    page.wait_for_timeout(8000)
    page.goto(base + "/lightning/n/Case_Tasks", wait_until="domcontentloaded", timeout=120000)
    try:
        page.wait_for_selector("c-dmt_custom_tree_grid table, c-dmt-custom-tree-grid table", timeout=90000)
    except Exception as e:
        print("grid not found", e)
    page.wait_for_timeout(5000)
    shot(page, "01-initial")

    info = page.evaluate("""() => {
      const q = s => Array.from(document.querySelectorAll(s));
      const tabs = q('c-dmt_case_tasks_alternative .slds-tabs_default__item, .custom-tabs li').map(l=>l.innerText.trim());
      const grids = q('table[role=treegrid]');
      const g = grids.map(t => ({
        visible: t.offsetParent !== null,
        headers: Array.from(t.querySelectorAll('thead th')).map(h=>h.innerText.trim()),
        rows: t.querySelectorAll('tbody tr').length,
        firstRows: Array.from(t.querySelectorAll('tbody tr')).slice(0,4).map(r=>Array.from(r.querySelectorAll('td')).map(td=>td.innerText.trim().slice(0,40)))
      }));
      const buttons = q('lightning-button button, lightning-button-icon button').map(b=>b.innerText.trim()||b.title).filter(Boolean);
      const inputs = q('input').map(i=>({type:i.type, ph:i.placeholder, name:i.name})).slice(0,20);
      return {tabs, grids:g, buttons, inputs, title: document.title};
    }""")
    print(json.dumps(info, indent=1, ensure_ascii=False))

    # Click each tab and screenshot
    for i, tab in enumerate(page.locator(".custom-tabs li").all()):
        try:
            tab.click(); page.wait_for_timeout(1500)
            shot(page, f"02-tab{i+1}")
            vis = page.evaluate("""() => { const t = Array.from(document.querySelectorAll('table[role=treegrid]')).find(t=>t.offsetParent!==null);
              return t ? t.querySelectorAll('tbody tr').length : -1; }""")
            print("tab", i+1, "visible rows", vis)
        except Exception as e:
            print("tab click failed", i, e)
    page.locator(".custom-tabs li").first.click(); page.wait_for_timeout(1500)

    # Expand first parent row, screenshot
    try:
        btn = page.locator("table[role=treegrid] tbody button.slds-button_icon").first
        btn.click(); page.wait_for_timeout(1500); shot(page, "03-expanded")
    except Exception as e:
        print("expand failed", e)

    # Open the multi-select (client) filter
    try:
        page.locator("c-dmt_multi_select_combobox").first.click(); page.wait_for_timeout(1500); shot(page, "04-client-filter-open")
        page.keyboard.press("Escape"); page.mouse.click(5, 300); page.wait_for_timeout(800)
    except Exception as e:
        print("filter open failed", e)

    # Sort by header click (START DATE)
    try:
        page.locator("table[role=treegrid] th", has_text="START DATE").first.click(); page.wait_for_timeout(2000); shot(page, "05-sorted-startdate")
    except Exception as e:
        print("sort failed", e)

    # Resize TASK column by dragging its handle
    try:
        h = page.locator("table[role=treegrid] th .resize-handle").first
        bb = h.bounding_box(); print("handle box", bb)
        page.mouse.move(bb["x"] + bb["width"]/2, bb["y"] + bb["height"]/2); page.mouse.down()
        page.mouse.move(bb["x"] + 200, bb["y"] + 5, steps=10); page.mouse.up(); page.wait_for_timeout(1000)
        shot(page, "06-resized-task")
        widths = page.evaluate("""() => { const t = Array.from(document.querySelectorAll('table[role=treegrid]')).find(t=>t.offsetParent!==null);
          return Array.from(t.querySelectorAll('thead th')).map(h=>[h.innerText.trim(), Math.round(h.getBoundingClientRect().width)]); }""")
        print("widths after resize", widths)
        sc = page.evaluate("""() => { const s=document.querySelector('.table-scroller'); return s?[s.scrollWidth,s.clientWidth,s.scrollHeight,s.clientHeight]:null; }""")
        print("scroller sizes", sc)
    except Exception as e:
        print("resize failed", e)

    # Search
    try:
        inp = page.locator("c-search-bar-datatable input").first
        inp.fill("zzzz-no-match"); page.wait_for_timeout(2000); shot(page, "07-search-nomatch")
        inp.fill(""); page.wait_for_timeout(2000)
    except Exception as e:
        print("search failed", e)

    # Reload: does the width survive?
    page.reload(wait_until="domcontentloaded"); page.wait_for_timeout(15000)
    widths = page.evaluate("""() => { const t = Array.from(document.querySelectorAll('table[role=treegrid]')).find(t=>t.offsetParent!==null);
      return t ? Array.from(t.querySelectorAll('thead th')).slice(0,3).map(h=>[h.innerText.trim(), Math.round(h.getBoundingClientRect().width)]) : null; }""")
    print("widths after reload", widths)
    shot(page, "08-after-reload")
    b.close()
