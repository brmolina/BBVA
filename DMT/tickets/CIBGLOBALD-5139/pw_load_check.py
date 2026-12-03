"""CIBGLOBALD-5139 - Loads Case Tasks, checks the grid renders and inspects the getStepsFromUser Aura response."""
import json, os, re, subprocess, sys
from playwright.sync_api import sync_playwright

OUT = sys.argv[1]
os.makedirs(OUT, exist_ok=True)
CHROME = os.path.expandvars(r"%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe")
r = subprocess.run("sf org open --url-only --target-org DMT_TCM_DEV --json", shell=True, capture_output=True, text=True)
url = json.loads(r.stdout[r.stdout.index("{"):])["result"]["url"]
base = url.split("/secur/")[0]
captured = []

def on_response(resp):
    if "/aura" in resp.url and "getStepsFromUser" in (resp.request.post_data or ""):
        try:
            captured.append(resp.text())
        except Exception as e:
            captured.append("ERR " + str(e))

with sync_playwright() as p:
    b = p.chromium.launch(executable_path=CHROME, headless=True)
    page = b.new_context(viewport={"width": 1600, "height": 900}).new_page()
    page.on("response", on_response)
    page.goto(url, wait_until="domcontentloaded", timeout=120000); page.wait_for_timeout(8000)
    page.goto(base + "/lightning/app/06m58000000faEYAAY", wait_until="domcontentloaded"); page.wait_for_timeout(6000)
    page.goto(base + "/lightning/n/Case_Tasks", wait_until="domcontentloaded")
    try:
        page.locator("table[role=treegrid]").first.wait_for(timeout=90000)
        print("grid rendered: yes")
    except Exception:
        print("grid rendered: NO")
    page.wait_for_timeout(4000)
    page.screenshot(path=os.path.join(OUT, "load.png"))
    print("aura responses with getStepsFromUser:", len(captured))
    for text in captured:
        try:
            data = json.loads(text)
            for action in data.get("actions", []):
                state = action.get("state")
                rv = action.get("returnValue")
                if isinstance(rv, dict) and "returnValue" in rv: rv = rv["returnValue"]
                print("returnValue type:", type(rv).__name__, (list(rv.keys())[:8] if isinstance(rv, dict) else len(rv) if isinstance(rv, list) else rv))
                print("action state:", state, "error:", str(action.get("error"))[:300])
                if isinstance(rv, list):
                    flat = []
                    def walk(nodes):
                        for n in nodes:
                            flat.append(n); walk(n.get("subitems") or [])
                    walk(rv)
                    steps = [n for n in flat if n.get("taskId")]
                    with_extra = [n for n in steps if n.get("extraValues")]
                    print("steps:", len(steps), "with extraValues:", len(with_extra), "with startDateValue:", len([n for n in steps if n.get("startDateValue")]))
                    if with_extra:
                        print("sample extraValues:", json.dumps(with_extra[0]["extraValues"])[:300])
                        print("sample dates:", with_extra[0].get("startDate"), "|", with_extra[0].get("startDateValue"))
                    keys = {}
                    for n in with_extra:
                        for k in n["extraValues"]:
                            keys[k] = keys.get(k, 0) + 1
                    print("extraValues keys:", keys)
        except Exception as e:
            print("parse error", e, text[:300])
    b.close()
