---
name: bbva-evidence-screenshot
description: Capture a BBVA Salesforce screenshot with Playwright (frontdoor login), crop it with context, name it ORG-before|after-what-it-proves-TICKET, store it in the ticket folder and upload it to Drive when it goes to Jira or a colleague. Use for every screenshot of a ticket.
---

# BBVA screenshot / evidence

## Capture (Playwright)

Work computer: use the Playwright MCP server configured by dna `attach.sh` (screenshots to `.qa-evidence/`), then
apply the crop, name and location rules below. Personal PC:

- Python: `D:\AI\brasileiros-crons\almeria\venv\Scripts\python.exe` (crop later with system `python -I` + PIL).
- Browser: `p.chromium.launch(executable_path=os.path.expandvars(r"%LOCALAPPDATA%\ms-playwright\chromium_headless_shell-1254\chrome-headless-shell-win64\chrome-headless-shell.exe"), headless=True)`,
  viewport 1600x1000.
- Login: URL from `sf org open --url-only --target-org <alias> --json` (result.url), wait for `**/lightning/**`, then
  go to `<base>/lightning/app/06m58000000faEYAAY` (Global Desktop) before the record, or the DMT tabs are missing.
- Wait for the element you need (`locator.wait_for(timeout=60000)`), not only fixed sleeps.
- Renderer HTML is in shadow DOM: use Playwright locators (they pierce), not `querySelectorAll` in evaluate.
- Formatted number fields: click, Control+A, type (fill does not stick).
- Raw captures stay in the scratchpad. Never change data in DMTPRE2 without the user's command.
- Example: Passport -> traffic light of a feature: `page.get_by_text('<feature name>', exact=True)`, its
  `ancestor::tr[1]`, then `c-dmt_traffic_light` in that row; modal = `section[role=dialog], .slds-modal`.

## Which org

- During development: DEV. DMTPRE2 only after the user says the ticket is deployed there. 'Before' of the old UI in
  DMTPRE2 may be taken silently (browse only) and kept in the ticket folder.
- Backend tickets: no screenshots, proof by SOQL. Absence of something: no screenshot, prove by query.

## Crop and content

One frame shows WHERE (record / section title), WHAT changed (label + value) and the RESULT. About 700-1100 px wide,
readable. Only the ticket's behaviour, no other warnings. Look at the cropped image before saving.

## Name (validated)

`<ORG>-before-<what the old behaviour shows>-<TICKET>.png` / `<ORG>-after-<with/removed what the implementation shows>-<TICKET>.png`
e.g. `DMT_TCM_DEV-after-with-expected-loss-amounts-in-capital-tables-bps-column-removed-CIBGLOBALD-5145.png`.
Run `python -I <repo>/.claude/skills/bbva-validate/bbva_validate.py evidence-name <name>`. One file per state: delete
superseded duplicates. DMTPRE2 captures replace DEV ones later.

## Where

1. `DMT/tickets/<TICKET>/<name>` always (never committed).
2. Google Drive ONLY when the image goes to Jira or to a colleague, in the same step, unasked: folder 'DMT Ticket
   Evidence' (id 1XKMZQNV9xW_1f0kYwRTdoMBnKf2iPJvR) > child folder named `<TICKET>` (create when missing; record its
   id in the ticket memory). Upload with create_file, base64Content as file reference
   `sha256:<hash>:<absolute path>`, contentMimeType image/png, disableConversionToGoogleType true. Rename in Drive too
   when renaming locally.
3. Give the Drive link in the chat. Never list evidence files inside the ticket note.
