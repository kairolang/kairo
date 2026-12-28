"""Compares each function F_2 of a --print-ir text with its twin F_512.

closures.py <file>: a line per pair, whether both write as many closures, and
whether both are of one length, the digits of the numbers in them aside.
"""

import re
import sys

text = open(sys.argv[1], encoding="utf-8").read()


def body(name):
    """The text of the definition of function name, without its spaces."""
    for m in re.finditer(r"\b" + name + r"\s*\(", text):
        semi, brace = text.find(";", m.end()), text.find("{", m.end())
        if brace < 0 or 0 <= semi < brace:
            continue

        depth, i = 0, brace
        while True:
            depth += {"{": 1, "}": -1}.get(text[i], 0)
            i += 1
            if depth == 0:
                return re.sub(r"\s+|\d+", "", text[brace:i])

    return ""


seen = set()
for name in re.findall(r"\b([ac]_\w+)_2\s*\(", text):
    if name in seen:
        continue

    seen.add(name)
    few, many = body(name + "_2"), body(name + "_512")
    n = [len(re.findall(r"\[&?\][(<]", b)) for b in (few, many)]
    functions = "same functions" if n[0] == n[1] else f"{n[0]} functions and {n[1]}"
    print(name, functions + ",", "same text" if len(few) == len(many) else "more text")
