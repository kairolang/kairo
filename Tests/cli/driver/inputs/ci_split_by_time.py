"""The times ci.py gate writes, read back by ci.py scope to split a run. argv: the repository, a scratch folder"""
import json
import os
import subprocess
import sys

root, out = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
sys.path.insert(0, os.path.join(root, "Scripts"))
from ci import scope  # noqa: E402


def result(target, tests):
    with open(os.path.join(out, "res", f"{target}-1.json"), "w") as f:
        json.dump({"tests": [{"name": f"Kairo :: {n}", "code": c, "output": "", "elapsed": s} for n, c, s in tests]}, f)


os.makedirs(os.path.join(out, "res"))
hour = 3600.0
result("linux-x64", [("a/long.k", "PASS", 40 * hour), ("a/none.k", "UNSUPPORTED", None), ("a/short.k", "PASS", 0.5)])
result("win-x64", [("a/long.k", "PASS", 80 * hour), ("a/short.k", "XFAIL", 1.5)])
result("mac-arm64", [("a/long.k", "PASS", 20 * hour), ("a/short.k", "PASS", 0.25)])
subprocess.run([sys.executable, os.path.join(root, "Scripts", "ci.py"), "gate", os.path.join(out, "res"), "--badges",
                os.path.join(out, "badges"), "--targets", "linux-x64:1,win-x64:1,mac-arm64:1"],
               check=True, stdout=subprocess.DEVNULL)
times = {}
for t in ("linux-x64", "win-x64", "mac-arm64"):
    with open(os.path.join(out, "badges", f"times-{t}.txt")) as f:
        times[t] = f.read()
print(times["linux-x64"], end="")
whole = scope.split(times, None)
print("whole:", whole, "jobs at once:", sum(whole.values()) + scope.OTHER_JOBS)
print("one short test:", scope.split(times, ["a/short.k"]))
print("a new test counts as the mean:", scope.split(times, ["a/new.k"]) == whole)
