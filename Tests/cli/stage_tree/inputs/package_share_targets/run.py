"""Asks the packager about a share whose recipe has every target, and about one without two."""
import sys
from pathlib import Path

sys.path.insert(0, sys.argv[1])
from release import package as p  # noqa: E402
from sysroot import runtimes_recipe as r  # noqa: E402
from sysroot import inputs as ship  # noqa: E402

left_out = []
names = [t.name for t in r.all_targets(ship, missing=left_out)] + left_out
print("without header roots:", len(left_out), "of", len(names), "left out")
share = Path(sys.argv[2]) / "share"
(share / "runtimes-recipe").mkdir(parents=True)
for what, have in (("whole", names), ("short", [n for n in names if not n.startswith("s390x-")])):
    (share / "runtimes-recipe" / "index.toml").write_text(
        "[targets]\n" + "".join(f'"{n}" = {{ family = "x" }}\n' for n in have))
    try:
        p.check_share_targets(share)
        print(what, "accepted")
    except SystemExit:
        print(what, "refused")
