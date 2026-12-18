import json, subprocess, sys, time
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright
import os
CHROME = os.path.expandvars(r'%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe')
LINES, RLT, OUT = sys.argv[1:4]
url = json.loads(subprocess.run('sf org open --url-only --target-org DMT_TCM_DEV --json', shell=True, capture_output=True, text=True).stdout)['result']['url']
u = urlparse(url); APP = f'{u.scheme}://{u.netloc}'.replace('my.salesforce.com', 'lightning.force.com')
def free(page, t0):
    page.wait_for_function('() => true', timeout=600000); return round(time.time() - t0, 1)
with sync_playwright() as p:
    b = p.chromium.launch(headless=True, executable_path=CHROME)
    page = b.new_page(viewport={'width': 1600, 'height': 1000}); page.set_default_timeout(120000)
    page.goto(url); page.goto(APP + '/lightning/n/Configuration')
    page.get_by_role('tab', name='Bulk Import').click()
    comp = page.locator('c-dmt_bulk_import'); comp.wait_for(state='visible', timeout=90000); time.sleep(4)
    comp.locator('lightning-combobox').first.click(); time.sleep(1); page.get_by_role('option', name='Line Treasury').click(); time.sleep(1)
    t0 = time.time(); comp.locator('input[data-section="lines"]').set_input_files(LINES)
    comp.locator('button.status-pill[data-zone="lines"]').first.wait_for(timeout=120000); print('lines shown', free(page, t0))
    time.sleep(3)
    t0 = time.time(); comp.locator('input[data-zone="rlt"]').set_input_files(RLT); time.sleep(0.3); print('rlt free', free(page, t0))
    time.sleep(3)
    for zone in ('lines', 'rlt'):
        sc = comp.locator(f'lightning-datatable[data-zone="{zone}"] .slds-scrollable_y').first
        for _ in range(2):
            t0 = time.time(); sc.evaluate('el => { el.scrollTop = el.scrollHeight; el.dispatchEvent(new Event("scroll")); }')
            time.sleep(0.2); print(zone, 'scroll page free', free(page, t0))
            time.sleep(1.5)
    comp.locator('button.status-pill[data-zone="lines"][data-label="Will Not Be Created"]').click(); time.sleep(2)
    t = comp.locator('lightning-datatable[data-zone="lines"]'); t.scroll_into_view_if_needed()
    t.screenshot(path=OUT, type='jpeg', quality=60)
    print([l for l in comp.inner_text().split('\n') if l.startswith('Showing ')][:1])
    b.close()
