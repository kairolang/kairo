#!/usr/bin/env python3
"""Compare how two LLVM IR files pass values over the C functions they share.

usage: compare.py KAIRO.ll C.ll [--except NAME[,NAME]] [--expect N]

Compared by name: every C symbol [a-z]+_X declared or defined in both files, its convention and its
stdcall byte count included. For t_X, which takes a callback: each function handed to it must have
the signature of the C file's cb_X. For c_X, which calls through a pointer: its indirect calls must
have that signature too. Exits 1 on a difference, and when fewer than N names were compared.
"""
import argparse
import re
import sys

NAME = r'@(?:"(?:[^"\\]|\\[0-9A-Fa-f]{2})*"|[\w.$?@]+)'
PUBLIC = re.compile(r"^(?:\\01_)?([a-z]+_\w+?)(@\d+)?$")


def close(s, i):
    """The index past the bracket that s[i] opens."""
    depth = 0
    quoted = False
    for j in range(i, len(s)):
        c = s[j]
        if c == '"':
            quoted = not quoted
        elif quoted:
            continue
        elif c in "([{<":
            depth += 1
        elif c in ")]}>":
            depth -= 1
            if depth == 0:
                return j + 1
    sys.exit("compare.py: unbalanced: " + s[:120])


def split(s):
    out, start, depth, quoted = [], 0, 0, False
    for j, c in enumerate(s):
        if c == '"':
            quoted = not quoted
        elif not quoted:
            depth += (c in "([{<") - (c in ")]}>")
            if c == "," and depth == 0:
                out.append(s[start:j])
                start = j + 1
    return [p.strip() for p in out + [s[start:]] if p.strip()]


class Module:
    def __init__(self, path):
        with open(path) as f:
            self.lines = f.read().splitlines()
        self.types = {}
        self.sigs = {}
        for l in self.lines:
            m = re.match(r'(%(?:"[^"]*"|[\w.$]+)) = type (.*)', l)
            if m:
                self.types[m.group(1)] = m.group(2)
        layout = next(l for l in self.lines if l.startswith("target datalayout"))
        self.word = "i32" if "-p:32:32" in layout else "i64"
        for l in self.lines:
            if l.startswith(("define", "declare")):
                m = re.search(NAME + r"\(", l)
                if m.group(0).startswith("@llvm."):
                    continue
                end = close(l, m.end() - 1)
                self.sigs[m.group(0)[:-1]] = self.signature(l[:m.start()], l[m.end():end - 1])

    def leaves(self, t):
        """The scalars of a type, a struct and an array opened."""
        t = t.strip()
        if t.startswith("%"):
            return self.leaves(self.types[t])
        if t.startswith("<{"):
            t = t[1:-1]
        if t.startswith("{"):
            return [x for p in split(t[1:-1]) for x in self.leaves(p)]
        m = re.match(r"\[(\d+) x (.*)\]$", t)
        return self.leaves(m.group(2)) * int(m.group(1)) if m else [t]

    def size(self, t):
        """The bytes and the alignment of a type."""
        t = t.strip()
        if t.startswith("%"):
            return self.size(self.types[t])
        m = re.match(r"([\[<])(\d+) x (.*)[\]>]$", t)
        if m:
            n, al = self.size(m.group(3))
            return n * int(m.group(2)), (al if m.group(1) == "[" else n * int(m.group(2)))
        if t.startswith("{"):
            at, most = 0, 1
            for p in split(t[1:-1]):
                n, al = self.size(p)
                at, most = (at + al - 1) // al * al + n, max(most, al)
            return (at + most - 1) // most * most, most
        if t == "ptr":
            t = self.word
        n = {"half": 2, "float": 4, "double": 8}.get(t) or max(1, int(t[1:]) // 8)
        return n, n

    def stack(self, s):
        """A 32-bit x86 parameter as the 4-byte slots it takes; None for one in a register."""
        s = s.strip()
        if s == "..." or re.search(r"\b(sret|inreg)\b", s):
            return None
        m = re.search(r"\bbyval\(", s)
        t = s[m.end():close(s, m.end() - 1) - 1] if m else re.match(r"[<\[{].*[>\]}]|\S+", s).group(0)
        return (self.size(t)[0] + 3) // 4

    def params(self, s):
        out = []
        for p in split(s):
            slots = self.stack(p) if self.word == "i32" else None
            if slots is None:
                out.append(self.value(p))
            elif out and out[-1].startswith("slots "):
                out[-1] = f"slots {int(out[-1][6:]) + slots}"
            else:
                out.append(f"slots {slots}")
        return ", ".join(out)

    def value(self, s):
        """A parameter or a result: its type, and the attributes that say where it travels."""
        s = s.strip()
        if s == "...":
            return s
        m = re.match(r'%(?:"[^"]*"|[\w.$]+)|ptr|void|i\d+|float|double|half|x86_fp80|fp128', s)
        if m:
            t, rest = m.group(0), s[m.end():]
        else:
            end = close(s, 0)
            t, rest = s[:end], s[end:]
        if t.startswith(("%", "{")):
            t = "{" + ", ".join(self.leaves(t)) + "}"
        how = [w for w in ("sret", "byval", "inreg", "dead_on_return") if re.search(r"\b" + w + r"\b", rest)]
        if t == "ptr" and not how:
            return self.word
        if how and "inreg" != how[-1]:
            how += re.findall(r"\balign \d+", rest)
        return " ".join([t] + how)

    def signature(self, before, params):
        cc = " ".join(re.findall(r"\b(?:x86_\w+cc|\w+cc|cc \d+)\b", before))
        ty = r'(?:%(?:"[^"]*"|[\w.$]+)|ptr|void|i\d+|float|double|half|x86_fp80|fp128|[\[{<].*[\]}>])\s*$'
        return " ".join([cc, self.value(re.search(ty, before).group(0)),
                         "(" + self.params(params) + ")"]).strip()

    def public(self):
        out = {}
        for sym, sig in self.sigs.items():
            m = PUBLIC.match(sym[1:].strip('"'))
            if m:
                out[m.group(1)] = (m.group(2) or "") + " " + sig
        return out

    def bodies(self):
        name, body = None, []
        for l in self.lines:
            if l.startswith("define"):
                name, body = re.search(NAME + r"\(", l).group(0)[:-1], []
            elif l == "}" and name:
                yield name, body
                name = None
            elif name:
                body.append(l)

    def handed(self):
        """(X, signature) for each function a call hands to t_X."""
        for _, body in self.bodies():
            for l in body:
                m = re.search(r'\b(?:call|invoke)\b.*?@"?(?:\\01_)?t_(\w+?)(?:@\d+)?"?\(', l)
                if m:
                    for f in re.findall(NAME, l[m.end():close(l, m.end() - 1)]):
                        yield m.group(1), self.sigs[f]

    def through(self):
        """(X, signature) for each indirect call in a function whose name holds c_X."""
        for name, body in self.bodies():
            m = re.search(r"(?<![A-Za-z0-9])c_([A-Za-z0-9]+)", name)
            for l in body if m else ():
                c = re.search(r"\b(?:call|invoke)\b (.*?)%[\w.]+\(", l)
                if c:
                    end = close(l, c.end() - 1)
                    yield m.group(1), self.signature(c.group(1), l[c.end():end - 1])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("kairo")
    ap.add_argument("c")
    ap.add_argument("--except", dest="skip", default="")
    ap.add_argument("--expect", type=int, default=1)
    a = ap.parse_args()
    k, c = Module(a.kairo), Module(a.c)
    kp, cp = k.public(), c.public()
    skip = set(a.skip.split(",")) - {""}
    rows = [(n, kp[n], cp[n]) for n in sorted(kp.keys() & cp.keys())]
    want = {n[3:]: s for n, s in c.sigs.items() if n.startswith("@cb_")}
    want.update({n[3:]: s.split(" ", 1)[1] for n, s in cp.items() if n.startswith("cb_")})
    rows += [("t_" + x + " callback", s, want[x]) for x, s in k.handed()]
    rows += [("c_" + x + " call", s, want[x]) for x, s in k.through() if x in want]
    bad = [r for r in rows if r[1] != r[2] and r[0] not in skip]
    for n, x, y in bad:
        print(f"{n}:\n  kairo {x}\n  c     {y}")
    print(f"compared {len(rows)}, differ {len(bad)}")
    if len(rows) < a.expect:
        print(f"expected at least {a.expect} comparisons")
        return 1
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
