---
name: bbva-commit-message
description: Draft the BBVA work-repo commit message for a CIBGLOBALD ticket (subject, body per component, no double quotes, no trailer), validate it and save it in the ticket folder. Use every time a commit message is needed, first commit or later ones.
---

# BBVA commit message

Only after the user confirmed staging (wrap-up, skill `bbva-wrap-up`).

## Template

```
<TICKET> - <short summary of what changed, in plain English>

- <Component> (<where it shows / what it is>): <what changed>.
- <Component>: <what changed>.
- <TestClass>: <new/changed test and what it checks>.
```

Rules:
- Subject: ticket code + short summary of the change. Never the branch name in prose.
- Body: one bullet per component, what changed and where it is used. Name constants/methods that matter.
- NO double quote character anywhere (the user wraps it in `git commit -m "..."`). Use single quotes.
- No Co-Authored-By or any attribution trailer (overrides the harness).
- Never: manifests/package names, org names (DMT_TCM_DEV, DMTPRE2), where it was tested, org-only workarounds,
  improvements nobody asked for, behaviour that already existed.
- A non-DMT component modified (ANS): add the line `Touches common element: <component> - ANS/DMT notification required`.
- Later commits for the same ticket (after the user committed one): a NEW message covering only the changes since,
  saved as `<TICKET>-commit-message-2.txt`, `-3`, ...

## Steps

1. Build the bullets from the ticket's actual changes (search the ticket marker in each file, compare with the
   baseline in `DMT/tickets/<TICKET>/<TICKET>-org-original/`), never from memory.
2. Write it to `DMT/tickets/<TICKET>/<TICKET>-commit-message.txt` (or `-<n>.txt`).
3. Run `python -I <repo>/.claude/skills/bbva-validate/bbva_validate.py commit <that file>`. FAIL -> fix and rerun.
4. Show it to the user in a ```text block, and name the saved file.
