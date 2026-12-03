import json, os, subprocess, sys
from playwright.sync_api import sync_playwright
OUT=sys.argv[1]; os.makedirs(OUT, exist_ok=True)
CHROME=os.path.expandvars(r"%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe")
r=subprocess.run("sf org open --url-only --target-org DMT_TCM_DEV --json",shell=True,capture_output=True,text=True)
url=json.loads(r.stdout[r.stdout.index("{"):])["result"]["url"]; base=url.split("/secur/")[0]
with sync_playwright() as p:
    b=p.chromium.launch(executable_path=CHROME,headless=True); page=b.new_context(viewport={"width":1600,"height":900}).new_page()
    page.goto(url,wait_until="domcontentloaded",timeout=120000); page.wait_for_timeout(8000)
    page.goto(base+"/lightning/app/06m58000000faEYAAY",wait_until="domcontentloaded"); page.wait_for_timeout(6000)
    page.goto(base+"/lightning/n/Case_Tasks",wait_until="domcontentloaded"); page.locator("table[role=treegrid]").first.wait_for(timeout=90000); page.wait_for_timeout(4000)
    t=page.locator("table[role=treegrid]:visible").first
    h=t.locator("th[data-field=status] .resize-handle")
    bb=h.bounding_box(); print("handle box",bb)
    th=t.locator("th[data-field=status]").bounding_box(); print("th box",th)
    # what element receives the pointer at the handle centre (deep)
    who=page.evaluate("""([x,y])=>{let e=document.elementFromPoint(x,y); const path=[]; while(e){path.push(e.tagName+'.'+(e.className&&e.className.baseVal===undefined?e.className:'')); if(e.shadowRoot){const i=e.shadowRoot.elementFromPoint(x,y); if(i&&i!==e){e=i;continue;}} break;} return path;}""",[bb["x"]+bb["width"]/2,bb["y"]+bb["height"]/2])
    print("element at handle:",who)
    # drag using the handle's own centre via locator hover
    h.hover(); page.mouse.down()
    for i in range(1,16): page.mouse.move(bb["x"]+bb["width"]/2+i*10,bb["y"]+bb["height"]/2); page.wait_for_timeout(30)
    page.mouse.up(); page.wait_for_timeout(800)
    print("after drag status width", round(t.locator("th[data-field=status]").bounding_box()["width"]), "class", t.get_attribute("class"))
    page.screenshot(path=os.path.join(OUT,"20-resize-status.png"))
    b.close()
