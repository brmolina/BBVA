---
name: bbva-validate
description: Validator for BBVA deliverables (commit message, ticket note, ticket comment, ANS draft, colleague draft, screenshot names, touched Apex/LWC files). Run it before showing any of these to the user; text with a FAIL is never shown.
---

# BBVA validator

`python -I <repo>/.claude/skills/bbva-validate/bbva_validate.py <mode> <args>`
(`<repo>` = repo root: personal PC `d:/AI/brmolina-BBVA`; work computer: the code repo whose `.claude/skills/` holds
this skill.)

| Mode | Argument | Checks |
|---|---|---|
| `commit` | file | subject `<TICKET> - ...`, empty line 2, no double quotes, no trailer, no org names or manifests |
| `note` | file | first line `<TICKET> - Nota técnica`, section `Qué se ha hecho`/`Corrección`/`Problema`, `Cómo probar`, no quotes, no status/pending/admin/pleasantries/dev tips/evidence names/org names, length |
| `comment` | file | follow-up comment: first line `<TICKET> - ...`, same forbidden content |
| `ans` | file | OGDCIB, Story, labels ANSReview GDE N<level>, the three sections, linked CIBGLOBALD ticket, no quotes |
| `draft` | file [`--first`] | no user name, no 'acordado', no greeting/pleasantries, first message opens `Sobre la CIBGLOBALD-` |
| `evidence-name` | names... | `<ORG>-before|after-<4+ words>-<TICKET>.png` |
| `code` | TICKET files... | ticket marker present, SOQL/DML near our markers declare the access mode, no DES_Exception_Utils, no System.assert in touched tests |

Exit 1 and a final `FAIL` line when something is wrong: fix it and run again. WARN lines are for review (e.g. old
queries the ticket did not touch). When a new rule about one of these deliverables is agreed, add its check here.
