---
name: bbva-wrap-up
description: Close a BBVA ticket in the fixed order - gaps fixed, staging list file by file, then (after staging is confirmed) commit message, ticket note, ANS check, personal repo commit/push/merge and memory/dna update. Use when the user says wrap up, commit, close the ticket, or asks for the commit message or ticket note.
---

# BBVA ticket wrap-up

Read the ticket memory first. Then, in this order:

1. **Gaps:** anything unfinished in the memory or the requirement is done now (or asked about), never listed later.
2. **Staging list, file by file** (from the ticket marker, never from memory, no line numbers):
   for each file in the manifest: every place to stage, each with the exact code (new block, changed line, removed
   line with its comment). Ends with: 'Tell me when staging is done'.
   - If the user says they already staged: skip to 3.
3. **After staging is confirmed:**
   - Commit message: skill `bbva-commit-message`.
   - Ticket note: skill `bbva-ticket-note`.
   - ANS: modified any non-DMT component? -> skill `bbva-ans-ticket` (re-check against the staged diff). DMT_ only ->
     say nothing about ANS.
   - The 'after' screenshot for the ticket: already in Drive? If not, skill `bbva-evidence-screenshot`.
   Show: commit message (```text), ticket note (```text), Drive link of the evidence, saved file names.
4. **Personal repo** (only when the user says they committed at work, or asks): in one command check
   `git branch --show-current` + `git status --short`; stage the ticket's files by explicit path (code files of the
   manifest, `DMT/tickets/<TICKET>/` text files by name, `.claude/` if changed); never images, never `git add -A`;
   commit (message from step 3, no trailer), push the branch, merge `--no-ff` into main (plumbing if the tree is on
   another branch), push main; closing the ticket: `git checkout main` + pull.
5. **Memory:** ticket memory -> 'CLOSED <date>, merged to main <hash>', copy to `DMT/tickets/<TICKET>/<TICKET>-memory.md`,
   MEMORY.md line updated, dna export run (`pushed`/`up to date`).
