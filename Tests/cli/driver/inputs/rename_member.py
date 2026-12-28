# Renames the member NAME.o of each archive given to a name in Shift-JIS, which
# is not UTF-8. A file of that name cannot be made on every host.
import sys

for path in sys.argv[1:]:
    with open(path, "rb") as f:
        data = f.read()
    assert data.count(b"NAME.o/") == 1, path
    with open(path, "wb") as f:
        f.write(data.replace(b"NAME.o/", b"\x83\x65\x83\x58.o/"))
