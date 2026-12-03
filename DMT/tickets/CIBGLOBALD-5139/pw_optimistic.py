"""CIBGLOBALD-5139 - Save and Restore change the screen at once; the record is written/deleted in the background; no success toast."""
import json, os, subprocess, sys, time
from playwright.sync_api import sync_playwright
CHROME=os.path.expandvars(r"%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe")
r=subprocess.run("sf org open --url-only --target-org DMT_TCM_DEV --json",shell=True,capture_output=True,text=True)
url=json.loads(r.stdout[r.stdout.index("{"):])["result"]["url"]; base=url.split("/secur/")[0]

def headers(t):
    return [h.strip() for h in t.locator("thead th[data-field]").all_inner_texts()]

with sync_playwright() as p:
    b=p.chromium.launch(executable_path=CHROME,headless=True); page=b.new_context(viewport={"width":1600,"height":900}).new_page()
    calls=[]
    page.on("request", lambda req: calls.append((time.time(), "req", req.url)) if "aura" in req.url and ("resetCaseTasks" in (req.post_data or "") or "saveCaseTasks" in (req.post_data or "")) else None)
    page.on("response", lambda res: calls.append((time.time(), "res", res.url)) if "aura" in res.url and ("resetCaseTasks" in (res.request.post_data or "") or "saveCaseTasks" in (res.request.post_data or "")) else None)
    page.goto(url,wait_until="domcontentloaded",timeout=120000); page.wait_for_timeout(8000)
    page.goto(base+"/lightning/app/06m58000000faEYAAY",wait_until="domcontentloaded"); page.wait_for_timeout(6000)
    page.goto(base+"/lightning/n/Case_Tasks",wait_until="domcontentloaded"); page.locator("table[role=treegrid]").first.wait_for(timeout=90000); page.wait_for_timeout(5000)
    t=page.locator("table[role=treegrid]:visible").first
    print("start headers", len(headers(t)))
    # Restore default view
    page.locator("button[title^='Table settings']").first.click(); page.wait_for_timeout(3000)
    page.locator("lightning-modal-footer").get_by_role("button", name="Restore default view").click(); page.wait_for_timeout(600)
    page.get_by_role("button", name="Yes, restore").click(); t0=time.time()
    page.wait_for_timeout(300)
    print("headers 0.3s after Yes:", len(headers(t)), "| widths of TASK STATUS:", round(t.locator("thead th[data-field]").nth(1).bounding_box()["width"]))
    reset_req=[c for c in calls if c[1]=="req"]; reset_res=[c for c in calls if c[1]=="res"]
    page.wait_for_timeout(3000)
    reset_res=[c for c in calls if c[1]=="res"]
    print("reset server call answered", round(reset_res[-1][0]-t0,2) if reset_res else None, "s after click")
    print("toasts visible:", page.locator("div.forceToastMessage, .toastMessage").count())
    # Save: hide the 2nd column
    calls.clear()
    page.locator("button[title^='Table settings']").first.click(); page.wait_for_timeout(3000)
    modal=page.locator("lightning-modal-body")
    modal.locator("lightning-dual-listbox li", has_text="RESULT").first.click()
    modal.locator("lightning-dual-listbox button[title^='Move selection to Hidden']").click(); page.wait_for_timeout(300)
    page.locator("lightning-modal-footer").get_by_role("button", name="Save").click(); t0=time.time()
    page.wait_for_timeout(300)
    print("headers 0.3s after Save:", len(headers(t)))
    page.wait_for_timeout(3000)
    res=[c for c in calls if c[1]=="res"]
    print("save server call answered", round(res[-1][0]-t0,2) if res else None, "s after click")
    print("toasts visible:", page.locator("div.forceToastMessage, .toastMessage").count())
    b.close()
