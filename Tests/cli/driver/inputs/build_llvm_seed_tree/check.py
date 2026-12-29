"""refuse_seed_tree: staging into the tree of the compiler in use is refused, any other tree is accepted."""
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, os.path.join(sys.argv[1], "Scripts"))
from llvm import host as b

root = Path(tempfile.mkdtemp())
for t in ("seed", "out"):
    (root / t / "bin").mkdir(parents=True)
    (root / t / "bin" / "kairo").touch()


def refused(seed_var, seed_tree, out_tree):
    os.environ.pop("KBLD_SEED", None)
    os.environ.pop("KAIRO_SEED", None)
    os.environ[seed_var] = str(root / seed_tree / "bin" / "kairo")
    b.OUT_LIB = root / out_tree / "lib"
    try:
        b.refuse_seed_tree()
    except SystemExit:
        return True
    return False


for var in ("KBLD_SEED", "KAIRO_SEED"):
    print(f"{var} same tree refused: {refused(var, 'seed', 'seed')}")
    print(f"{var} other tree refused: {refused(var, 'seed', 'out')}")
