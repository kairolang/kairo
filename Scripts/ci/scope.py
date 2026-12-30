"""The tests a CI run needs (ci.yml's trigger job).

    ci.py scope push --sha SHA --branch NAME [--base SHA [--carry RUN]]
    ci.py scope pr --head SHA --base SHA
    ci.py scope full [--sha SHA]
    common: --shards TARGET:N,... --out DIR [--full]

The changed files are every file a commit of the range touched, plus every file
whose content differs across it (a merge brings changes no commit of the range
lists). The range ends at the tested commit and starts at:

  push  the commit of this branch's newest push run that tested something: every
        build job passed, every lit job finished (passed or failed) and the
        summary ran. A push whose run was cancelled by the next push, or whose
        build failed, tested nothing, so its commits fall into the next range.
        Every test that failed in that run runs again, whatever changed: a
        failure stays in each push run until one passes it. The names come from
        the run's ci-failed artifact (ci.py gate --failed), or from its lit results
        when it has none; when neither can be read, the whole suite runs.
        With no such run, from where the branch left main or a release branch
        (the nearest); with neither, the whole suite. --base names the start
        instead (for a local try; no API call unless --carry names a run whose
        failures to run again). Where the branch left main or a release branch
        starts the range too when that is nearer: a branch that merged main
        would otherwise count everything main brought as its own change.
  pr    the merge base of the head and the pull request's base: the whole pull
        request, on every run, so a failure the request's changes selected runs
        again anyway; nothing is carried.

Selection is Scripts/ci.py test-scope's, strict: a changed file that no area of
Tests/areas.toml names, other than its no_tests, runs the whole suite. The
areas are read from the tested commit, so a new test's row counts.

Writes DIR/base-failed.txt for a change that is not a release branch's own (the
tests that failed in the last tested push run of the branch it goes to, which
ci.py gate lists apart), DIR/scope.txt (lit's arguments, one per line: `Tests`, or each selected
test), DIR/scope.md (what was picked and why), DIR/changed.txt (the changed
files, one a line; empty for a run with no range: ci.yml's kfmt check reads it),
DIR/times-TARGET.txt (each test's time in the last whole run on that target, in the form of
lit's own .lit_test_times.txt: lit orders the tests by it, longest first, before it deals
them out to the shards), and to $GITHUB_OUTPUT:

  scope    full, narrow or none; run: false for none
  count    the tests that run; total: the suite's
  shards   {"TARGET": N, ...}, by the measured time of the tests that run (split);
           with no times, a narrow run's share of --shards, at least one
  targets  TARGET:N,... of the same; expect: their sum
  rebuild  true when a file outside Tests/ and no_tests changed (self-rebuild)

Environment: GITHUB_TOKEN (actions: read), GITHUB_REPOSITORY, GITHUB_RUN_ID
for `push` without --base.
"""
import argparse, json, math, os, sys

from check.test_areas import ROOT, git
from ci.gate import format_failed, parse_failed
from ci.test_scope import no_tests, select

WORKFLOW = "ci.yml"
# the file of ci.py gate --failed, uploaded by ci.yml's summary job
FAILED_ARTIFACT = "ci-failed"
# push runs searched for the last one that tested something
RUNS = 30
# the branch ci.py gate --badges ends up on, with the times of the last whole run
TIMES_REF = "origin/badges"
# GitHub runs this many jobs of the organization at once, and this many of them on macOS
# (docs.github.com/en/actions/reference/limits, plan Team). More shards would wait in the queue
JOBS = 60
MAC_JOBS = 5
# the self-rebuild runs beside the shards
OTHER_JOBS = 1
# lit runs one test per core of a runner
CORES = {"mac-arm64": 3}
# a shard shorter than this is mostly setup
SHARD_MINUTES = 8


# the `name:` of ci.yml's summary job, and of ci-target.yml's build and test jobs
RESULTS_JOB = "Results"
BUILD_JOB = " / Build "
TEST_JOB = " / Test "


def tested(run_id):
    from ci.gh_api import jobs
    js = jobs(run_id)
    summary = [j for j in js if j["name"] == RESULTS_JOB]
    builds = [j for j in js if BUILD_JOB in j["name"]]
    lits = [j for j in js if TEST_JOB in j["name"]]
    return (bool(summary) and summary[0]["conclusion"] in ("success", "failure") and bool(builds) and bool(lits)
            and all(j["conclusion"] == "success" for j in builds)
            and all(j["conclusion"] in ("success", "failure") for j in lits))


def has_commit(sha):
    return git_ok("cat-file", "-e", f"{sha}^{{commit}}")


def git_ok(*args):
    import subprocess
    return subprocess.run(["git", "-C", ROOT, *args], capture_output=True).returncode == 0


def last_tested(branch):
    """(sha, run url, run id) of this branch's newest push run that tested something, or None."""
    from ci.gh_api import call, q
    runs = call("GET", f"actions/workflows/{WORKFLOW}/runs?branch={q(branch)}&event=push&per_page={RUNS}")
    me = os.environ.get("GITHUB_RUN_ID")
    for r in runs["workflow_runs"]:
        if str(r["id"]) == me or r["status"] != "completed" or r["conclusion"] not in ("success", "failure"):
            continue
        if tested(r["id"]):
            if not has_commit(r["head_sha"]):
                git_ok("fetch", "--no-tags", "--filter=blob:none", "origin", r["head_sha"])
            if has_commit(r["head_sha"]):
                return r["head_sha"], r["html_url"], r["id"]
    return None


def failed_in(run_id):
    """{test: targets} of the tests that failed in RUN_ID (ci.gate's BAD codes), or None when the
    run's ci-failed artifact and its lit results have all expired. No targets: the run did not say."""
    import io, zipfile
    from ci.gate import BAD
    from ci.gh_api import api, call
    arts, page = [], 1
    while True:
        r = call("GET", f"actions/runs/{run_id}/artifacts?per_page=100&page={page}")
        arts += r["artifacts"]
        if not r["artifacts"] or len(arts) >= r["total_count"]:
            break
        page += 1
    live = [x for x in arts if not x["expired"]]

    def members(art):
        with api(art["archive_download_url"], os.environ["GITHUB_TOKEN"]) as resp:
            z = zipfile.ZipFile(io.BytesIO(resp.read()))
        return [z.read(n) for n in z.namelist()]

    own = [x for x in live if x["name"] == FAILED_ARTIFACT]
    if own:
        # a run started again has one of each attempt
        text = b"".join(members(max(own, key=lambda x: x["created_at"]))).decode()
        return parse_failed(text)
    # a run from before ci-failed: its lit results, one artifact a shard
    shards = [x for x in live if x["name"].startswith("results-")]
    if not shards:
        return None
    names = {}
    for art in shards:
        target = art["name"].removeprefix("results-").rsplit("-", 1)[0]
        for data in members(art):
            if data.lstrip().startswith(b"{"):
                for t in json.loads(data).get("tests", []):
                    if t["code"] in BAD:
                        names.setdefault(t["name"].split(" :: ", 1)[-1], set()).add(target)
    return names


def base_failed(head, branch):
    """base-failed.txt's text: the failures of the last tested push of the branch HEAD goes to, or
    None when BRANCH is a release branch itself or no such run can be read."""
    if (branch or "").startswith("release/"):
        return None
    try:
        fp = fork_point(head, branch)
        base = fp and fp[1].removeprefix("origin/")
        run = base and last_tested(base)
        got = run and failed_in(run[2])
    except Exception as e:  # noqa: BLE001 (any API or archive error: the comment then says nothing of the base)
        print(f"the base branch's failures could not be read: {type(e).__name__}: {e}", file=sys.stderr)
        return None
    if got is None:
        return None
    return f"# {base} {run[1]}\n" + format_failed(got)


def fork_point(sha, branch):
    """(merge base, ref) with the nearest of origin/main and origin/release/*, other than BRANCH
    and any that already contains SHA; None when there is none."""
    best = None
    refs = git("for-each-ref", "--format=%(refname:short)", "refs/remotes/origin/main",
               "refs/remotes/origin/release/").split()
    # main only repeats a release branch, whose pushes are the ones that are tested
    for ref in sorted(refs, key=lambda r: r == "origin/main"):
        if ref == f"origin/{branch}" or git_ok("merge-base", "--is-ancestor", sha, ref):
            continue
        mb = git("merge-base", ref, sha).strip()
        n = int(git("rev-list", "--count", f"{mb}..{sha}"))
        if best is None or n < best[0]:
            best = (n, mb, ref)
    return best and best[1:]


def changed(base, head, direct):
    """(files, commits): every file a commit of merge-base(BASE, HEAD)..HEAD touched or the range
    changes; with DIRECT also every file that differs between BASE and HEAD (BASE was tested, so
    what a force push took away runs again too)."""
    mb = git("merge-base", base, head).strip()
    files = set(git("diff", "--name-only", "--no-renames", mb, head).splitlines())
    files |= set(git("log", "--format=", "--name-only", "--no-renames", f"{mb}..{head}").splitlines())
    if direct:
        files |= set(git("diff", "--name-only", "--no-renames", base, head).splitlines())
    return sorted(f for f in files if f), int(git("rev-list", "--count", f"{mb}..{head}"))


def shares(spec, count, total, full):
    out = {}
    for item in spec.split(","):
        t, n = item.split(":")
        n = int(n)
        out[t] = n if full else max(1, min(n, math.ceil(n * count / max(total, 1))))
    return out


def last_times(targets):
    """{target: text of its times file} of TIMES_REF, without the targets it has no file for."""
    names = {t: f"times-{t}.txt" for t in targets}
    if not git_ok("rev-parse", "--verify", "-q", TIMES_REF):
        return {}
    have = set(git("ls-tree", "--name-only", TIMES_REF).split())
    return {t: git("show", f"{TIMES_REF}:{n}") for t, n in names.items() if n in have}


def split(times, tests):
    """{target: shards} for TESTS (None: every test) from TIMES, {target: times file text}. The next
    shard always goes to the target whose shards run longest, until all are short or GitHub's limit
    is reached. A test with no time counts as the mean of its target."""
    minutes = {}
    for t, text in times.items():
        took = {n: float(s) for s, n in (l.split(maxsplit=1) for l in text.splitlines())}
        mean = sum(took.values()) / max(len(took), 1)
        minutes[t] = sum(took.values() if tests is None else (took.get(n, mean) for n in tests)) / 60 / CORES.get(t, 4)
    out = {t: 1 for t in times}
    for mac, room in ((True, MAC_JOBS), (False, JOBS - MAC_JOBS - OTHER_JOBS)):
        group = [t for t in times if t.startswith("mac-") == mac]
        while group and sum(out[t] for t in group) < room:
            t = max(group, key=lambda t: minutes[t] / out[t])
            if minutes[t] / out[t] <= SHARD_MINUTES:
                break
            out[t] += 1
    return out


def code(s):
    return f"`{s}`"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("event", choices=["push", "pr", "full"])
    ap.add_argument("--sha", help="push, full: the tested commit")
    ap.add_argument("--head", help="pr: the pull request's head")
    ap.add_argument("--base", help="pr: the pull request's base commit; push: the start of the range")
    ap.add_argument("--branch", help="push: the pushed branch")
    ap.add_argument("--carry", help="push with --base: the run whose failed tests run again (a local try)")
    ap.add_argument("--full", action="store_true", help="the whole suite whatever changed")
    ap.add_argument("--shards", required=True, help="TARGET:N,... for the whole suite")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()

    head = a.head if a.event == "pr" else a.sha
    files, why, carried, run_url = None, [], set(), ""
    if a.event == "pr":
        files, commits = changed(a.base, head, direct=False)
        since = ""
    elif a.event == "push":
        start = (a.base, None, a.carry) if a.base else last_tested(a.branch)
        fp = None if a.base else fork_point(head, a.branch)
        if start:
            files, commits = changed(start[0], head, direct=True)
            run = f" ([run]({start[1]}))" if start[1] else ""
            run_url = run
            since = f", for the changes since {code(start[0][:12])}{run}"
            if start[2]:
                # a failure must not drop out of the runs just because the next push
                # changes nothing it reads: unknown failures mean the whole suite
                try:
                    got = failed_in(start[2])
                except Exception as e:  # noqa: BLE001 (any API or archive error)
                    got, err = None, f"{type(e).__name__}: {e}"
                else:
                    err = "its ci-failed artifact and lit results have expired"
                if got is None:
                    why.append(f"the last tested push run's failed tests could not be read ({err})")
                else:
                    carried = set(got)
        if fp:
            own = changed(fp[0], head, direct=False)
            # a release branch's own pushes are what tests the commits main has
            if not start or (own[1] < commits and not a.branch.startswith("release/")):
                files, commits = own
                since = f", for the changes since {code(fp[1].removeprefix('origin/'))}"
        elif not start:
            why.append("no tested commit to compare with")
    else:
        why.append("started by hand")
    if a.full:
        why.append("requested")

    if files is not None and not why:
        # the tested commit's areas and tests, so a test the range adds has its row
        if git("rev-parse", "HEAD").strip() != head:
            # only on a runner: locally this would overwrite the checkout's own Tests/
            if os.environ.get("GITHUB_ACTIONS") != "true":
                sys.exit(f"ci.py scope: HEAD is not {head[:12]}; check it out first (CI checks out its Tests/)")
            git("checkout", head, "--", "Tests")
        s = select(files, strict=True)
    else:
        s = select([], strict=True)
        s["full"], s["why_full"] = True, why
    again, gone = [], []
    if carried and not s["full"]:
        have = set(s["tests"])
        for t in sorted(carried - have):
            (again if os.path.isfile(os.path.join(ROOT, "Tests", t)) else gone).append(t)
        s["tests"] = s["tests"] + again
    quiet = no_tests()
    full = s["full"]
    count = s["total"] if full else len(s["tests"])
    scope = "full" if full else "narrow" if count else "none"
    rebuild = full or any(not f.startswith("Tests/") and not any(r.fullmatch(f) for r in quiet) for f in files or [])
    sh = shares(a.shards, count, s["total"], full)
    times = last_times(sh)
    if set(times) == set(sh):
        sh = split(times, None if full else s["tests"])

    os.makedirs(a.out, exist_ok=True)
    for t, text in times.items():
        with open(os.path.join(a.out, f"times-{t}.txt"), "w", newline="\n") as f:
            f.write(text)
    with open(os.path.join(a.out, "changed.txt"), "w", newline="\n") as f:
        f.write("".join(f"{x}\n" for x in files or []))
    known = None if a.base and a.event == "push" else base_failed(head, a.branch)
    if known:
        with open(os.path.join(a.out, "base-failed.txt"), "w", newline="\n") as f:
            f.write(known)
    with open(os.path.join(a.out, "scope.txt"), "w", newline="\n") as f:
        f.write("Tests\n" if full else "".join(f"Tests/{t}\n" for t in s["tests"]))
    if full:
        lines = [f"Whole suite, {count} tests: " + "; ".join(s["why_full"][:6])
                 + (f"; and {len(s['why_full']) - 6} more" if len(s["why_full"]) > 6 else "")]
    elif count:
        lines = [f"{count} of {s['total']} tests{since}"]
        if s["areas"]:
            lines.append(f"Areas: {', '.join(map(code, s['areas']))} and their neighbors, {len(s['selected'])} in all")
        elif len(again) < count:
            lines.append("Changed tests and fixtures only")
        if again:
            shown = ", ".join(map(code, again[:20])) + (f" and {len(again) - 20} more" if len(again) > 20 else "")
            lines.append(f"Failed in the last run{run_url}: {shown}")
    else:
        lines = ["No test is affected"]
    if gone:
        lines.append("Failed in the last run, deleted since: " + ", ".join(map(code, gone[:20])))
    with open(os.path.join(a.out, "scope.md"), "w") as f:
        f.write("\n\n".join(lines) + "\n")

    out = {"run": "false" if scope == "none" else "true", "scope": scope, "count": count, "total": s["total"], "shards": json.dumps(sh, separators=(",", ":")),
           "targets": ",".join(f"{t}:{n}" for t, n in sh.items()), "expect": sum(sh.values()),
           "rebuild": "true" if rebuild else "false"}
    text = "".join(f"{k}={v}\n" for k, v in out.items())
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a") as f:
            f.write(text)
    print(text + "\n" + "\n\n".join(lines))
    return 0
