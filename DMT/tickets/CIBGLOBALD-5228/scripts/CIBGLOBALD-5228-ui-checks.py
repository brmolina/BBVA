"""CIBGLOBALD-5228 - browser checks of the Bulk Import result screen (DMT_TCM_DEV only: Process creates records).

usage: python CIBGLOBALD-5228-ui-checks.py <lines.csv> <rlt.csv> <lpi.csv> <shots dir>
Prints PASS / FAIL per check. Uses the x1 copy of Diego's load (Q5228 lines), which must not exist in DEV before the run.
"""
import json, os, re, subprocess, sys, time
sys.stdout.reconfigure(errors='backslashreplace')
from urllib.parse import urlparse
from playwright.sync_api import sync_playwright

LINES, RLT, LPI, SHOTS = sys.argv[1:5]
os.makedirs(SHOTS, exist_ok=True)
CHROME = os.path.expandvars(r'%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe')
url = json.loads(subprocess.run('sf org open --url-only --target-org DMT_TCM_DEV --json', shell=True, capture_output=True, text=True).stdout)['result']['url']
u = urlparse(url)
APP = f'{u.scheme}://{u.netloc}'.replace('my.salesforce.com', 'lightning.force.com')
MIXED = 'Q5228LIN09827467ES'   # Risk Line Terms 0-1095 (valid), 1095-1826, 1826-2922, 2922-3650 (invalid days)
DUPE = 'Q5228LIN12762581ES'    # twice in the Lines file (rows 95, 97), one Risk Line Term
results = []


def file_date(text):
    text = (text or '').strip()
    m = re.match(r'^(\d{1,2})/(\d{1,2})/(\d{4})$', text) or None
    if m:
        return (int(m.group(3)), int(m.group(2)), int(m.group(1)))
    m = re.match(r'^(\d{4})-(\d{2})-(\d{2})', text)
    return tuple(map(int, m.groups())) if m else None


# lines of the file whose End_Date__c is before Start_Date__c, both storable dates (validation rule Dates_In_Line)
import csv as _csv
BAD_DATES = []
for _r in _csv.DictReader(open(LINES, encoding='utf-8-sig')):
    _s, _e = file_date(_r.get('Start_Date__c')), file_date(_r.get('End_Date__c'))
    if _s and _e and _s[0] <= 4000 and _e[0] <= 4000 and _e < _s:
        BAD_DATES.append(_r['Line_Id__c'])
print(f'lines with end before start: {BAD_DATES}', flush=True)


def check(name, ok, detail=''):
    results.append(ok)
    print(('PASS ' if ok else 'FAIL ') + name + (f' | {detail}' if detail else ''), flush=True)


def pills(comp, zone):
    out = {}
    for t in comp.locator(f'button.status-pill[data-zone="{zone}"]').all_inner_texts():
        m = re.match(r'(\d+) (.+)', t.strip())
        if m:
            out[m.group(2)] = int(m.group(1))
    return out


def table_rows(comp, zone):
    return [r.replace('\n', ' | ') for r in comp.locator(f'lightning-datatable[data-zone="{zone}"] tbody tr').all_inner_texts()]


def search(comp, zone, text):
    box = comp.locator(f'lightning-input[data-zone="{zone}"] input')
    box.fill(text)
    time.sleep(1.5)


def toasts(page):
    return [x.replace('\n', ' ')[:200] for x in page.locator('.forceToastMessage').all_inner_texts()]


def close_toasts(page):
    for x in page.locator('.forceToastMessage button[title="Close"]').all():
        try:
            x.click()
        except Exception:
            pass


def row_action(comp, zone, label):
    comp.locator(f'lightning-datatable[data-zone="{zone}"] tbody tr').first.locator('button').last.click()
    time.sleep(0.8)
    comp.page.get_by_role('menuitem', name=label).click()
    time.sleep(1.5)


def wait_for(fn, limit=180):
    t0 = time.time()
    while time.time() - t0 < limit:
        if fn():
            return True
        time.sleep(1)
    return False


with sync_playwright() as p:
    b = p.chromium.launch(headless=True, executable_path=CHROME)
    ctx = b.new_context(viewport={'width': 1600, 'height': 1000})
    page = ctx.new_page()
    page.set_default_timeout(120000)
    page.on('console', lambda m: print('   console error ' + m.text[:200]) if m.type == 'error' and 'Content Security' not in m.text else None)
    page.goto(url)
    page.goto(APP + '/lightning/n/Configuration')
    page.get_by_role('tab', name='Bulk Import').click()
    comp = page.locator('c-dmt_bulk_import')
    comp.wait_for(state='visible', timeout=90000)
    time.sleep(4)
    comp.locator('lightning-combobox').first.click()
    time.sleep(1)
    page.get_by_role('option', name='Line Treasury').click()
    time.sleep(1)

    # 1. Lines file: every line New (none in DEV), duplicates refused with their reason
    comp.locator('input[data-section="lines"]').set_input_files(LINES)
    wait_for(lambda: comp.locator('button.status-pill[data-zone="lines"]').count() > 0)
    time.sleep(3)
    lp = pills(comp, 'lines')
    check('lines: no line exists (no Will Update / No Changes)', lp.get('Will Update', 0) == 0 and lp.get('No Changes', 0) == 0, str(lp))
    search(comp, 'lines', DUPE)
    rows = table_rows(comp, 'lines')
    check('search finds the 2 rows of a duplicate Line ID, Will Not Be Created with the reason',
          len(rows) == 2 and all('Will Not Be Created' in r and 'more than once in the Lines file' in r for r in rows), str(rows)[:300])
    search(comp, 'lines', '')
    close_toasts(page)

    # 1b. warnings: the With warnings pill shows only the rows saved with a warning (orange), a second click shows all again
    lp = pills(comp, 'lines')
    warn_pill = comp.locator('button.status-pill[data-zone="lines"][data-label="With warnings"]')
    shown_all = [l for l in comp.inner_text().split('\n') if l.startswith('Showing ')][:1]
    check('With warnings pill counts rows (inactive owners, names over 50)', lp.get('With warnings', 0) > 0, str(lp))
    warn_pill.click()
    time.sleep(1.5)
    rows = table_rows(comp, 'lines')
    check('With warnings selected (blue ring) shows only warned rows',
          'status-pill_selected' in (warn_pill.get_attribute('class') or '') and len(rows) > 0
          and all(('Owner' in r or 'Name cut' in r or 'Draft' in r) for r in rows), str(rows[:2])[:400])
    check('warned rows have the orange cell (slds-theme_warning)',
          comp.locator('lightning-datatable[data-zone="lines"] .slds-theme_warning').count() > 0)
    page.screenshot(path=f'{SHOTS}/ui-0-warnings.jpg', full_page=True, type='jpeg', quality=50)
    warn_pill.click()
    time.sleep(1.5)
    check('a second click on With warnings clears the filter',
          'status-pill_selected' not in (warn_pill.get_attribute('class') or '')
          and any(f'of {sum(v for k, v in lp.items() if k != "With warnings")} rows' in l for l in comp.inner_text().split('\n')), str(shown_all))
    # the lines whose End_Date__c is before Start_Date__c (validation rule Dates_In_Line) are refused before Process
    for line_id in BAD_DATES[:2]:
        search(comp, 'lines', line_id)
        rows = table_rows(comp, 'lines')
        check(f'{line_id}: end before start is Will Not Be Created before Process',
              len(rows) == 1 and 'Will Not Be Created' in rows[0] and 'is before Start_Date__c' in rows[0], str(rows)[:300])
    search(comp, 'lines', '')

    # 2. products files
    comp.locator('input[data-zone="rlt"]').set_input_files(RLT)
    time.sleep(6)
    comp.locator('input[data-zone="lpi"]').set_input_files(LPI)
    time.sleep(6)
    search(comp, 'rlt', MIXED)
    rows = table_rows(comp, 'rlt')
    own = [r for r in rows if 'invalid value' in r]
    line_reason = [r for r in rows if f'Line {MIXED} will not be saved' in r]
    check('rlt: each invalid term row has its own reason, the valid one the line reason',
          len(rows) == 4 and len(own) == 3 and len(line_reason) == 1 and all('Will Not Be Created' in r for r in rows), str(rows)[:400])
    search(comp, 'rlt', '')
    search(comp, 'rlt', DUPE)
    rows = table_rows(comp, 'rlt')
    check('rlt: product row of a duplicate line is Will Not Be Created with its reason',
          len(rows) == 1 and 'more than once in the Lines file' in rows[0], str(rows)[:300])
    search(comp, 'rlt', '')
    search(comp, 'rlt', '1826')  # a term in days (DMT_Init_Term__c / DMT_End_Term__c columns)
    rows = table_rows(comp, 'rlt')
    check('rlt: search 1826 finds the terms with that day count (any column)', len(rows) > 0 and all('1826' in r for r in rows), str(rows[:2])[:300])
    search(comp, 'rlt', '')
    page.screenshot(path=f'{SHOTS}/ui-1-preview.jpg', full_page=True, type='jpeg', quality=50)

    # 3. remove a New line and Undo: the line and its product rows come back
    before_l, before_r = pills(comp, 'lines'), pills(comp, 'rlt')
    comp.locator('button.status-pill[data-zone="lines"][data-label="New"]').click()
    time.sleep(1.5)
    first = table_rows(comp, 'lines')[0]
    row_action(comp, 'lines', 'Remove row')
    after_l, after_r = pills(comp, 'lines'), pills(comp, 'rlt')
    check('remove row: New count -1', after_l.get('New', 0) == before_l.get('New', 0) - 1, f'{before_l.get("New")} -> {after_l.get("New")} ({first[:60]})')
    check('remove row: its Risk Line Terms leave the table', sum(after_r.values()) < sum(before_r.values()), f'{before_r} -> {after_r}')
    page.locator('.undo-bar').get_by_role('button', name='Undo').click()
    time.sleep(2)
    check('Undo puts the line and its terms back', pills(comp, 'lines') == before_l and pills(comp, 'rlt') == before_r, f'{pills(comp, "lines")} {pills(comp, "rlt")}')
    # the New pill stays selected through Process: after it the table must not be empty (New no longer exists)

    # 4. Process
    preview_l = pills(comp, 'lines')
    comp.get_by_role('button', name='Process', exact=True).click()
    seen_toasts = set()

    def ended():
        seen_toasts.update(toasts(page))  # the green toast closes by itself: collected while waiting
        return 'lines processed. Click Start Over' in comp.inner_text()
    done = wait_for(ended, limit=1800)
    for _ in range(5):
        seen_toasts.update(toasts(page))
        time.sleep(1)
    check('end of the import: green Import finished toast', any(t.startswith('Import finished') or 'Import finished' in t for t in seen_toasts), str(seen_toasts)[:300])
    time.sleep(10)
    close_toasts(page)
    post_l = pills(comp, 'lines')
    check('Process ends with the after-Process words', done and 'Created' in post_l and 'New' not in post_l, str(post_l))
    check('lines after Process add up to the lines before', sum(post_l.values()) == sum(preview_l.values()), f'{preview_l} -> {post_l}')
    check('every predicted not-saved line is Not Created',
          post_l.get('Not Created', 0) >= preview_l.get('Will Not Be Created', 0), f'{preview_l.get("Will Not Be Created")} -> {post_l.get("Not Created")}')
    check('a pill selected before Process does not empty the table after it', len(table_rows(comp, 'lines')) > 0,
          [l for l in comp.inner_text().split('\n') if l.startswith('Showing ')][:1])
    page.screenshot(path=f'{SHOTS}/ui-2-processed.jpg', full_page=True, type='jpeg', quality=50)
    # the load rejected the end-before-start lines itself (message names the rule), and tried every line
    for line_id in BAD_DATES[:2]:
        search(comp, 'lines', line_id)
        rows = table_rows(comp, 'lines')
        check(f'{line_id}: Not Created by the load with the rule named (not a failed group)',
              len(rows) == 1 and 'Not Created' in rows[0] and 'Dates_In_Line' in rows[0], str(rows)[:300])
    search(comp, 'lines', '')
    with page.expect_download() as dl:
        comp.get_by_role('button', name=re.compile(r'^Download (errors|warnings)')).click()
    csv_text = open(dl.value.path(), encoding='utf-8').read()
    first_line = csv_text.split('\n')[0]
    check('download has the Type column with Error and Warning rows',
          '"Type"' in first_line and '"Error"' in csv_text and '"Warning"' in csv_text, first_line)
    check('no line of the load is "Not tried" (no group failed)', 'Not tried' not in csv_text)
    open(f'{SHOTS}/DMT_TCM_DEV-ui-checks-errors-and-warnings.csv', 'w', encoding='utf-8').write(csv_text)

    # 5. nothing loads after Process: Browse disabled, drop and paste refused with a toast
    browse = comp.get_by_role('button', name='Browse')
    check('Browse buttons disabled after Process', all(browse.nth(i).is_disabled() for i in range(browse.count())), f'{browse.count()} buttons')
    dt = page.evaluate_handle('() => { const dt = new DataTransfer(); dt.items.add(new File(["Line_Id__c\\nX1"], "x.csv", { type: "text/csv" })); return dt; }')
    comp.locator('.drop-zone').first.dispatch_event('drop', {'dataTransfer': dt})
    time.sleep(2)
    t = toasts(page)
    check('a dropped file after Process is refused with the Start Over toast', any('Start Over' in x for x in t), str(t)[:300])
    close_toasts(page)
    page.evaluate('() => { const dt = new DataTransfer(); dt.setData("text", "Line_Id__c,Name__c\\nX1,a"); document.dispatchEvent(new ClipboardEvent("paste", { clipboardData: dt })); }')
    time.sleep(2)
    t = toasts(page)
    check('a paste after Process is refused with the Start Over toast', any('Start Over' in x for x in t), str(t)[:300])
    close_toasts(page)

    # 6. Open link of a created line opens the line
    comp.locator('button.status-pill[data-zone="lines"][data-label="Created"]').click()
    time.sleep(1.5)
    link = comp.locator('lightning-datatable[data-zone="lines"] tbody tr').first.get_by_role('link', name='Open')
    href = link.get_attribute('href') if link.count() else ''
    check('Created line has an Open link to its record', bool(re.search(r'/lightning/r/[a-zA-Z0-9]{15,18}/view$', href or '')), href)
    if link.count():
        with ctx.expect_page() as pop:
            link.click()
        newp = pop.value
        newp.wait_for_load_state()
        time.sleep(5)
        check('Open opens the line in a new tab', newp.url != page.url, newp.url[:120])
        newp.close()
    comp.locator('button.status-pill[data-zone="lines"][data-label="Created"]').click()
    time.sleep(1)

    # 7. Start Over, load again: created lines exist (Open link before Process), a Kept term removed one by one and Restored
    comp.get_by_role('button', name='Start Over').click()
    time.sleep(3)
    check('Start Over empties the screen', comp.locator('button.status-pill').count() == 0 and 'Drop Lines XLSX or CSV here' in comp.inner_text())
    comp.locator('input[data-section="lines"]').set_input_files(LINES)
    wait_for(lambda: comp.locator('button.status-pill[data-zone="lines"]').count() > 0)
    time.sleep(5)
    lp = pills(comp, 'lines')
    check('reloaded: no false Will Update (Name cut to 50, inactive owners keep the owner)', lp.get('Will Update', 0) == 0, str(lp))
    warn_pill = comp.locator('button.status-pill[data-zone="lines"][data-label="With warnings"]')
    warn_pill.click()
    time.sleep(1.5)
    rows = table_rows(comp, 'lines')
    check('reloaded: lines with an inactive owner in the file warn that they keep their owner',
          any('Owner kept' in r for r in rows), str(rows[:2])[:400])
    page.screenshot(path=f'{SHOTS}/ui-3b-owner-kept.jpg', full_page=True, type='jpeg', quality=50)
    warn_pill.click()
    time.sleep(1)
    check('reloaded: the created lines show No Changes (with an Open link)', lp.get('No Changes', 0) > 0
          and comp.locator('lightning-datatable[data-zone="lines"]').get_by_role('link', name='Open').count() > 0, str(lp))
    rp = pills(comp, 'rlt')
    check('reloaded without products files: their terms are Kept', rp.get('Kept', 0) > 0 and rp.get('New', 0) == 0, str(rp))
    row_action(comp, 'rlt', 'Remove row')
    rp2 = pills(comp, 'rlt')
    check('a Kept term removed one by one is Will Be Deleted', rp2.get('Will Be Deleted', 0) == 1, str(rp2))
    comp.locator('button.status-pill[data-zone="rlt"][data-label="Will Be Deleted"]').click()
    time.sleep(1.5)
    row_action(comp, 'rlt', 'Restore')
    check('Restore puts it back to Kept', pills(comp, 'rlt') == rp, str(pills(comp, 'rlt')))
    page.screenshot(path=f'{SHOTS}/ui-3-reloaded.jpg', full_page=True, type='jpeg', quality=50)

    # 8. Other Products line type (preview only): no Line Product Items section
    comp.get_by_role('button', name='Start Over').click()
    time.sleep(3)
    comp.locator('lightning-combobox').first.click()
    time.sleep(1)
    page.get_by_role('option', name='Line (Other Products)').click()
    time.sleep(1)
    comp.locator('input[data-section="lines"]').set_input_files(LINES)
    wait_for(lambda: comp.locator('button.status-pill[data-zone="lines"]').count() > 0)
    time.sleep(4)
    check('Other Products: Lines pills shown, no Line Product Items table',
          comp.locator('button.status-pill[data-zone="lines"]').count() > 0 and 'Line Product Items' not in comp.inner_text(), str(pills(comp, 'lines')))
    # 8b. the search box finds a text in any column (owner here); a column header sorts the whole table, again = reversed
    #     (here because nothing after it in this load expects the default order)
    owner = next(r['DMT_ID_User__c'].strip() for r in _csv.DictReader(open(LINES, encoding='utf-8-sig')) if (r.get('DMT_ID_User__c') or '').strip())
    owner_rows = sum(1 for r in _csv.DictReader(open(LINES, encoding='utf-8-sig')) if (r.get('DMT_ID_User__c') or '').strip().upper() == owner.upper())
    search(comp, 'lines', owner)
    label = next((l for l in comp.inner_text().split('\n') if l.startswith('Showing ')), '')
    m = re.search(r'(?:of|all) (\d+) rows', label)
    shown = int(m.group(1)) if m else 0
    rows = table_rows(comp, 'lines')
    check(f'search by owner {owner} (DMT_ID_User__c column) finds its lines', shown >= owner_rows > 0
          and all(owner.upper() in r.upper() for r in rows), f'{label} | file rows {owner_rows}')
    search(comp, 'lines', '')
    all_rows = sum(v for k, v in pills(comp, 'lines').items() if k != 'With warnings')

    def column_values(zone, column):
        return [t.strip() for t in comp.locator(f'lightning-datatable[data-zone="{zone}"] tbody tr [data-label="{column}"]').all_inner_texts()]

    def sort_by(zone, column):
        # on the label (left of the header): its right part is the column menu button
        comp.locator(f'lightning-datatable[data-zone="{zone}"] th[aria-label="{column}"] .slds-th__action').click(position={'x': 8, 'y': 10})
        time.sleep(1.5)

    sort_by('lines', 'Row')
    up = [int(v) for v in column_values('lines', 'Row') if v.isdigit()]
    check('Row header: rows sorted ascending, every row still in the table', len(up) > 50 and up == sorted(up)
          and any(f'of {all_rows} rows' in l for l in comp.inner_text().split('\n')), str(up[:8]))
    sort_by('lines', 'Row')
    down = [int(v) for v in column_values('lines', 'Row') if v.isdigit()]
    check('Row header clicked again: descending, from the last row of the file', len(down) > 50 and down == sorted(down, reverse=True)
          and down[0] == max(up + down), str(down[:8]))
    sort_by('lines', 'Line_Id__c')
    ids = column_values('lines', 'Line_Id__c')
    file_ids = [r['Line_Id__c'].strip() for r in _csv.DictReader(open(LINES, encoding='utf-8-sig')) if r['Line_Id__c'].strip()]
    check('Line_Id__c header: the table starts at the lowest Line ID of the file', bool(ids) and ids[0].upper() == min(i.upper() for i in file_ids),
          f'{ids[:3]} min {min(i.upper() for i in file_ids)}')
    page.screenshot(path=f'{SHOTS}/ui-0b-sorted.jpg', full_page=True, type='jpeg', quality=50)
    comp.get_by_role('button', name='Start Over').click()
    time.sleep(2)

    # 9. two Lines files: a Line ID loaded and repeated in the second file stays loaded, not refused; a term refused because
    #    its line was not in the Lines table is loaded when a second Lines file brings the line
    import csv, tempfile
    src = list(csv.DictReader(open(LINES, encoding='utf-8-sig')))
    head = list(src[0].keys())
    rlt_src = list(csv.DictReader(open(RLT, encoding='utf-8-sig')))
    with_terms = {r['DMT_Line__r.Line_Id__c'] for r in rlt_src}
    good = [r for r in src if r['Line_Id__c'] != DUPE]
    a = good[0:4]
    b_line = next(r for r in good[4:] if r['Line_Id__c'] in with_terms)
    tmp = tempfile.mkdtemp()
    def write(name, rows):
        path = os.path.join(tmp, name)
        with open(path, 'w', newline='', encoding='utf-8') as f:
            w = csv.DictWriter(f, fieldnames=head)
            w.writeheader()
            w.writerows(rows)
        return path
    rlt_b = [r for r in rlt_src if r['DMT_Line__r.Line_Id__c'] == b_line['Line_Id__c']][:2]
    rlt_path = os.path.join(tmp, 'rlt.csv')
    with open(rlt_path, 'w', newline='', encoding='utf-8') as f:
        w = csv.DictWriter(f, fieldnames=list(rlt_src[0].keys()))
        w.writeheader()
        w.writerows(rlt_b)
    comp.locator('lightning-combobox').first.click()
    time.sleep(1)
    page.get_by_role('option', name='Line Treasury').click()
    time.sleep(1)
    comp.locator('input[data-section="lines"]').set_input_files(write('a.csv', a))
    wait_for(lambda: comp.locator('button.status-pill[data-zone="lines"]').count() > 0)
    time.sleep(4)
    comp.locator('input[data-zone="rlt"]').set_input_files(rlt_path)
    time.sleep(4)
    search(comp, 'rlt', b_line['Line_Id__c'])
    rows = table_rows(comp, 'rlt')
    check('term of a line not in the Lines table is refused with the reason', len(rows) == len(rlt_b) and all('not in the Lines table' in r for r in rows), str(rows)[:200])
    x = a[0]
    comp.locator('input[data-section="lines"]').set_input_files(write('b.csv', [x, dict(x), b_line]))
    time.sleep(8)
    close_toasts(page)
    search(comp, 'lines', x['Line_Id__c'])
    rows = table_rows(comp, 'lines')
    check('a loaded Line ID repeated in a second file stays loaded, no refused copies', len(rows) == 1 and 'more than once' not in rows[0], str(rows)[:200])
    search(comp, 'lines', '')
    rows = table_rows(comp, 'rlt')
    check('the refused term is loaded once the second file brings its line', len(rows) == len(rlt_b) and all('not in the Lines table' not in r for r in rows), str(rows)[:200])
    comp.get_by_role('button', name='Start Over').click()
    time.sleep(2)

    # 10. the cap: a Lines file over 2,000 lines (x3 copy, 2,112 rows) is not loaded, with the maximum in the message
    x3 = LINES.replace('-x1-', '-x3-')
    comp.locator('input[data-section="lines"]').set_input_files(x3)
    wait_for(lambda: 'The maximum is 2000 lines' in comp.inner_text(), limit=120)
    text = comp.inner_text()
    msg = next((l for l in text.split('\n') if 'The maximum is 2000 lines' in l), '')
    check('Lines file over the cap is refused with the maximum and its line count', bool(re.search(r'has \d{4} lines', msg))
          and comp.locator('button.status-pill[data-zone="lines"]').count() == 0, msg[:300])
    page.screenshot(path=f'{SHOTS}/ui-4-cap.jpg', full_page=True, type='jpeg', quality=50)

    print(f'\n{sum(results)} / {len(results)} checks passed')
    b.close()
