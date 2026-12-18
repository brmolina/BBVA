"""BBVA deliverable validator (rulebook d:/AI/brmolina-BBVA/CLAUDE.md, section 15).

Usage:
  python -I bbva_validate.py commit <file>             commit message
  python -I bbva_validate.py note <file>               ticket technical note (first full note)
  python -I bbva_validate.py comment <file>            follow-up ticket comment
  python -I bbva_validate.py ans <file>                ANSReview Jira Story draft
  python -I bbva_validate.py draft <file> [--first]    message for a colleague (--first: first message of the ticket)
  python -I bbva_validate.py evidence-name <name>...   screenshot file names
  python -I bbva_validate.py code <TICKET> <file>...   Apex/LWC files touched for the ticket

Prints one line per finding (FAIL / WARN) and a final verdict line: OK or FAIL. Exit code 1 on FAIL.
Text with a FAIL is never shown to the user: fix it and run again.
"""
import io
import re
import sys

fails, warns = [], []


def fail(msg):
    fails.append(msg)


def warn(msg):
    warns.append(msg)


def read(path):
    return io.open(path, encoding="utf-8-sig").read().replace("\r\n", "\n")


def no_double_quotes(text):
    for i, line in enumerate(text.split("\n"), 1):
        if '"' in line:
            fail(f'double quote on line {i}: {line.strip()[:80]}')


def forbid(text, words, why):
    low = text.lower()
    for w in words:
        if w.lower() in low:
            fail(f"contains '{w}' ({why})")


WORK_SIDE = (["DMT_TCM_DEV", "package.xml", "destructiveChanges", "manifest/"],
             "dev org names and manifests never go to work-side text")


def check_commit(path):
    text = read(path).strip("\n")
    lines = text.split("\n")
    no_double_quotes(text)
    if not re.match(r"^CIBGLOBALD-\d+ - \S.+", lines[0]):
        fail("subject must be '<TICKET> - <short summary>'")
    if "feature/" in lines[0]:
        fail("subject must not repeat the branch name")
    if len(lines) > 1 and lines[1].strip():
        fail("line 2 must be empty")
    forbid(text, ["Co-Authored-By", "Generated with"], "no attribution trailer")
    forbid(text, ["DMTPRE2"] + WORK_SIDE[0], WORK_SIDE[1])
    if len(lines) < 3:
        warn("no body: list the changes per component")


NOTE_FORBIDDEN = ["Desarrollo terminado", "Pendiente", "Pending", "TODO", "System Administrator",
                  "Administrador del sistema", "Gracias", "Thanks", "Ctrl+Shift+R", "lista relacionada",
                  ".png", ".jpg", "DMTPRE2"]


def check_note(path, first_note=True):
    text = read(path).strip("\n")
    lines = [l for l in text.split("\n")]
    no_double_quotes(text)
    if first_note:
        if not re.match(r"^CIBGLOBALD-\d+ - Nota técnica$", lines[0].strip()):
            fail("first line must be exactly '<TICKET> - Nota técnica'")
        heads = [l.strip() for l in lines[1:]]
        if not any(h in ("Qué se ha hecho", "Corrección", "Problema") for h in heads):
            fail("needs a section 'Qué se ha hecho' (or 'Corrección' / 'Problema' for bugs)")
        if "Cómo probar" not in heads:
            warn("no 'Cómo probar' section")
    else:
        if not re.match(r"^CIBGLOBALD-\d+ - \S", lines[0].strip()):
            fail("first line must start with '<TICKET> - ' and say what this update is")
    forbid(text, NOTE_FORBIDDEN, "not allowed in ticket notes (status lines, pending items, admin users, "
                                 "pleasantries, dev tips, translated terms, evidence files, dev org names)")
    forbid(text, WORK_SIDE[0], WORK_SIDE[1])
    words = len(text.split())
    if words > 450:
        warn(f"{words} words: notes must be plain and short")


def check_ans(path):
    text = read(path)
    no_double_quotes(text)
    for section in ("Contexto / necesidad funcional", "Cambio solicitado", "Elementos afectados"):
        if section not in text:
            fail(f"missing section '{section}'")
    if "OGDCIB" not in text:
        fail("must say project OGDCIB")
    if "Story" not in text:
        fail("must say issue type Story")
    if not re.search(r"ANSReview", text) or not re.search(r"\bGDE\b", text) or not re.search(r"\bN[1-4]\b", text):
        fail("labels ANSReview, GDE and N<level> required")
    if "CIBGLOBALD-" not in text:
        fail("must name the originating CIBGLOBALD ticket to link")
    forbid(text, ["Gracias", "Thanks"] + WORK_SIDE[0], "no pleasantries, no dev org names or manifests")


def check_draft(path, first):
    text = read(path).strip()
    forbid(text, ["Bruno", "acordado", "agreed", "Gracias", "gracias", "Thanks", "Un saludo", "Saludos"],
           "drafts are the user's own voice, no pleasantries")
    if re.match(r"^(Hola|Buenas|Hi|Hello|Diego|Fernando|Jorge|Javier|Luis)\b", text):
        fail("no greeting / name at the start")
    if first and not re.match(r"^Sobre la CIBGLOBALD-\d+", text):
        fail("first message about a ticket opens with 'Sobre la CIBGLOBALD-xxxx, ...'")
    forbid(text, ["DMT_TCM_DEV"], "say DEV, not the org alias")


EVIDENCE = re.compile(r"^(DMT_TCM_DEV|DMTPRE2|PREPRO)-(before|after)-([a-z0-9]+(?:-[a-z0-9]+){3,})-(CIBGLOBALD-\d+)\.(png|jpg|jpeg)$")


def check_evidence(names):
    for n in names:
        n = n.replace("\\", "/").split("/")[-1]
        m = EVIDENCE.match(n)
        if not m:
            fail(f"bad name {n}: <ORG>-before|after-<at least 4 words saying what it proves>-<TICKET>.png")
        elif re.search(r"(^|-)(modal|screen|page|image|shot|test)(-|$)", m.group(3)) and len(m.group(3).split("-")) < 6:
            warn(f"{n}: description looks vague; say what the image proves (with/without/removed ...)")


DML = re.compile(r"^\s*(insert|update|delete|upsert|undelete)\s+(?!as\s)", re.I)
DB_DML = re.compile(r"Database\.(insert|update|delete|upsert|undelete)\s*\(", re.I)


SPANISH = re.compile(r"[áéíóúñÁÉÍÓÚÑ¿¡]|\b(el|la|los|las|del|que|una|para|con|tiene|debe|tramo|línea|linea|"
                     r"riesgo|formato|válido|valido|error al|no se|se ha)\b", re.I)


def added_lines(ticket, f, lines, near):
    """Indexes of the lines the ticket added: diff against DMT/tickets/<TICKET>/<TICKET>-org-original/<same
    path under force-app/main/default> when that baseline exists, else the lines under a ticket marker."""
    import difflib
    import os
    norm = os.path.abspath(f).replace("\\", "/")  # a bare file name run from its folder still finds the baseline
    key = "force-app/main/default/"
    if key in norm:
        root = norm[:norm.index(key)]
        base = os.path.join(root, "tickets", ticket, f"{ticket}-org-original", norm[norm.index(key) + len(key):])
        if os.path.exists(base):
            old = read(base).split("\n")
            out = set()
            for tag, i1, i2, j1, j2 in difflib.SequenceMatcher(None, old, lines, autojunk=False).get_opcodes():
                if tag in ("replace", "insert"):
                    out.update(range(j1, j2))
            return sorted(out)
    return sorted(i for i in near if i < len(lines))


def check_code(ticket, files):
    for f in files:
        text = read(f)
        lines = text.split("\n")
        marker_lines = [i for i, l in enumerate(lines) if ticket in l]
        if not marker_lines:
            fail(f"{f}: no {ticket} marker")
            continue
        near = set()
        for i in marker_lines:
            near.update(range(i, i + 15))  # a marker above a block covers the block below it
        # Lines the ticket added (baseline diff when the baseline exists, else lines under a marker): only those
        # FAIL; untouched code of others near a marker is reported as WARN.
        ours = set(added_lines(ticket, f, lines, near))
        # SOQL without access mode
        for m in re.finditer(r"\[\s*SELECT\b.*?\]", text, re.S | re.I):
            q = m.group(0)
            start = text[:m.start()].count("\n")
            end = start + q.count("\n")
            if re.search(r"WITH\s+(SYSTEM_MODE|USER_MODE)", q, re.I):
                continue
            touched = any(i in ours for i in range(start, end + 1))
            (fail if touched else warn)(f"{f}:{start + 1}: SOQL without WITH SYSTEM_MODE / USER_MODE")
        for i, l in enumerate(lines):
            if l.strip().startswith("//") or l.strip().startswith("*"):
                continue
            if DML.search(l) and i in ours:
                fail(f"{f}:{i + 1}: DML without 'as system' / 'as user': {l.strip()[:70]}")
            if DB_DML.search(l) and i in ours and "AccessLevel." not in l:
                warn(f"{f}:{i + 1}: Database DML without AccessLevel (check the next lines): {l.strip()[:70]}")
            if "DES_Exception_Utils.logException" in l and i in near:
                fail(f"{f}:{i + 1}: use DMT_AsyncOrchestrator + DMT_LogExceptionPayload")
        # Rulebook 5.1: English only (names, comments, string literals) on every line the ticket added
        for i in added_lines(ticket, f, lines, near):
            if SPANISH.search(lines[i]):
                fail(f"{f}:{i + 1}: Spanish in code (rulebook 5.1, English only): {lines[i].strip()[:80]}")
        if re.search(r"@isTest", text, re.I) and re.search(r"System\.assert", text):
            fail(f"{f}: test class touched: replace every System.assert* with Assert.* (whole file)")
        for i in marker_lines:
            l = lines[i]
            if re.search(rf"//\s*{re.escape(ticket)}\s*$", l) and l.strip().startswith("//"):
                warn(f"{f}:{i + 1}: marker alone on a line: a block marker needs ' - <what it does>'")


def main(argv):
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass
    if len(argv) < 3:
        print(__doc__)
        return 2
    mode, args = argv[1], argv[2:]
    if mode == "commit":
        check_commit(args[0])
    elif mode == "note":
        check_note(args[0], True)
    elif mode == "comment":
        check_note(args[0], False)
    elif mode == "ans":
        check_ans(args[0])
    elif mode == "draft":
        check_draft(args[0], "--first" in args)
    elif mode == "evidence-name":
        check_evidence(args)
    elif mode == "code":
        check_code(args[0], args[1:])
    else:
        print(__doc__)
        return 2
    for m in fails:
        print("FAIL", m)
    for m in warns:
        print("WARN", m)
    print("FAIL" if fails else "OK")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
