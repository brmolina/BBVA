---
name: bbva-colleague-draft
description: Draft a message for a colleague (requirement questions -> Diego, the tech lead; a proven bug another developer introduced -> that developer directly) in Spanish, in the user's own voice, as a copy-paste snippet, with any supporting screenshot uploaded to Drive. Use every time the user needs to write to a colleague.
---

# BBVA draft for a colleague

## Before writing

- Finish the research that could answer the question yourself (org queries, both orgs, code). Send only what needs
  the colleague's decision, with the evidence (numbers, keys, examples).
- **Recipient depends on the subject (user rule 2026-12-02):**
  - Requirement questions about a ticket (scope, expected behaviour, business rules) -> Diego (tech lead, possibly
    scrum master). Someone else only when Diego says to ask a specific person, for that question only.
  - A bug another developer introduced, found on the fly with evidence (their code, org, date, failing behaviour) ->
    straight to that developer, not through Diego. Prove it first (stack trace, both orgs, the exact line); a
    suspicion is not a bug.
- Other people: Fernando González = developer colleague (no feature ownership). Fernando Serrano Pérez = role not
  known (likely business owner or services side); answered the 5145 questions because Diego sent them to him.
  Jorge, Javier = developer colleagues.

## Rules

1. Always a ```text block, ready to copy. Never quoted prose in the chat.
2. Spanish; technical terms in English (Apex class, LWC, renderer, attribute names, custom metadata...).
3. The user's own voice, first person, as proposals (options, recommendation). Never the user's name, never
   'acordado con Bruno', never the user's preferences as decided facts.
4. No greeting with a name, no 'Hola', no closing pleasantries (gracias, saludos).
5. First message about a ticket opens `Sobre la CIBGLOBALD-xxxx, ...`. Later messages in the same chat: no ticket
   code, no context already given.
6. Concise: numbered questions when there are several; each with the fact that makes it necessary.
7. Say DEV / PRE2 / INT / AUS, never the alias DMT_TCM_DEV.
8. When the user edits a draft: keep their opening and tone exactly; change only what they asked.
9. Double quotes are fine here (not a paste-into-git text).

## Steps

1. Write the draft to the scratchpad and run
   `python -I <repo>/.claude/skills/bbva-validate/bbva_validate.py draft <file> [--first]`. FAIL -> fix and rerun.
2. Screenshot that supports it: skill `bbva-evidence-screenshot` (before/after name), upload it to the ticket's Drive
   folder in the same step, give the Drive link right under the snippet.
3. Record in the ticket memory what was asked and to whom; when the answer arrives, record the decision.
