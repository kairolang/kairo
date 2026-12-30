"""Judge lit JSON results (`lit -o`) and write the run's reports.

FAIL, UNRESOLVED and TIMEOUT fail the gate. XPASS does not: it is reported as a
warning because the test's XFAIL line is stale and has to be dropped.

    ci.py gate RESULTS... [--expect N] [--needs JSON] [--sha SHA] [--scope FILE]
                       [--comment FILE] [--report FILE] [--failed FILE]
                       [--base-failed FILE]
                       [--badges DIR --targets T:N,...]

Each RESULTS is a lit JSON file, or a directory searched for `*.json`; a file is
named <target>-<shard>.json. Fewer than N result files fail the gate (a shard
that never reported must not read as green). NEEDS is the summary job's `needs`
context: a job other than trigger that neither succeeded nor was skipped fails
it too.

--comment writes the short form a pull request shows (the counts per target,
each failed test with the end of its output); --report the
long form, every failure's whole output as `lit -v` prints it, for the run's
summary page. SCOPE (the scope.md of ci.py scope) says which tests ran and why.
--failed writes the name and the targets of every test that failed, one a line
after a `#` header line; ci.py scope runs them again in the next push run.

--base-failed names the base-failed.txt of ci.py scope, the same lines for the branch
the change goes to: a test that failed there on every target it fails on here is
listed apart. It fails the gate all the same.

With --badges DIR --targets T:N,..., it also writes the badges, each as NAME.svg
and as a shields.io endpoint file NAME.json: one per target, "tests" for all of
them, and "self-rebuild" from NEEDS. A target with fewer than N result files
says so instead of showing a partial count as a result. Beside them it writes
times-TARGET.txt, the time of each test on that target: ci.py scope reads the
published ones to split the next run.
"""
import argparse, html, json, os, re, sys

BAD = {"FAIL", "UNRESOLVED", "TIMEOUT"}
# as ci.yml's target jobs are named
LABELS = {"linux-x64": "Linux x64", "linux-arm64": "Linux arm64", "win-x64": "Windows x64",
          "win-arm64": "Windows arm64", "mac-arm64": "macOS arm64"}
# the comment's limits: GitHub refuses a body over 65536 characters. Whole entries are added
# while they fit; the failures after that are listed by name only
COMMENT_MAX = 60000
TAIL_LINES = 30
TAIL_CHARS = 2500
LISTED = 100
# the step summary's limit is 1 MiB
REPORT_MAX = 900_000


def format_failed(fails):
    return "".join(f"{n}\t{','.join(sorted(fails[n]))}\n" for n in sorted(fails))


def parse_failed(text):
    """{test: targets} of a --failed file; a line without targets gives an empty set."""
    rows = (l.split("\t") for l in text.splitlines() if l and not l.startswith("#"))
    return {r[0]: {t for t in "".join(r[1:]).split(",") if t} for r in rows}


def known_in(base, name, entries):
    """Whether BASE has NAME failing on every target of ENTRIES (or does not say on which)."""
    return name in base and (not base[name] or {t for t, _, _ in entries} <= base[name])


def badge(label, counts, files, want):
    """A badge for one set of results, as a shields.io endpoint document."""
    bad = sum(counts.get(c, 0) for c in BAD)
    passed = counts.get("PASS", 0) + counts.get("XFAIL", 0) + counts.get("XPASS", 0)
    if files == 0:
        msg, color = "no results", "lightgrey"
    elif files < want:
        msg, color = f"incomplete: {files}/{want} shards", "orange"
    elif bad:
        msg, color = f"{passed} passed, {bad} failed", "red"
    else:
        msg, color = f"{passed} passed", "brightgreen"
    return {"schemaVersion": 1, "label": label, "message": msg, "color": color}


# advance widths of Verdana at 11 px; any other character counts as 7
WIDTHS = {c: w for w, cs in ((3, "ijl"), (4, " ,.Ift"), (5, "-/:rJ"), (6, "ckszLvxy"), (9, "MwOQ"), (11, "mW")) for c in cs}
COLORS = {"brightgreen": "#4b0", "red": "#dd4343", "orange": "#fe7d37", "lightgrey": "#9f9f9f"}


def badge_svg(b):
    """The badge B as a picture. The README shows it from the badges branch, so no other site has to answer."""
    left, right = (sum(WIDTHS.get(c, 7) for c in b[k]) for k in ("label", "message"))
    a, w = left + 10, left + right + 20
    text = ""
    for x, n, s in ((5, left, b["label"]), (a + 5, right, b["message"])):
        for y, fill in ((15, "#010101\" fill-opacity=\".3"), (14, "#fff")):
            text += f'<text x="{x}" y="{y}" textLength="{n}" fill="{fill}">{html.escape(s)}</text>'
    name = html.escape(f"{b['label']}: {b['message']}")
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="20" role="img" aria-label="{name}">'
            f'<title>{name}</title><clipPath id="r"><rect width="{w}" height="20" rx="3"/></clipPath>'
            '<linearGradient id="s" x2="0" y2="100%"><stop offset="0" stop-color="#bbb" stop-opacity=".1"/>'
            '<stop offset="1" stop-opacity=".1"/></linearGradient><g clip-path="url(#r)">'
            f'<rect width="{a}" height="20" fill="#555"/>'
            f'<rect x="{a}" width="{w - a}" height="20" fill="{COLORS[b["color"]]}"/>'
            f'<rect width="{w}" height="20" fill="url(#s)"/></g>'
            f'<g font-family="Verdana,Geneva,DejaVu Sans,sans-serif" font-size="11">{text}</g></svg>\n')


def write_badge(out, name, b):
    with open(os.path.join(out, name + ".json"), "w") as fh:
        json.dump(b, fh)
    with open(os.path.join(out, name + ".svg"), "w") as fh:
        fh.write(badge_svg(b))


def collect(paths):
    files = []
    for p in paths:
        if os.path.isdir(p):
            for root, _, names in os.walk(p):
                files += [os.path.join(root, n) for n in names if n.endswith(".json")]
        else:
            files.append(p)
    return sorted(files)


def target_of(path):
    return os.path.basename(path)[:-len(".json")].rsplit("-", 1)[0]


def load(files):
    """{target: {"files": n, "counts": {code: n}, "tests": [(code, name, output)], "times": {name: seconds}}}"""
    per = {}
    for f in files:
        t = per.setdefault(target_of(f), {"files": 0, "counts": {}, "tests": [], "times": {}})
        t["files"] += 1
        for test in json.load(open(f)).get("tests", []):
            c = test["code"]
            t["counts"][c] = t["counts"].get(c, 0) + 1
            name = test["name"].split(" :: ", 1)[-1]
            t["tests"].append((c, name, test.get("output") or ""))
            if test.get("elapsed"):
                t["times"][name] = test["elapsed"]
    return per


def fence(text):
    """A code fence longer than any backtick run in TEXT, so the output cannot close it."""
    longest = max((len(m) for m in re.findall(r"`+", text)), default=0)
    return "`" * max(3, longest + 1)


def block(text):
    f = fence(text)
    return f"{f}text\n{text.rstrip()}\n{f}"


def tail(text):
    lines = text.rstrip().splitlines()
    cut = lines[-TAIL_LINES:]
    out = "\n".join(cut)
    if len(out) > TAIL_CHARS:
        out = out[-TAIL_CHARS:]
    if len(cut) < len(lines) or len(out) < len("\n".join(cut)):
        out = "...\n" + out
    return out


def label(t):
    return LABELS.get(t, t)


def judge(per, expect, needs):
    """(failures, xpass, bad jobs, missing): failures {name: [(target, code, output)]}."""
    fails, xpass = {}, {}
    for t, d in sorted(per.items()):
        for c, name, out in d["tests"]:
            if c in BAD:
                fails.setdefault(name, []).append((t, c, out))
            elif c == "XPASS":
                xpass.setdefault(name, []).append(t)
    jobs = [(n, j["result"]) for n, j in (needs or {}).items()
            if n != "trigger" and j["result"] not in ("success", "skipped")]
    missing = max(0, expect - sum(d["files"] for d in per.values()))
    return fails, xpass, jobs, missing


def table(per, targets):
    order = list(targets) or sorted(per)
    rows = ["| Target | Passed | Failed | Expected to fail | Unsupported |", "| --- | ---: | ---: | ---: | ---: |"]
    for t in order:
        d = per.get(t)
        if d is None:
            rows.append(f"| {label(t)} | no results | | | |")
            continue
        c = d["counts"]
        failed = sum(c.get(k, 0) for k in BAD)
        rows.append(f"| {label(t)} | {c.get('PASS', 0) + c.get('FLAKYPASS', 0) + c.get('XPASS', 0)} | {failed} | "
                    f"{c.get('XFAIL', 0)} | {c.get('UNSUPPORTED', 0)} |")
    return "\n".join(rows)


def headline(sha, fails, jobs, missing, old=0, base="", run_url=""):
    at = f" on `{sha[:12]}`" if sha else ""
    ci = f"[CI]({run_url})" if run_url else "CI"
    if fails:
        n = len(fails)
        also = f", {'all' if old == n else old} of them on `{base}` too" if old else ""
        return f"### {ci}{at}: {n} test{'s' if n != 1 else ''} failed{also}"
    if jobs or missing:
        return f"### {ci}{at}: failed"
    return f"### {ci}{at}: passed"


def problems(per, jobs, missing, expect):
    out = []
    # a target with failed tests is in the table
    other = [(n, r) for n, r in jobs if not any(per.get(n, {"counts": {}})["counts"].get(c) for c in BAD)]
    if other:
        out.append("Failed jobs: " + ", ".join(f"`{n}`" + ("" if r == "failure" else f" ({r})") for n, r in other))
    if missing:
        out.append(f"No results from {missing} of {expect} shards")
    return out


def where(entries):
    return ", ".join(label(t) for t, _, _ in entries)


def comment(per, targets, sha, scope, fails, xpass, jobs, missing, expect, run_url, base=("", "", {})):
    old = {n for n, e in fails.items() if known_in(base[2], n, e)}
    parts = [headline(sha, fails, jobs, missing, len(old), base[0], run_url)]
    if scope:
        parts.append(scope.strip())
    parts.append(table(per, targets))
    parts += problems(per, jobs, missing, expect)
    end = []
    if xpass:
        end.append("Passed while marked XFAIL:\n"
                   + "\n".join(f"- `{n}`: {', '.join(label(t) for t in ts)}" for n, ts in sorted(xpass.items())[:LISTED]))
    if old:
        end.insert(0, f"Failed in the [last run of `{base[0]}`]({base[1]}) too:\n"
                   + "\n".join(f"- `{n}`: {where(fails[n])}" for n in sorted(old)[:LISTED])
                   + (f"\n- and {len(old) - LISTED} more" if len(old) > LISTED else ""))
    names = sorted(set(fails) - old)
    if names:
        parts.append(("New failures" if old else "Failed tests") + ":")
        listed = "\n".join(f"- `{n}`: {where(fails[n])}" for n in names[:LISTED])
        room = COMMENT_MAX - sum(len(p) + 2 for p in parts + end) - len(listed) - 200
        shown = 0
        for name in names:
            entry = (f"<details>\n<summary><code>{html.escape(name)}</code>: {where(fails[name])}</summary>\n\n"
                     f"{block(tail(fails[name][0][2]))}\n\n</details>")
            if len(entry) + 2 > room:
                break
            parts.append(entry)
            room -= len(entry) + 2
            shown += 1
        rest = names[shown:]
        if rest:
            parts.append("Also failed:\n" + "\n".join(f"- `{n}`: {where(fails[n])}" for n in rest[:LISTED])
                         + (f"\n- and {len(rest) - LISTED} more" if len(rest) > LISTED else ""))
    return "\n\n".join(parts + end) + "\n"


def report(per, targets, sha, scope, fails, xpass, jobs, missing, expect):
    parts = [headline(sha, fails, jobs, missing)]
    if scope:
        parts.append(scope.strip())
    parts.append(table(per, targets))
    parts += problems(per, jobs, missing, expect)
    for name in sorted(fails):
        for t, c, out in fails[name]:
            parts.append(f"#### `{name}` on {label(t)}: {c}\n\n{block(out or '(no output)')}")
    if xpass:
        parts.append("#### Passed while marked XFAIL\n\n"
                     + "\n".join(f"- `{n}`: {', '.join(label(t) for t in ts)}" for n, ts in sorted(xpass.items())))
    text = "\n\n".join(parts) + "\n"
    if len(text) > REPORT_MAX:
        text = text[:REPORT_MAX] + "\n\n(cut; the rest is in the `ci-report` artifact)\n"
    return text


def write_badges(out, per, targets, needs):
    os.makedirs(out, exist_ok=True)
    total, nfiles = {}, 0
    for t, want in targets.items():
        d = per.get(t, {"counts": {}, "files": 0})
        for c, n in d["counts"].items():
            total[c] = total.get(c, 0) + n
        nfiles += d["files"]
        write_badge(out, t, badge(label(t), d["counts"], d["files"], want))
        if d.get("times") and d["files"] == want:
            with open(os.path.join(out, f"times-{t}.txt"), "w", newline="\n") as fh:
                fh.writelines(f"{s:.2f} {n}\n" for n, s in sorted(d["times"].items()))
    write_badge(out, "tests", badge("tests", total, nfiles, sum(targets.values())))
    r = (needs or {}).get("self-rebuild", {}).get("result")
    if r:
        msg, color = {"success": ("fixed point", "brightgreen"), "failure": ("failed", "red")}.get(r, (r, "lightgrey"))
        write_badge(out, "self-rebuild", {"schemaVersion": 1, "label": "self-rebuild", "message": msg, "color": color})


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="+")
    ap.add_argument("--expect", type=int, default=0, help="minimum number of result files")
    ap.add_argument("--needs", help="toJSON(needs) of the summary job")
    ap.add_argument("--sha", default="", help="the tested commit")
    ap.add_argument("--scope", help="the scope.md of ci.py scope")
    ap.add_argument("--comment", help="write the pull request's comment here")
    ap.add_argument("--report", help="write the long report here")
    ap.add_argument("--failed", help="write the failed tests' names here (carried by ci.py scope)")
    ap.add_argument("--base-failed", help="the base-failed.txt of ci.py scope")
    ap.add_argument("--badges", help="write the badges to this directory")
    ap.add_argument("--targets", default="", help="target:shards,...")
    a = ap.parse_args()

    targets = {t: int(n) for t, n in (x.split(":") for x in a.targets.split(",") if x)}
    needs = json.loads(a.needs) if a.needs else None
    per = load(collect(a.paths))
    fails, xpass, jobs, missing = judge(per, a.expect, needs)
    if a.badges:
        write_badges(a.badges, per, targets, needs)

    for name in sorted(fails):
        for t, c, _ in fails[name]:
            print(f"::error title={c}::{name} ({label(t)})")
    for name in sorted(xpass):
        print(f"::warning title=XPASS::{name}: drop its XFAIL line")
    for n, r in jobs:
        print(f"::error title={n}::{r}")
    if missing:
        print(f"::error title=missing results::{missing} of {a.expect} shards")

    scope = open(a.scope).read() if a.scope and os.path.exists(a.scope) else ""
    e = os.environ
    run_url = (f"{e['GITHUB_SERVER_URL']}/{e['GITHUB_REPOSITORY']}/actions/runs/{e['GITHUB_RUN_ID']}"
               if "GITHUB_RUN_ID" in e else "")
    base = ("", "", {})
    if a.base_failed and os.path.exists(a.base_failed):
        text = open(a.base_failed).read()
        base = (*text.splitlines()[0].split()[1:3], parse_failed(text))
    short = comment(per, targets, a.sha, scope, fails, xpass, jobs, missing, a.expect, run_url, base)
    if a.comment:
        with open(a.comment, "w") as fh:
            fh.write(short)
    if a.report:
        with open(a.report, "w") as fh:
            fh.write(report(per, targets, a.sha, scope, fails, xpass, jobs, missing, a.expect))
    if a.failed:
        # the header keeps the file non-empty: a run with no failures still uploads one
        with open(a.failed, "w", newline="\n") as fh:
            fh.write(f"# failed tests of {a.sha or 'this run'}\n"
                     + format_failed({n: {t for t, _, _ in e} for n, e in fails.items()}))
    print(short)
    return 1 if fails or jobs or missing else 0
