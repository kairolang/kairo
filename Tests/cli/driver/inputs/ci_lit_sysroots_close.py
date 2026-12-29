"""lit_sysroots.py with an archive that a test makes and a decompressor that a test names.

    ci_lit_sysroots_close.py DIR

Windows deletes no file that a process holds open, so the archive may go only after the
decompressor has ended, or after the module's file is closed. Prints one line per way."""
import io, os, shutil, sys, tarfile, types

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../../../Scripts"))
from ci import lit_sysroots
from common import sha256

base = os.path.abspath(sys.argv[1])
bin_dir, marker, archive = (os.path.join(base, n) for n in ("bin", "ended", "made.tar"))
os.makedirs(bin_dir)
with tarfile.open(archive, "w") as tar:
    info = tarfile.TarInfo("one-root/lib/a.txt")
    info.size = 5
    tar.addfile(info, io.BytesIO(b"hello"))
with open(os.path.join(base, "sums"), "w") as f:
    f.write(f"{sha256(archive)}  roots.tar.zst\n")

lit_sysroots.download = lambda repo, tag, name, token, dest: shutil.copyfile(archive, dest)
os.environ.update(GH_TOKEN="none", RUNNER_TEMP=base, PATH=bin_dir)
remove = os.remove


def run(way, free):
    """Unpacks into DIR/<way>; `free` says at the removal whether nothing holds the archive."""
    seen = []
    os.remove = lambda path: (seen.append(free()), remove(path))
    into = os.path.join(base, way)
    sys.argv = ["lit-sysroots", "--repo", "o/n", "--tag", "t", "--archive", "roots.tar.zst",
                "--sums", os.path.join(base, "sums"), "--into", into]
    try:
        lit_sysroots.main()
    except SystemExit as e:
        print(f"{way}: refused: {e}")
        return
    finally:
        os.remove = remove
    text = open(os.path.join(into, "one-root/lib/a.txt")).read()
    print(f"{way}: {text}, {'free' if seen == [True] else 'still held'} at the removal")


opened = []


class Module(types.ModuleType):
    class ZstdDecompressor:
        def __init__(self, max_window_size):
            pass

        def stream_reader(self, f):
            opened.append(f)
            return f


sys.modules["zstandard"] = Module("zstandard")
run("module", lambda: opened[0].closed)

# The tool closes its output, then goes on for a second. Windows starts no script by the name zstd
if os.name != "nt":
    tool = os.path.join(bin_dir, "zstd")
    body = f"""#!{sys.executable}
import os, sys, time
os.write(1, open(sys.argv[2], "rb").read())
os.close(1)
time.sleep(1)
open({marker!r}, "w").close()
"""
    with open(tool, "w") as f:
        f.write(body + "os._exit(0)\n")
    os.chmod(tool, 0o755)
    run("tool", lambda: os.path.exists(marker))
    with open(tool, "w") as f:
        f.write(body + "os._exit(3)\n")
    run("failing", lambda: True)
