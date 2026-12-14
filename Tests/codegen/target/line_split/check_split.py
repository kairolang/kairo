"""Checks the objects of one `@set_file_target` file, from --emit=llvm-ir.

usage: check_split.py <dir> <module> <line features> <key tag>

<module>.ll is the line object, <module>.companion.ll its companion and
<module>.companion-<tag>.ll its keyed companion. A symbol other files
share must never be defined with the line's features: the linker may pick
any copy of it, and a baseline caller would then run line code.
  - the line object defines no shared symbol that a companion defines, and
    no load-time constructor;
  - the companion defines nothing with a line feature;
  - the keyed companion defines only `.kl.<tag>` copies, weak_odr and
    hidden, built with the key and without the rest of the line.
"""
import glob
import os
import re
import sys

DEFINE = re.compile(r'^define\s+(.*?)@("?)([^"(\s]+)\2\(.*\)\s*(.*)\{\s*$')
ATTRS = re.compile(r'^attributes #(\d+) = \{(.*)\}\s*$')
LOCAL = ("internal", "private", "available_externally")


def load(path):
    defs = []
    groups = {}
    ctors = False
    for line in open(path, encoding="utf-8"):
        m = DEFINE.match(line)
        if m:
            words = m.group(1).split()
            gid = re.search(r"#(\d+)", m.group(4))
            defs.append((m.group(3), words, gid.group(1) if gid else None))
            continue
        m = ATTRS.match(line)
        if m:
            f = re.search(r'"target-features"="([^"]*)"', m.group(2))
            groups[m.group(1)] = f.group(1).split(",") if f else []
        if line.startswith("@llvm.global_ctors"):
            ctors = True
    return defs, groups, ctors


def shared(words):
    return not any(w in LOCAL for w in words)


def main():
    d, mod, feats, tag = sys.argv[1:5]
    line_feats = ["+" + f for f in feats.split(",")]
    key_feats = ["+" + f for f in tag.split("_")]

    def one(suffix):
        found = [p for p in glob.glob(os.path.join(d, "*" + mod + suffix + ".ll"))
                 if (suffix or ".companion" not in os.path.basename(p))]
        if len(found) != 1:
            sys.exit(f"want one {mod}{suffix}.ll in {d}, have {found}")
        return load(found[0])

    bad = []
    l_defs, _, l_ctors = one("")
    k_defs, k_groups, _ = one(".companion")
    kk_defs, kk_groups, _ = one(".companion-" + tag)

    if l_ctors:
        bad.append("line object has llvm.global_ctors")
    k_names = {n for n, w, _ in k_defs} | {n for n, w, _ in kk_defs}
    for n, w, _ in l_defs:
        if shared(w) and n in k_names:
            bad.append(f"line object defines {n}, which a companion defines")

    for n, w, g in k_defs:
        have = k_groups.get(g, [])
        hit = [f for f in line_feats if f in have]
        if hit:
            bad.append(f"companion defines {n} with {hit}")

    if not kk_defs:
        bad.append("keyed companion defines nothing")
    for n, w, g in kk_defs:
        have = kk_groups.get(g, [])
        if not n.endswith(".kl." + tag):
            bad.append(f"keyed companion defines {n}, not a .kl.{tag} copy")
        if "weak_odr" not in w or "hidden" not in w:
            bad.append(f"keyed companion's {n} is {' '.join(w)}")
        if any(f not in have for f in key_feats):
            bad.append(f"keyed companion's {n} lacks the key {key_feats}")
        extra = [f for f in line_feats if f in have and f not in key_feats]
        if extra:
            bad.append(f"keyed companion's {n} has {extra}")

    for b in bad:
        print("FAIL:", b)
    if bad:
        sys.exit(1)
    print(f"ok {len(l_defs)} {len(k_defs)} {len(kk_defs)}")


main()
