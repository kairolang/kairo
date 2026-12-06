#!/usr/bin/env python3
"""Checks on a pull request for a maintainer's run of ci.yml.

A workflow_dispatch run reports its own jobs on the commit it ran from, not on
the pull request it tested, so the pull request would show none of them. This
adds one check run per CI check to the pull request's head instead:

    pr_checks.py start --sha SHA --checks JOB=NAME,...  prints {"JOB": [id, "NAME"], ...}
    pr_checks.py finish --ids JSON --needs JSON --result RESULT [--summary FILE]
    pr_checks.py note --sha SHA --check JOB=NAME --title TITLE [--summary FILE]

JOB is a ci.yml job's id and NAME its `name:`; each check is called
"<workflow> / NAME", as the run's own checks are. `start` opens each check as in
progress, linked to the run. `finish` closes each with the result of job JOB
(NEEDS is the summary job's `needs` context); a reusable-workflow call's jobs
are "NAME / Build <tool>" and "NAME / Test (shard i of n)", and its check's
title counts the shards that passed. The summary job's check takes RESULT and
the markdown in FILE (gate.py's) as its own. `note` adds one check, already
passed: a run whose change selects no test.

Environment: GITHUB_TOKEN (checks: write; actions: read for finish),
GITHUB_REPOSITORY, GITHUB_RUN_ID, GITHUB_SERVER_URL, GITHUB_WORKFLOW.
"""
import argparse, datetime, json, os, sys, urllib.error

from gh_api import call, jobs as run_jobs

# the summary job's id
SUMMARY = "summary"
# the Checks API takes these conclusions; a needs result is one of the first four
CONCLUSION = {"success": "success", "failure": "failure", "cancelled": "cancelled", "skipped": "skipped"}
OUTPUT_MAX = 65535


def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def run_url():
    e = os.environ
    return f"{e['GITHUB_SERVER_URL']}/{e['GITHUB_REPOSITORY']}/actions/runs/{e['GITHUB_RUN_ID']}"


def check_name(name):
    return f"{os.environ['GITHUB_WORKFLOW']} / {name}"


def pairs(spec):
    """{JOB: NAME} of `JOB=NAME,...`, in order."""
    return dict(item.split("=", 1) for item in spec.split(",") if item)


def start(sha, checks):
    ids = {}
    for job, name in checks.items():
        ids[job] = [call("POST", "check-runs", {
            "name": check_name(name), "head_sha": sha, "status": "in_progress", "started_at": now(),
            "details_url": run_url(), "external_id": os.environ["GITHUB_RUN_ID"]})["id"], name]
    print(json.dumps(ids, separators=(",", ":")))


def describe(name, result, jobs):
    """(title, details url) of one check: its first job that did not pass, else its first job."""
    own = [j for j in jobs if j["name"] == name or j["name"].startswith(name + " / ")]
    bad = [j for j in own if j["conclusion"] not in ("success", "skipped")]
    url = (bad or own or [{"html_url": run_url()}])[0]["html_url"]
    # one build job per tool: "NAME / Build kairo", ...
    build = next((j for j in own if j["name"].startswith(name + " / Build ") and j["conclusion"] != "success"), None)
    lit = [j for j in own if j["name"].startswith(name + " / Test ")]
    if build is not None:
        title = f"{build['name'][len(name) + 3:]}: {build['conclusion'] or 'did not finish'}"
    elif lit:
        title = f"tests: {sum(j['conclusion'] == 'success' for j in lit)} of {len(lit)} shards passed"
    else:
        title = {"success": "passed", "failure": "failed"}.get(result, result)
    return title, url


def finish(ids, needs, result, summary_file):
    jobs = run_jobs(os.environ["GITHUB_RUN_ID"])
    results = {n: result if n == SUMMARY else needs.get(n, {}).get("result", "skipped") for n in ids}
    failed = 0
    for n, (cid, name) in ids.items():
        r = results[n]
        if n == SUMMARY:
            others = [x for x in ids if x != SUMMARY]
            title = f"{sum(results[x] == 'success' for x in others)} of {len(others)} checks passed"
            text = open(summary_file).read() if summary_file and os.path.exists(summary_file) else ""
            url = next((j["html_url"] for j in jobs if j["name"] == name), run_url())
        else:
            (title, url), text = describe(name, r, jobs), ""
        if len(text) > OUTPUT_MAX:
            text = text[:OUTPUT_MAX - 200] + f"\n\n(cut here; the whole summary is on the run: {run_url()})\n"
        try:
            call("PATCH", f"check-runs/{cid}", {
                "status": "completed", "conclusion": CONCLUSION.get(r, "neutral"), "completed_at": now(),
                "details_url": url, "output": {"title": title, "summary": text or title}})
        except urllib.error.HTTPError as e:
            # the other checks still close; the job fails at the end
            print(f"::error::closing check {n} ({cid}): {e.code} {e.read().decode(errors='replace')[:300]}")
            failed = 1
    return failed


def note(sha, name, title, summary_file):
    text = open(summary_file).read()[:OUTPUT_MAX] if summary_file and os.path.exists(summary_file) else title
    call("POST", "check-runs", {
        "name": check_name(name), "head_sha": sha, "status": "completed", "conclusion": "success",
        "completed_at": now(), "details_url": run_url(), "external_id": os.environ["GITHUB_RUN_ID"],
        "output": {"title": title, "summary": text}})
    return 0


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("start")
    s.add_argument("--sha", required=True)
    s.add_argument("--checks", required=True, help="JOB=NAME,... in the order the pull request lists them")
    f = sub.add_parser("finish")
    f.add_argument("--ids", required=True, help="start's output")
    f.add_argument("--needs", required=True, help="toJSON(needs) of the summary job")
    f.add_argument("--result", required=True, help="the summary job's status")
    f.add_argument("--summary", help="markdown for the summary check")
    n = sub.add_parser("note")
    n.add_argument("--sha", required=True)
    n.add_argument("--check", required=True, help="JOB=NAME")
    n.add_argument("--title", required=True)
    n.add_argument("--summary", help="markdown for the check")
    a = ap.parse_args()
    if a.cmd == "note":
        return note(a.sha, next(iter(pairs(a.check).values())), a.title, a.summary)
    if a.cmd == "start":
        start(a.sha, pairs(a.checks))
        return 0
    return finish(json.loads(a.ids), json.loads(a.needs), a.result, a.summary)


if __name__ == "__main__":
    sys.exit(main())
