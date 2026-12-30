#!/usr/bin/env python3
"""installer_key.py: release/package.py does not release an installer whose two halves do not name one
release public key."""
import contextlib, io, re, sys
from pathlib import Path

scripts, tmp = Path(sys.argv[1]).resolve(), Path(sys.argv[2])
sys.path.insert(0, str(scripts))
from release import package as pr

tree = pr.INSTALLER.read_text()


def keyed(sh: str, powershell: str) -> str:
    text, n = re.subn(r"(?m)^(KAIRO_PUBKEY=)'[^']*'", rf"\g<1>'{sh}'", tree)
    text, m = re.subn(r"(?m)^(\$KairoPublicKey = )'[^']*'", rf"\g<1>'{powershell}'", text)
    assert n == 1 and m == 1, (n, m)
    return text


key, other, placeholder = "RW" + "A" * 54, "RW" + "B" * 54, "REPLACE_WITH_RELEASE_PUBLIC_KEY"
assert pr.installer_key_problem(keyed(key, key)) is None
for pair in ((placeholder, placeholder), (key, placeholder), (placeholder, key), (key, other), (key[:-1], key[:-1])):
    assert pr.installer_key_problem(keyed(*pair)), pair
print("keys checked")

# packaging itself stops, before it writes anything
tmp.mkdir(parents=True)
pr.INSTALLER = tmp / "install-release"
pr.INSTALLER.write_text(keyed(placeholder, placeholder))
sys.argv = ["release.py package", "x86_64-linux-musl", "--out", str(tmp / "out")]
err = io.StringIO()
with contextlib.redirect_stdout(err), contextlib.redirect_stderr(err):
    try:
        pr.main()
    except SystemExit as e:
        err.write(str(e.code))
assert "holds no release public key" in err.getvalue() and not (tmp / "out").exists(), err.getvalue()
print("packaging refused")
