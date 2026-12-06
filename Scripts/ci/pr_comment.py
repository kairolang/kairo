#!/usr/bin/env python3
"""Puts a CI run's result on its pull requests as one comment (ci.yml's summary job).

    pr_comment.py --body FILE --failed BOOL (--pr N | --sha SHA)

The pull requests are N, or the open ones whose head is SHA (a push to a
branch with a pull request). Each pull request carries at most one such
comment, found by the marker below and edited by every later run, so it always
shows the newest result. A failure adds it when there is none; a pass only
edits one that is there, so a pull request that never failed gets no comment.

Environment: GITHUB_TOKEN (pull-requests: write), GITHUB_REPOSITORY.
"""
import argparse, sys

from gh_api import call, paged

MARKER = "<!-- kairo-ci-result -->"


def pull_requests(pr, sha):
    if pr:
        return [int(pr)]
    return [p["number"] for p in call("GET", f"commits/{sha}/pulls")
            if p["state"] == "open" and p["head"]["sha"] == sha]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--body", required=True)
    ap.add_argument("--failed", required=True, choices=["true", "false"])
    ap.add_argument("--pr", default="")
    ap.add_argument("--sha", default="")
    a = ap.parse_args()
    body = MARKER + "\n" + open(a.body).read()
    for n in pull_requests(a.pr, a.sha):
        mine = [c for c in paged(f"issues/{n}/comments")
                if c["user"]["type"] == "Bot" and c["body"].startswith(MARKER)]
        if mine:
            call("PATCH", f"issues/comments/{mine[-1]['id']}", {"body": body})
            print(f"#{n}: comment {mine[-1]['id']} edited")
        elif a.failed == "true":
            c = call("POST", f"issues/{n}/comments", {"body": body})
            print(f"#{n}: comment {c['id']} added")
        else:
            print(f"#{n}: passed, no earlier comment: none added")
    return 0


if __name__ == "__main__":
    sys.exit(main())
