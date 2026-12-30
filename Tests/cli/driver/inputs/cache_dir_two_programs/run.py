"""Two programs, each with its own part.k, built at once with one --cache-dir.

    run.py --rounds N --dir DIR -- <kairo...>

Each round writes the programs a and b under DIR, starts both builds
together and runs what they made: each must exit with the number its own
part.k returns. After a round the cache directory holds part.o and no run's
private directory; after the last, a build that reuses what is there is
right too. Prints one line per round and exits 1 on the first failure.
"""
import argparse
import os
import shutil
import subprocess
import sys


def start(kairo, prog, number, cache):
    os.makedirs(prog, exist_ok=True)
    with open(os.path.join(prog, "part.k"), "w", encoding="utf-8") as f:
        f.write(f"pub fn number() -> i32 {{ return {number} }}\n")
    with open(os.path.join(prog, "main.k"), "w", encoding="utf-8") as f:
        f.write("import part\n\nfn main() -> i32 { return part::number() }\n")
    return subprocess.Popen(kairo + ["main.k", "-o", "prog.exe", "--cache-dir", cache],
                            cwd=prog, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, text=True)


def finish(build, prog, number):
    out, _ = build.communicate()
    if build.returncode != 0:
        return [f"{prog}: the build exited {build.returncode}: {out.strip()[-400:]}"]
    rc = subprocess.run([os.path.join(prog, "prog.exe")]).returncode
    return [] if rc == number else [f"{prog}: exited {rc}, not {number}"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--rounds", type=int, default=1)
    ap.add_argument("--dir", required=True)
    ap.add_argument("kairo", nargs=argparse.REMAINDER)
    a = ap.parse_args()
    kairo = a.kairo[1:] if a.kairo[:1] == ["--"] else a.kairo
    top = os.path.abspath(a.dir)
    shutil.rmtree(top, ignore_errors=True)
    cache = os.path.join(top, "cache")
    for r in range(a.rounds):
        progs = [(os.path.join(top, v), 10 + 2 * r + i) for i, v in enumerate("ab")]
        builds = [start(kairo, p, n, cache) for p, n in progs]
        bad = []
        for b, (p, n) in zip(builds, progs):
            bad += finish(b, p, n)
        if r == a.rounds - 1:
            p, n = progs[0]
            bad += finish(start(kairo, p, n, cache), p, n)
        names = os.listdir(cache)
        if not any(x.startswith("part") and x.endswith(".o") for x in names):
            bad.append(f"no part.o in the cache directory: {names}")
        left = [x for x in names if x.startswith("run.tmp-")]
        if left:
            bad.append(f"left behind: {left}")
        if bad:
            print(f"round {r}: FAIL")
            for b in bad:
                print("  " + b)
            return 1
        print(f"round {r}: ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
