#!/usr/bin/env python3
"""Adds a pull request's area labels (label-pr.yml).

    label_pr.py --pr N [--dry-run]

A changed file gives the areas Tests/areas.toml names it a source of; a changed
lit test gives its primary area from Tests/areas.tsv. That is the rule CI uses
to pick a change's tests (Scripts/test_scope.py). Each area's label is its id,
made by sync_labels.py from the same file. Labels are only added, so a
maintainer's own stay. A pull request spanning more than MAX areas gets none
of them: past that, its area:* labels say as much.

Environment: GITHUB_TOKEN (pull-requests: write), GITHUB_REPOSITORY.
"""
import argparse, os, sys

from gh_api import call, paged

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from test_scope import areas_of  # noqa: E402

MAX = 20


def changed(pr):
    """Every path the pull request touches, a rename's old path included."""
    out = []
    for f in paged(f"pulls/{pr}/files"):
        out.append(f["filename"])
        if f.get("previous_filename"):
            out.append(f["previous_filename"])
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--pr", required=True, type=int)
    ap.add_argument("--dry-run", action="store_true", help="print the labels, add none")
    a = ap.parse_args()
    ids = sorted(areas_of(changed(a.pr)))
    if not ids:
        print(f"#{a.pr}: no area")
    elif len(ids) > MAX:
        print(f"#{a.pr}: {len(ids)} areas, over {MAX}: no area labels")
    else:
        print(f"#{a.pr}: " + ", ".join(ids))
        if not a.dry_run:
            call("POST", f"issues/{a.pr}/labels", {"labels": ids})
    return 0


if __name__ == "__main__":
    sys.exit(main())
