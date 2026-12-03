import json, os, subprocess, sys
from playwright.sync_api import sync_playwright
# CIBGLOBALD-5139 - Drag a column border: no sort, no spinner, blue divider on the border, width saved silently
OUT=sys.argv[1]; os.makedirs(OUT, exist_ok=True)
CHROME=os.path.expandvars(r"%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe")
r=subprocess.run("sf org open --url-only --target-org DMT_TCM_DEV --json",shell=True,capture_output=True,text=True)
url=json.loads(r.stdout[r.stdout.index("{"):])["result"]["url"]; base=url.split("/secur/")[0]
with sync_playwright() as p:
    b=p.chromium.launch(executable_path=CHROME,headless=True); page=b.new_context(viewport={"width":1600,"height":900}).new_page()
    page.goto(url,wait_until="domcontentloaded",timeout=120000); page.wait_for_timeout(8000)
    page.goto(base+"/lightning/app/06m58000000faEYAAY",wait_until="domcontentloaded"); page.wait_for_timeout(6000)
    page.goto(base+"/lightning/n/Case_Tasks",wait_until="domcontentloaded"); page.locator("table[role=treegrid]").first.wait_for(timeout=90000); page.wait_for_timeout(5000)
    t=page.locator("table[role=treegrid]:visible").first
    th=t.locator("thead th[data-field]").nth(1); print("column", th.get_attribute("data-field")); h=th.locator(".resize-handle")
    thb=th.bounding_box(); hb=h.bounding_box()
    print("th right edge", round(thb["x"]+thb["width"]), "handle", round(hb["x"]), "-", round(hb["x"]+hb["width"]))
    first_before=t.locator("tbody tr").first.inner_text()[:60]
    sorted_before=t.locator("th lightning-icon[icon-name='utility:arrowdown']").count()
    spinner_seen=[]
    h.hover(); page.wait_for_timeout(300)
    page.screenshot(path=os.path.join(OUT,"DMT_TCM_DEV-after-resize-divider-blue-on-hover-CIBGLOBALD-5139.png"),clip={"x":thb["x"]-250,"y":thb["y"]-10,"width":600,"height":120})
    page.mouse.down()
    for i in range(1,11):
        page.mouse.move(hb["x"]+hb["width"]/2+i*8,hb["y"]+hb["height"]/2); page.wait_for_timeout(30)
    page.mouse.move(hb["x"]+hb["width"]/2+80, hb["y"]+hb["height"]/2+3)  # release on the header, as a user does
    page.mouse.up()
    for _ in range(20):
        spinner_seen.append(page.locator("lightning-spinner:visible").count()); page.wait_for_timeout(100)
    page.wait_for_timeout(1500)
    print("width after", round(th.bounding_box()["width"]), "(was", round(thb["width"]), ")")
    print("sort icons before/after", sorted_before, t.locator("th lightning-icon[icon-name='utility:arrowdown']").count())
    print("first row unchanged", first_before==t.locator("tbody tr").first.inner_text()[:60])
    print("max spinners visible after release", max(spinner_seen))
    b.close()
