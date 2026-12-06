#!/usr/bin/env python3
"""Makes the repository's labels match .github/labels.toml and the areas of Tests/areas.toml
(labels.yml).

    sync_labels.py [--apply] [--file PATH]

Without --apply it prints the plan and changes nothing. What each entry of the
file does is described at the top of the file.

Environment: GITHUB_TOKEN (issues: write and pull-requests: write for
--apply), GITHUB_REPOSITORY.
"""
import argparse, os, re, sys, tomllib

from gh_api import call, paged, q

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from check_test_areas import load_table  # noqa: E402

DESCRIPTION_MAX = 100


def load(path):
    """(labels, retired) from the file; refuses one that would do two things to one name."""
    with open(path, "rb") as f:
        d = tomllib.load(f)
    labels, retired, errors, seen = d.get("label", []), d.get("retired", []), [], {}
    if "areas" in d:
        labels = labels + [{"name": a["id"], "color": d["areas"]["color"], "description": a.get("title", "")}
                           for a in load_table()]

    def claim(name, what):
        k = name.lower()
        if k in seen:
            errors.append(f"{name!r} is both {seen[k]} and {what}")
        seen[k] = what

    for l in labels:
        name = l.get("name", "")
        claim(name, f"label {name!r}")
        if not re.fullmatch(r"[0-9a-fA-F]{6}", l.get("color", "")):
            errors.append(f"{name!r}: color must be 6 hex digits")
        if len(l.get("description", "")) > DESCRIPTION_MAX:
            errors.append(f"{name!r}: description over {DESCRIPTION_MAX} characters")
        for a in l.get("aliases", []):
            claim(a, f"an alias of {name!r}")
    for r in retired:
        claim(r, "retired")
    if errors:
        sys.exit("labels.toml: " + "; ".join(errors))
    return labels, retired


def plan(labels, retired, existing):
    """(steps, others): steps are (verb, args, line); others are labels the file does not name."""
    have = {l["name"].lower(): l for l in existing}
    steps = []
    for l in labels:
        name, color = l["name"], l["color"].lower()
        desc = l.get("description", "")
        want = {"color": color, "description": desc}
        cur = have.get(name.lower())
        aliases = [have[a.lower()] for a in l.get("aliases", []) if a.lower() in have]
        if cur is None and aliases:
            cur = aliases.pop(0)
            steps.append(("PATCH", (f"labels/{q(cur['name'])}", {"new_name": name, **want}),
                          f"rename  {cur['name']!r} -> {name!r}"))
        elif cur is None:
            steps.append(("POST", ("labels", {"name": name, **want}), f"create  {name!r}"))
        elif (cur["name"], cur["color"].lower(), cur.get("description") or "") != (name, color, desc):
            steps.append(("PATCH", (f"labels/{q(cur['name'])}", {"new_name": name, **want}),
                          f"update  {name!r}" + (f" (was {cur['name']!r})" if cur["name"] != name else "")))
        for a in aliases:
            steps.append(("MERGE", (a["name"], name), f"merge   {a['name']!r} into {name!r}"))
    for r in retired:
        if r.lower() in have:
            steps.append(("DELETE", (have[r.lower()]["name"],), f"delete  {have[r.lower()]['name']!r}"))
    named = {n.lower() for l in labels for n in [l["name"], *l.get("aliases", [])]} | {r.lower() for r in retired}
    others = [l["name"] for l in existing if l["name"].lower() not in named]
    return steps, others


def uses(name):
    """Issues and pull requests carrying the label."""
    return paged(f"issues?state=all&labels={q(name)}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--apply", action="store_true", help="make the changes; without it only the plan is printed")
    ap.add_argument("--file", default=".github/labels.toml")
    a = ap.parse_args()
    labels, retired = load(a.file)
    steps, others = plan(labels, retired, paged("labels"))
    for verb, args, line in steps:
        if verb in ("MERGE", "DELETE"):
            items = uses(args[0])
            line += f" ({len(items)} issues and pull requests)"
        print(line)
        if not a.apply:
            continue
        if verb == "MERGE":
            for it in items:
                call("POST", f"issues/{it['number']}/labels", {"labels": [args[1]]})
            call("DELETE", f"labels/{q(args[0])}")
        elif verb == "DELETE":
            call("DELETE", f"labels/{q(args[0])}")
        else:
            call(verb, *args)
    for o in others:
        print(f"::warning::label {o!r} is not in {a.file}; left alone")
    if not steps:
        print("labels match")
    elif not a.apply:
        print(f"{len(steps)} changes; run with --apply to make them")
    return 0


if __name__ == "__main__":
    sys.exit(main())
