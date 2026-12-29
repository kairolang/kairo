"""The tests a CI target is known to fail, as the value of lit's LIT_XFAIL.

    ci.py known-failures FILE TARGET

FILE (.github/ci/known-failures.txt) has one line per test and target set:
`target[,target...] | test path under Tests/ | reason`; `#` starts a comment line.
Prints the full names ("Kairo :: sys/x.k") of TARGET's tests joined by ";". A test
that is not under Tests/ is an error, so a renamed or deleted test cannot leave a
stale entry. A listed test that passes is reported by lit as XPASS, and the summary
job warns about it: drop its line.
"""
import os, sys

from common import help_if_asked


def main():
    help_if_asked(__doc__)
    path, target = sys.argv[1], sys.argv[2]
    tests = os.path.join(os.path.dirname(os.path.abspath(path)), "..", "..", "Tests")
    names = []
    for n, line in enumerate(open(path, encoding="utf-8"), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        cols = [c.strip() for c in line.split("|", 2)]
        if len(cols) != 3 or not all(cols):
            sys.exit(f"::error file={path},line={n}::expected 'targets | test | reason'")
        targets, test, _ = cols
        if not os.path.isfile(os.path.join(tests, test)):
            sys.exit(f"::error file={path},line={n}::Tests/{test} does not exist")
        if target in targets.replace(" ", "").split(","):
            names.append(f"Kairo :: {test}")
    print(";".join(names))
