# Gives the Kairo object FILE the ABI number 9 in place of its compiler's, in the
# number record and in the object cache's record.
import re
import sys

path = sys.argv[1]
with open(path, "rb") as f:
    data = f.read()
data, n = re.subn(rb"(?<=\x7fKABI\x03)[^\x00\x09]", b"\x09", data)
assert n == 1, "%s: %d number records" % (path, n)
with open(path, "wb") as f:
    f.write(re.sub(rb"(?<=\n)abi [0-9](?=\n)", b"abi 9", data))
