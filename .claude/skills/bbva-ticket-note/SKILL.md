---
name: bbva-ticket-note
description: Draft the BBVA Jira ticket technical note (CIBGLOBALD-xxxx - Nota técnica) or a follow-up ticket comment, in Spanish with technical terms in English, validate it and save it numbered in the ticket folder. Use every time a ticket note or ticket comment is needed.
---

# BBVA ticket note / ticket comment

## Before writing

1. Read every saved comment of the ticket: `DMT/tickets/<TICKET>/<TICKET>-ticket-comment-*.txt` (older names
   `*-ticket-note.txt`). If one was already posted, this is a FOLLOW-UP: only what is new since then.
2. Read the latest note of another ticket for the structure: `ls -t DMT/tickets/*/*technical-note*.txt | head -1`.
3. Anything unfinished in the ticket memory is fixed first. A note never has a pending section.

## Template - first full note (feature)

```
<TICKET> - Nota técnica

Qué se ha hecho
- <what the user/QA sees now, plain>
- <second change>

Componentes
- <Component> (<Apex class | LWC | Flow | custom metadata ...>): <what changed, exact hooks: class.method, constant, data-* = value>

Dato a tener en cuenta            (only when behaviour depends on data; otherwise omit)
- <exact rule, what shows when the data is missing>

Cómo probar
1. <step on screen, org-agnostic>
2. ...
```

Bug: `Corrección` (what works now) + `Causa` (one line) instead of `Qué se ha hecho`.

## Template - follow-up comment

```
<TICKET> - <Actualización: what this comment adds>

<only the new facts / changes since the last posted comment>
```

## Rules

- Spanish; every Salesforce/technical term stays English (Apex class, LWC, related list, permission set, picklist,
  custom label, record type, renderer...). Never 'lista relacionada'.
- First line EXACTLY `<TICKET> - Nota técnica`. Never a status line ('Desarrollo terminado').
- PLAIN AND SHORT. Front-end: steps on screen, no queries. Backend/data-dependent: exact rule (field API name AND
  label, how it gets its value, what it is compared with, exact messages) and the query to find a record.
- Test steps: functional property (e.g. an Opportunity with Profitability Engine calculated), never DEV data, never
  the dev org name, never 'System Administrator', stay in the ticket's scope.
- No double quotes, no pleasantries, no pending/open items, no evidence file names, no dev tips (hard reload),
  no manifests, nothing about org-only workarounds or unasked improvements.
- Revisions: give the full text again and say from which line the user must copy.

## Steps

1. Write to `DMT/tickets/<TICKET>/<TICKET>-ticket-comment-<n>-technical-note.txt` (follow-up:
   `-<n>-<topic>.txt`), n = next number in posting order.
2. Run `python -I <repo>/.claude/skills/bbva-validate/bbva_validate.py note <file>` (follow-up: `comment`).
   FAIL -> fix and rerun.
3. Show it in a ```text block and name the saved file. Point to the 'after' screenshot in Drive if there is one.
