"""Writes two targets' lit results and the base branch's failures into argv[1]."""
import json, pathlib, sys

out = pathlib.Path(sys.argv[1])
for target, failed in {"linux-x64": ("new", "old", "wider"), "win-x64": ("wider",)}.items():
    tests = [{"name": f"Kairo :: a/{n}.k", "code": "FAIL", "output": "x"} for n in failed]
    (out / "res" / f"{target}-1.json").write_text(json.dumps({"tests": tests}))
(out / "base.txt").write_text("# release/9.9.x https://example.invalid/run\na/old.k\tlinux-x64\na/wider.k\tlinux-x64\n")
