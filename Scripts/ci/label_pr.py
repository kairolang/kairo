"""Adds a pull request's area labels (label-pr.yml).

    ci.py label-pr --pr N [--dry-run]

A changed file gives the areas Tests/areas.toml names it a source of; a changed
lit test gives its primary area from Tests/areas.tsv. That is the rule CI uses
to pick a change's tests (Scripts/ci.py test-scope). Each area's label is its id,
made by ci.py sync-labels from the same file. Labels are only added, so a
maintainer's own stay. A pull request spanning more than MAX areas gets none
of them: past that, its area:* labels say as much.

Environment: GITHUB_TOKEN (pull-requests: write), GITHUB_REPOSITORY.
"""
import argparse

from ci.gh_api import call, paged
from ci.test_scope import areas_of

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
