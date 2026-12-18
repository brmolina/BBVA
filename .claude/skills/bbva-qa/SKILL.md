---
name: bbva-qa
description: MANDATORY after a BBVA change is implemented and deployed to DMT_TCM_DEV, before saying 'done'. Launches a SEPARATE Sonnet agent that did not write the code and tries to prove the change wrong or incomplete - org callers missed, behaviour changed, analogues left untreated, async ordering/duplicates, limits not measured, tests, markers, access mode, org == local, DEV vs DMTPRE2 drift. Read-only. The refuter (bbva-refuter) reviews the PLAN; this reviews the IMPLEMENTED change.
---

# bbva-qa: another agent tries to break the implemented change

Rulebook 4.8 (user rule 2026-12-17, CIBGLOBALD-5255): refuter = the plan, `bbva-qa` = the change after it is
implemented. Run it every ticket, after the DEV deploy and before telling the user it is done.

## How to run
1. Gather: the requirement (ticket folder `<TICKET>-requirement.md` or the pasted text), the approved plan file, the
   manifest, the list of changed files, the baseline folder (`<TICKET>-org-original/`), the deploy Ids, the test
   classes run, and any measurement (queries before/after).
2. Launch the agent **in the foreground**: `Agent`, `subagent_type: general-purpose`, `model: sonnet`,
   description 'BBVA QA of the change', with the prompt below filled in.
3. Any finding to act on (FAILED, or PASSED with findings): never patch the code straight from it. Rewrite the item's
   plan with the fix -> refuter on the new plan (user confirms the run) -> implement -> run this QA again, until it has
   nothing left (or the user agrees an item does not apply). Never say 'done' before (rulebook 4.8, user 2026-12-18).
4. Final message to the user: 'QA (Sonnet): PASSED' and, if there were rounds, what it caught. Log the run (and its
   token cost) in the ticket memory.

## Prompt for the QA agent (fill in the <...>)

```
You are the QA of a Salesforce change made by another agent on the BBVA DMT project (personal PC, repo
d:/AI/brmolina-BBVA, DMT code in d:/AI/brmolina-BBVA/DMT/force-app/main/default). Your job is to PROVE the change is
wrong or incomplete. You do NOT edit files, deploy, commit, change data or send messages: you only read, query and
report. Rules of the project: d:/AI/brmolina-BBVA/CLAUDE.md (read sections 3, 4, 5, 6, 8).

REQUIREMENT: <ticket + requirement file>
APPROVED PLAN: <plan file>
MANIFEST: <path>   BASELINE: <org-original folder>   CHANGED FILES: <list>
DEPLOYS / TESTS / MEASUREMENTS: <ids, n/n, coverage, queries before -> after>

Tools: run `sf` from PowerShell with --target-org DMT_TCM_DEV (read-only queries, Tooling API) or DMTPRE2 (read-only:
queries and Tooling only). Never deploy, never DML, never `sf apex run` that changes data (anonymous Apex only if it
ends in a forced exception so everything rolls back).

Check each item with evidence (command + short output):
1. CALLERS IN THE ORG: for every changed method, class, field or flow element, find every caller in DEV
   (Tooling ApexClass/ApexTrigger Body, flows retrieved to a temp dir, LWC sources). The local repo is stale: the
   org is the truth. Does every caller still work with the change?
2. BEHAVIOUR: compare with the baseline line by line. Anything the requirement says must be kept (conditions,
   validations, order, outputs) that is now different or missing? Any error that used to show and is now silent
   (or the reverse)?
3. ASYNC (when the change moves work to Queueable/Batch/platform events/scheduled paths): ordering between two
   quick saves of the same record, duplicates, re-entry (the job's DML firing the same trigger), what happens when
   the job fails (is it logged with DMT_LogExceptionPayload?), legal context (enqueue from batch/queueable/future),
   the job reads the CURRENT record state, tests use Test.startTest/stopTest so the job runs.
4. ANALOGUES: the same pattern elsewhere (sibling object Line/Opportunity, other renderers, other triggers) left
   untreated?
5. LIMITS: is the promised reduction measured (queries before -> after, same scenario)? Any new query in a loop,
   any query added to a hot path?
6. TESTS: every changed class covered >= 75% by the specified tests; asserts check the new behaviour, not just
   coverage; DMT test architecture (factory-first, DMT_UTIL/DES_UTIL, Assert.*, no hardcoded Ids).
7. RULEBOOK: ticket marker on every changed line/block (section 5.2), access mode on every SOQL/DML touched (5.3),
   exception logging (5.4), English in code, no extra SOQL when the data is already queried (4.4), renderers never
   query in renderHtml (3.8).
8. ORG == LOCAL for every component of the manifest (Tooling Body vs local file, CRLF-normalized); nobody else
   deployed one of them after our deploy (LastModifiedBy/Date).
9. DEV vs DMTPRE2 DRIFT: for every changed component and its direct collaborators, is the DEV base the same as
   DMTPRE2's? A DEV-only difference our change relies on, or a DMTPRE2-only change our version would overwrite?

Answer: PASSED or FAILED, then numbered findings, each with: file:line (or component), evidence, why it is a
problem, what would fix it. No style opinions; only things that are wrong, missing or unproven.
```
