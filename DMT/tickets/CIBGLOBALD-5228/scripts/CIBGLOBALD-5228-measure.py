"""CIBGLOBALD-5228 - time the Bulk Import screen with a real-size load (preview, optional Process).

usage: python CIBGLOBALD-5228-measure.py <ORG> <label> <lines.csv> <rlt.csv> <lpi.csv> [--process]
Each step: time until the page answers again (main thread free) and the screen shows the expected state.
--process also clicks Process and follows the load to the end (creates records: only in DMT_TCM_DEV).
"""
import json, os, re, subprocess, sys, time
sys.stdout.reconfigure(errors='backslashreplace')
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright

ORG, LABEL, LINES, RLT, LPI = sys.argv[1:6]
PROCESS = '--process' in sys.argv
HERE = os.path.dirname(os.path.abspath(__file__))
SHOTS = os.path.join(HERE, '..', 'measure-shots')
os.makedirs(SHOTS, exist_ok=True)
CHROME = os.path.expandvars(r'%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe')
sf = lambda c: subprocess.run(c, shell=True, capture_output=True, text=True).stdout
login_url = json.loads(sf(f'sf org open --url-only --target-org {ORG} --json'))['result']['url']
u = urlparse(login_url)
APP = f'{u.scheme}://{u.netloc}'.replace('my.salesforce.com', 'lightning.force.com')


def log(msg):
    print(f'[{time.strftime("%H:%M:%S")}] {msg}', flush=True)


def wait_free(page, t0, limit=1800):
    """seconds until a script runs on the page again (the LWC work blocks the main thread)."""
    while time.time() - t0 < limit:
        try:
            page.wait_for_function('() => true', timeout=10000)
            return time.time() - t0
        except Exception as e:
            if 'Timeout' not in type(e).__name__:
                log('   wait_free: ' + type(e).__name__ + ' ' + str(e)[:200])
    return None


def wait_text(comp, pattern, t0, limit=1800):
    seen = 0
    while time.time() - t0 < limit:
        try:
            text = comp.inner_text(timeout=60000)
            if re.search(pattern, text):
                return time.time() - t0
            if time.time() - t0 > seen:
                seen += 30
                log('   waiting, screen: ' + ' / '.join(l for l in text.split('\n')[:12] if l.strip())[:300])
        except Exception as e:
            log('   wait_text: ' + type(e).__name__ + ' ' + str(e)[:200])
        time.sleep(1)
    return None


def summary(comp, page):
    t = comp.inner_text()
    btn = comp.get_by_role('button', name='Process', exact=True)
    log('   Process: ' + (('enabled' if btn.is_enabled() else 'disabled') if btn.count() else 'NOT PRESENT'))
    # pills per table, in screen order (Lines, Risk Line Terms, Line Product Items)
    pills = comp.locator('button.status-pill').all_inner_texts()
    log('   pills: ' + str([x.strip() for x in pills]))
    log('   messages: ' + str([l[:160] for l in t.split('\n') if re.search(r'Maximum|maximum|limit|rows\. Drop|processed\. Click|Showing', l)][:8]))
    log('   Download errors button: ' + str(comp.get_by_role('button', name='Download errors').count()))
    log('   toasts: ' + str([x.replace('\n', ' ')[:300] for x in page.locator('.forceToastMessage').all_inner_texts()]))


def close_toasts(page):
    for x in page.locator('.forceToastMessage button[title="Close"]').all():
        try:
            x.click()
        except Exception:
            pass


with sync_playwright() as p:
    b = p.chromium.launch(headless=True, executable_path=CHROME)
    page = b.new_page(viewport={'width': 1600, 'height': 1000})
    page.set_default_timeout(120000)
    page.on('console', lambda m: log('   console error ' + m.text[:300]) if m.type == 'error' and 'Content Security' not in m.text else None)
    log('login')
    page.goto(login_url, timeout=120000)
    page.goto(APP + '/lightning/n/Configuration', timeout=120000)
    page.get_by_role('tab', name='Bulk Import').click()
    comp = page.locator('c-dmt_bulk_import')
    comp.wait_for(state='visible', timeout=90000)
    log('component visible')
    time.sleep(4)
    comp.locator('lightning-combobox').first.click()
    time.sleep(1)
    page.get_by_role('option', name='Line Treasury').click()
    time.sleep(1)
    log('line type picked, loading the Lines file')

    t0 = time.time()
    comp.locator('input[data-section="lines"]').set_input_files(LINES)
    shown = wait_text(comp, r'\d+ New|\d+ Will Update|\d+ No Changes|required|Maximum', t0)
    free = wait_free(page, t0)
    log(f'LINES: table shown {shown and round(shown, 1)} s, page free {free and round(free, 1)} s')
    time.sleep(3)
    summary(comp, page)
    page.screenshot(path=f'{SHOTS}/{ORG}-{LABEL}-1-lines.jpg', full_page=True, type='jpeg', quality=50)
    close_toasts(page)

    for zone, path, n in (('rlt', RLT, 2), ('lpi', LPI, 3)):
        t0 = time.time()
        comp.locator(f'input[data-zone="{zone}"]').set_input_files(path)
        time.sleep(0.5)
        free = wait_free(page, t0)
        log(f'{zone.upper()}: page free {free and round(free, 1)} s')
        time.sleep(3)
        free2 = wait_free(page, time.time())
        log(f'{zone.upper()}: second probe {free2 and round(free2, 1)} s')
        summary(comp, page)
        page.screenshot(path=f'{SHOTS}/{ORG}-{LABEL}-{n}-{zone}.jpg', full_page=True, type='jpeg', quality=50)
        close_toasts(page)

    # a products table scrolled to its bottom draws the next rows (infinite loading)
    for zone in ('lines', 'rlt', 'lpi'):
        table = comp.locator(f'lightning-datatable[data-zone="{zone}"]')
        if not table.count():
            continue
        for _ in range(2):
            t0 = time.time()
            table.locator('.slds-scrollable_y').first.evaluate('el => { el.scrollTop = el.scrollHeight; el.dispatchEvent(new Event("scroll")); }')
            time.sleep(1.5)
            free = wait_free(page, t0)
            label = [l for l in comp.inner_text().split('\n') if l.startswith('Showing ')]
            log(f'{zone.upper()} scrolled to the bottom: page free {free and round(free, 1)} s, labels {label}')

    # a click on a row action and a scroll: the screen must answer
    t0 = time.time()
    page.mouse.wheel(0, 3000)
    free = wait_free(page, t0)
    log(f'SCROLL: page free {free and round(free, 1)} s')

    if PROCESS:
        btn = comp.get_by_role('button', name='Process', exact=True)
        t0 = time.time()
        btn.click()
        free = wait_free(page, t0)
        log(f'PROCESS click: page free {free and round(free, 1)} s')
        # a refused Process (load too large, server error) shows only a toast
        time.sleep(8)
        shown = [x.replace('\n', ' ')[:400] for x in page.locator('.forceToastMessage').all_inner_texts()]
        log(f'   toasts after Process: {shown}')
        if any('too large' in x or 'failed' in x.lower() for x in shown):
            b.close()
            sys.exit(1)
        done = wait_text(comp, r'lines processed\. Click Start Over', t0, limit=3600)
        log(f'PROCESS: end shown {done and round(done, 1)} s')
        time.sleep(15)
        summary(comp, page)
        page.screenshot(path=f'{SHOTS}/{ORG}-{LABEL}-4-processed.jpg', full_page=True, type='jpeg', quality=50)
        # a pill filters its table; the search box finds a Line ID
        for zone in ('lines', 'rlt'):
            pill = comp.locator(f'button.status-pill[data-zone="{zone}"][data-label="Not Created"]')
            if pill.count():
                pill.click()
                time.sleep(2)
                log(f'{zone.upper()} Not Created pill clicked: ' + str([l for l in comp.inner_text().split('\n') if l.startswith('Showing ')]))
        page.screenshot(path=f'{SHOTS}/{ORG}-{LABEL}-5-filtered.jpg', full_page=True, type='jpeg', quality=50)
        with page.expect_download() as d:
            comp.get_by_role('button', name='Download errors').click()
        d.value.save_as(f'{SHOTS}/{ORG}-{LABEL}-errors.csv')
        log('errors CSV saved')
    b.close()
