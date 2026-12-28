#!/usr/bin/env python3
"""Labels a new issue from its text (label-issue.yml).

    label_issue.py [--event FILE] [--dry-run]

The issue forms add their own labels. This adds:

    needs-triage   unless the author is the owner, a member or a collaborator
    platform:*     the form's host platform answer
    area:*         the build form's "What failed" answer, the diagnostic form's
                   code (the area of its category), a tool named in the title
    crash          a crash in the text: a signal or its exit status, an internal
                   error, a failed assertion

Only labels that exist are added, so no rule creates one. The event is the
issues event (GITHUB_EVENT_PATH); the issue's text is matched, never run.
--dry-run prints the labels and calls nothing.

Environment: GITHUB_TOKEN (issues: write), GITHUB_REPOSITORY, GITHUB_EVENT_PATH.
"""
import argparse, json, os, re, sys

MAINTAINERS = {"OWNER", "MEMBER", "COLLABORATOR"}

# an answer starting with the key, lowercased
PLATFORM = {"linux": "platform:linux", "macos": "platform:macos", "windows": "platform:windows"}
FAILED = {
    "building kairo from source": "area:build",
    "installing a prebuilt release": "area:build",
    "linking against a sysroot": "area:linker",
}

# category letters, three digits, a severity letter: R049E. Only the diagnostic
# form's own answer: a code quoted anywhere else is often another error than the
# one reported. C (adapted clang errors) and CL say nothing about the area
CODE = re.compile(r"\b(SC|OPT|S|R|M|L)\d{3}[FEWNRIVD]?\b")
CODE_AREA = {
    "S": "area:parser", "R": "area:sema", "SC": "area:sema",
    "M": "area:ownership", "OPT": "area:codegen", "L": "area:linker",
}

TITLE = [
    (r"\bkals\b|language server|\blsp\b", "area:language-server"),
    (r"\bkfmt\b|\bformatter\b", "area:formatter"),
    (r"\bkld\b|\bksys\b|\bsysroots?\b|\blinker\b", "area:linker"),
    (r"\bkcc\b|\bffi\b|c\+\+ interop", "area:interop"),
    (r"(?<![\w:])std::", "area:std"),
    (r"\bkatar\b|\bktextract\b|\bkbld\b|package manager", "area:tools"),
    (r"\bdebugger\b|\blldb\b|\bgdb\b|debug info", "area:debugging"),
]

# 132..139 are 128 + SIGILL, SIGABRT, SIGBUS, SIGFPE, SIGSEGV; 0xc0000005 is a
# Windows access violation
CRASH = re.compile(
    r"segmentation fault|core dumped|\bsig(segv|bus|abrt|ill|fpe)\b"
    r"|\bexit(ed)?(\s+with)?(\s+(code|status))?\s*:?\s*(132|134|135|136|139)\b"
    r"|0xc0000005|3221225477|internal compiler error|stack dump|please submit a bug report"
    r"|\bassertion\b[^\n]*\bfailed",
    re.I)


def answers(body):
    """{question: answer} of an issue form: each answer follows its '### question' line."""
    parts = re.split(r"^### (.+?)[ \t]*$", body or "", flags=re.M)
    out = {}
    for question, answer in zip(parts[1::2], parts[2::2]):
        answer = answer.strip()
        if answer and answer != "_No response_":
            out[question.strip().lower()] = answer
    return out


def labels_for(issue):
    title, body = issue.get("title") or "", issue.get("body") or ""
    want = []
    if issue.get("author_association") not in MAINTAINERS:
        want.append("needs-triage")
    for question, answer in answers(body).items():
        table = PLATFORM if question.startswith("host platform") else FAILED if question == "what failed" else {}
        want += [label for start, label in table.items() if answer.lower().startswith(start)]
        if question == "diagnostic code":
            want += [CODE_AREA[m.group(1)] for m in CODE.finditer(answer.upper())]
    want += [label for pattern, label in TITLE if re.search(pattern, title, re.I)]
    if CRASH.search(f"{title}\n{body}"):
        want.append("crash")
    return list(dict.fromkeys(want))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--event", default=os.environ.get("GITHUB_EVENT_PATH"))
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()
    with open(a.event) as f:
        issue = json.load(f)["issue"]
    want = labels_for(issue)
    if a.dry_run:
        print(json.dumps(want))
        return 0
    from gh_api import call, paged
    exists = {l["name"].lower(): l["name"] for l in paged("labels")}
    have = {l["name"].lower() for l in issue.get("labels", [])}
    missing = [w for w in want if w.lower() not in exists]
    add = [exists[w.lower()] for w in want if w.lower() in exists and w.lower() not in have]
    for m in missing:
        print(f"::warning::label {m!r} does not exist; not added (labels.toml, labels.yml)")
    if add:
        call("POST", f"issues/{issue['number']}/labels", {"labels": add})
    print(f"#{issue['number']}: added {add or 'nothing'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
