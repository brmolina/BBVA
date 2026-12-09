---
name: cibglobald-5145
description: "NBC/Opp Profitability - show Expected Loss as amount + currency, moved to the Capital section; renderer work; research done, questions to user"
metadata:
  node_type: memory
  type: project
  originSessionId: 6793dd95-aa42-4b26-aaea-b2c8a9cf85f9
  modified: 2026-12-01T14:38:46.348Z
---

**Ticket (2026-12-01):** feature/CIBGLOBALD-5145-dmt-nbc-mostrar-expected-loss-en-importes-y-trasladar-su-visualizacion-a-la... Services adds an Expected Loss amount attribute (+ currency) to the profitability service; show EL as amount with currency, move it to the Capital section (bottom of the modal), review columns to avoid duplicates, keep bps only if business confirms; same in the result views. Open in ticket: attribute name (Services), placement/columns (Fernando), views.

**Branch:** `5145` from main 93ae1861 (personal repo).

## Findings (DMT_TCM_DEV, 2026-12-01)
- User thinks it is view-only (renderer). Confirmed: profitability results are stored raw in `Passport__c.DMT_Passport_Save__c` (feature 'Profitability Engine', `profitability.results`); no Apex mapping per attribute for display, so a new attribute arrives in the JSON with no code change. `DMT_PassportProfitabilityProcessor.mapCommonProfitabilityFields` persists some fields to `DMT_Profitability_results__c` (no EL field there).
- EL today: column 'Expected Loss' (formatBps of `expectedLossPbs`) in the Summary table of `DMT_OppProfitabilityRenderer` (L72/L91) - used by the Passport Profitability modal (dmt_profitability_view, since 4713) and by view item 'Profitability' (CMDT Profitability_Opportunity) via DMT_ProfitabilityRenderer; and in `DMT_OppProfitabilitySummariesRenderer` (L141, formatBpsLikeModal) for view item 'Profitability Summaries'. Capital section = 'Regulatory Capital' + 'Economic Capital' tables in both renderers.
- Saved JSON ALREADY has `expectedLossReg` (amount, 97 result rows in 33 Passports) and `prospectedExpectedLoss`; no per-result currency key (renderers use the product currency `row.amountCurrency`). expectedLossReg = expectedLossPbs x Notional Drawn (not x EAD), see below.
- Jorge Florentin edited both Opp renderers in DEV today 09:23/09:29 UTC (retrieved; changes since our last copy include CoF labels, formatAmountWithCurrency, underlying currency conversion).
- Baseline: DMT/tickets/CIBGLOBALD-5145/CIBGLOBALD-5145-org-original/classes (both renderers + DMT_ProfitabilityRendererTest).
- dmt_opp_tab does not contain EL directly (other devs changed it: features_selected removed, DealType 2 hides tabs).

## Status
Questions asked to the user 2026-12-01 (attribute name, Regulatory vs Economic table, keep bps, Jorge overlap). Nothing edited.

## 2026-12-01 later (user answers)
- User: use the existing `expectedLossReg`; currency = the one already displayed (row.amountCurrency); table/position and keeping bps -> ask Diego (draft given in chat); views = modal + 'Profitability' + 'Profitability Summaries'; Jorge: just retrieve and add our edits.
- Verified: `expectedLossReg` displayed NOWHERE in the org (all Apex, all LWC sources, VF pages searched via Tooling). Comes raw from the service in the Passport JSON. Only expectedLossReg exists (no Eco variant). Matches expectedLossPbs x Notional Drawn (3 bps x 78.000.000 = 23.400, opp 006KE000002ooaGYAQ ESCD26OPP00003203ES).
- Jorge's 09:23 edit: DEV == DMTPRE2 for both renderers (released 11:40 by Cavir), nothing about EL -> not our ticket.
- Playwright script (Passport traffic light -> modal): scratchpad pw/modal.py (helper pw_common.py copied from 5134). Screenshot: DMT/tickets/CIBGLOBALD-5145/DMT_TCM_DEV-before-expected-loss-only-in-bps-in-summary-table-CIBGLOBALD-5145.png (never commit).
- Waiting on Diego's answer. Nothing edited.
- Diego (2026-12-01): placement -> ask Fernando Serrano; also ask him if a NEW attribute for EL amount comes (vs the bps one) and whether it is already in INT; if not in INT, park the ticket. Draft to Fernando Serrano given in chat. Fact: expectedLossReg present in all 33 DEV Passports with results since 2026-10-06 (DEV = INT service), so it is not new.
- Drive folder DMT Ticket Evidence/CIBGLOBALD-5145 = 1g5HTsHY84s-c-OdOcPS2wmCeh_KIIXzi (as-is modal screenshot uploaded; upload there only screenshots for the Jira ticket or a colleague, in the same step).

## 2026-12-01: IMPLEMENTED + DEPLOYED to DMT_TCM_DEV (user OK to build before Fernando Serrano answers, then adjust)
- DMT_OppProfitabilityRenderer: public constant EXPECTED_LOSS_AMOUNT_KEY = 'expectedLossReg' (single switch point if Services sends a new attribute); Regulatory Capital header 'Expected Loss reg' + cell formatAmountWithCurrency(row.amountCurrency), right before 'Regulatory Capital' (after External RWA 1Y when shown).
- DMT_OppProfitabilitySummariesRenderer: same column, formatCurrencyAmountLikeModal, reads DMT_OppProfitabilityRenderer.EXPECTED_LOSS_AMOUNT_KEY.
- Summary bps column kept (pending Fernando). DMT_ProfitabilityRendererTest: new testExpectedLossAmountInRegulatoryCapital (both renderers).
- Validation 0AfgN000003hO6zSAE, deploy 0AfgN000003hL15SAE Succeeded, 112/112 (tests DMT_ProfitabilityRendererTest + DMT_ViewController_Test); coverage Opp 87%, Summaries 78%. Org == local for all 3.
- Manifest DMT/tickets/CIBGLOBALD-5145/CIBGLOBALD-5145-package.xml. Browser OK: modal shows 23.400,00 EUR (to-be screenshot in ticket folder, local only).
- Side effect: Regulatory table now wider than the modal, RORC CDD / RORC need horizontal scroll (like Summary already does).
- Not committed in personal repo (commit only when user commits at work).

## 2026-12-01 ~15:15: FINAL LAYOUT from Fernando Serrano Perez (supersedes the placement above)
- expectedLossReg -> Regulatory Capital, expectedLossEco -> Economic Capital, both between NetIncome and RWA; operation currency like other amounts; Summary 'Expected Loss' (bps) column REMOVED. He sent a PRO result sample with both keys.
- Code: DMT_OppProfitabilityRenderer constants EXPECTED_LOSS_REG_KEY='expectedLossReg', EXPECTED_LOSS_ECO_KEY='expectedLossEco'; headers 'Expected Loss reg' / 'Expected Loss eco'; same in DMT_OppProfitabilitySummariesRenderer; test method testExpectedLossAmountsInCapitalTables + helper assertHeaderBetween.
- Deploy 0AfgN000003hQ3xSAE Succeeded 112/112, org == local. Browser: reg 23.400,00 EUR, eco '—' (expectedLossEco not yet in any DEV/INT response).
- 2026-12-01: user confirms DEV development FINISHED (Fernando has the final word; Diego's park condition no longer applies). Next: wrap-up when user commits at work (staging list, commit msg, ticket note).
- 2026-12-01 data check (ALL Opp Passports, read-only): DEV/INT 74 with results, 73 expectedLossReg, 0 expectedLossEco; DMTPRE2/AUS 125 with results, 83 expectedLossReg, 0 expectedLossEco. Saved JSON keeps the full response (cdsSpreadPbs, raroecNoxsell, capitalModel present), so INT/AUS services do not return expectedLossEco yet; Fernando's sample is PRO. Question to Fernando drafted: when does expectedLossEco reach INT/AUS. Older calculations without expectedLossReg show a dash.
- Evidence (Drive + ticket folder): before 1qrHLRZDl01yah5t8FiU0albCkZKfafNF, after 1tDQ0beNpRAjPEUVOZNlFDnzUgAOvk2mK (cropped to the 3 tables).
- 2026-12-01 wrap-up: commit message + ticket comment 1 saved in ticket folder (CIBGLOBALD-5145-commit-message.txt, CIBGLOBALD-5145-ticket-comment-1-technical-note.txt). Waiting for user's work commit, then personal repo commit on 5145 + merge main + push (screenshots never committed).

## CLOSED 2026-12-01
Committed on branch 5145 (46224977, includes the BBVA skills under .claude/skills), merged to main 871f7680, both pushed. Tree left on branch 5145 (not checked out to main) because session 5139 has uncommitted work in the shared tree.

## 2026-12-04: release validation failed (DMTPRO, commit 4317e5e4)
- DMT_ProfitabilityRendererTest did not compile: @testSetup (not our lines) called DMT_Test_DataFactory.generateOpportunityClient / generatePricebookEntry / generateOpportunityTenor, removed by Cavir's test-architecture refactor (DMTPRE2 factory + test 2026-11-30 11:37, DEV factory 2026-12-02). Our branch carried the old DEV setup (our 12-01 deploy predates the refactor in DEV).
- Fix: setup taken from DMTPRE2 (DMT_UTIL createOpportunityClientRecord / createPricebookEntryRecord / createOpportunityTenorRecord); local = DMTPRE2 + our 5145 block only. DEV dry-run 0AfgN000003jB8sSAE + deploy 0AfgN000003jG8XSAU Succeeded 10/10, org == local.
- Commit message 2 saved (CIBGLOBALD-5145-commit-message-2.txt). Personal repo commit pending until the user commits at work.
