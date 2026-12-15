#!/usr/bin/env python3
"""Check that every arena-built class owning heap memory has its destructor run.

An arena reset frees blocks and runs no destructor. A node (or a registry
entry) built in an arena that holds a string, a [T], a map or a member
with a destructor leaks that memory on every reset, once per edit in the
language server, unless its destructor is registered with the arena's
ArenaCleanups. ArenaCleanups::make, which every node allocator calls,
registers it for a class that derives HeapOwner (Memory/ArenaCleanups.k).
Nothing in the language ties the two together: a string field added to a
node that does not derive HeapOwner compiles and leaks. This script is
the enforcement.

It reads every class of Compiler/ (fields, bases, an `op finally`), decides
which types own heap memory, and fails when

  - a class of the AST node files (the list check_ast_serializer.py reads)
    or an arena-built registry class owns heap memory, through a field of
    its own or of a base or mixin, and neither it nor a base derives
    HeapOwner;
  - a FrozenList field holds owning elements and nothing in Compiler/
    freezes it with from_vec_owned, the freeze that registers them;
  - an `alloc_init<T>` places a T that owns heap memory in an arena and T
    derives no HeapOwner (a string built that way is never destroyed).

Deliberate exceptions are in ALLOW, each with its reason.

Usage:  python3 Scripts/check_arena_owning.py [repo root]   (exit 1 on a miss)
"""

import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from check_ast_serializer import CLASS_RE, NODE_FILES, strip_comment  # noqa: E402

# Arena-built classes outside the node files, by file under Compiler/AST.
EXTRA = {
    "Context/InstantiationRegistry.k": ["InstanceEntry", "ConformanceRow"],
}

# Classes that own heap memory and derive no HeapOwner, and why that is right.
ALLOW = {
    "ExtensionGate": "built by ASTContext::alloc_init_cleanup, which registers any type's destructor",
    "BuiltinInfo": "a row of the builtin table, a heap vector; never built in an arena",
}

# Generic types that hold no heap memory of their own whatever they hold:
# a view into an arena (FrozenList), a list bound to the node's arena
# (ArenaList, set_allocator at create), a bit set.
NON_OWNING_GENERICS = {"FrozenList", "ArenaList", "FlagSet", "ConstPtr", "Atomic"}

OWNING_FOREIGN = re.compile(
    r"^(cxx::std|libcxx|std|llvm)::(vector|string|basic_string|map|set|unordered_map|"
    r"unordered_set|unique_ptr|shared_ptr|function|SmallVector|SmallString|DenseMap|"
    r"DenseSet|MapVector|StringMap|SmallPtrSet|SmallSetVector|SetVector)\b")

FIELD_RE = re.compile(r"^\s*(?:pub\s+|priv\s+|prot\s+)?(?:static\s+)?var\s+(\w+)\s*:\s*(.+?)\s*(?:=.*)?$")
FINALLY_RE = re.compile(r"\bfn\s+op\s+finally\b")


class Cls:
    def __init__(self, name, generic, bases, rel, line):
        self.name = name          # qualified within its file (Outer::Inner)
        self.generic = generic
        self.bases = bases        # base type spellings, as written
        self.rel = rel
        self.line = line
        self.fields = []          # (name, type, line)
        self.finally_ = False


def split_top(text, sep):
    """`text` split at `sep` outside <>, (), [] and {}."""
    out, depth, cur = [], 0, ""
    for ch in text:
        if ch in "<([{":
            depth += 1
        elif ch in ">)]}":
            depth -= 1
        if ch == sep and depth == 0:
            out.append(cur)
            cur = ""
        else:
            cur += ch
    out.append(cur)
    return [p.strip() for p in out if p.strip()]


def read_file(path, rel):
    """The classes declared in one file."""
    found = []
    stack = []  # (Cls, depth at which its body opened)
    depth = 0
    lines = open(path, encoding="utf-8").read().split("\n")
    i = 0
    while i < len(lines):
        code = strip_comment(lines[i])
        m = CLASS_RE.match(code)
        if m:
            header = code
            j = i
            while "{" not in header and j + 1 < len(lines):
                j += 1
                header += " " + strip_comment(lines[j])
            head = header[:header.index("{")] if "{" in header else header
            bases = []
            d = re.search(r"\bderives\b(.*)$", head)
            if d:
                bases = split_top(re.sub(r"\bimpl\b.*$", "", d.group(1)), ",")
            name = "::".join([s[0].name.split("::")[-1] for s in stack] + [m.group(2)])
            c = Cls(name, bool(re.match(r"^\s*(?:pub\s+)?(?:class|struct)\s+<", code)), bases, rel, i + 1)
            found.append(c)
            stack.append((c, depth))
            depth += header.count("{") - header.count("}")
            i = j + 1
            continue
        if stack and depth == stack[-1][1] + 1:
            f = FIELD_RE.match(code)
            if f:
                stack[-1][0].fields.append((f.group(1), f.group(2).strip(), i + 1))
            if FINALLY_RE.search(code):
                stack[-1][0].finally_ = True
        depth += code.count("{") - code.count("}")
        while stack and depth <= stack[-1][1]:
            stack.pop()
        i += 1
    return found


class Index:
    def __init__(self, root):
        self.by_leaf = {}
        comp = os.path.join(root, "Compiler")
        for d, _, files in os.walk(comp):
            for f in sorted(files):
                if f.endswith(".k"):
                    path = os.path.join(d, f)
                    for c in read_file(path, os.path.relpath(path, comp)):
                        self.by_leaf.setdefault(c.name.split("::")[-1], []).append(c)
        self._memo = {}

    def lookup(self, spelling):
        name = re.sub(r"<.*$", "", spelling).strip()
        return self.by_leaf.get(name.split("::")[-1], [])

    def owning_type(self, t, seen=()):
        """Why a value of type `t` owns heap memory, or None."""
        t = t.strip()
        if t.startswith("const "):
            t = t[len("const "):].strip()
        if not t or t.startswith(("*", "&", "unsafe ", "fn(", "fn (")):
            return None
        if t.endswith("?"):
            return self.owning_type(t[:-1], seen)
        if t == "string":
            return "string"
        if t.startswith("{"):
            return t
        if t.startswith("[") and t.endswith("]"):
            parts = split_top(t[1:-1], ";")
            if len(parts) == 2:  # [T; N], held inline
                return self.owning_type(parts[0], seen)
            return t
        if t.startswith("(") and t.endswith(")"):
            for p in split_top(t[1:-1], ","):
                why = self.owning_type(p, seen)
                if why:
                    return why
            return None
        if OWNING_FOREIGN.match(t):
            return t
        head = re.sub(r"<.*$", "", t).split("::")[-1]
        if head in NON_OWNING_GENERICS:
            return None
        for c in self.lookup(t):
            why = self.owning_class(c, seen)
            if why:
                return f"{t} ({why})"
        return None

    def owning_class(self, c, seen=()):
        """Why an object of class `c` owns heap memory, or None."""
        key = (c.rel, c.name)
        if key in self._memo:
            return self._memo[key]
        if key in seen:
            return None
        seen = seen + (key,)
        why = None
        if c.finally_:
            why = "op finally"
        for f, t, _ in c.fields:
            if why:
                break
            w = self.owning_type(t, seen)
            if w:
                why = f"{c.name.split('::')[-1]}::{f}: {w}"
        for b in c.bases:
            if why:
                break
            for bc in self.lookup(b):
                w = self.owning_class(bc, seen)
                if w:
                    why = w
                    break
        self._memo[key] = why
        return why

    def marked(self, c, seen=()):
        if (c.rel, c.name) in seen:
            return False
        seen = seen + ((c.rel, c.name),)
        for b in c.bases:
            if re.sub(r"<.*$", "", b).split("::")[-1] == "HeapOwner":
                return True
            if any(self.marked(bc, seen) for bc in self.lookup(b)):
                return True
        return False


def frozen_owned_writers(root):
    """Every `<field>.from_vec_owned(` receiver field named in Compiler/."""
    names = set()
    pat = re.compile(r"(?:\.|->)(\w+)\s*\.\s*from_vec_owned\s*\(")
    for d, _, files in os.walk(os.path.join(root, "Compiler")):
        for f in files:
            if f.endswith(".k"):
                for line in open(os.path.join(d, f), encoding="utf-8"):
                    names.update(pat.findall(strip_comment(line)))
    return names


def unregistered_alloc_inits(root, index):
    """Every `alloc_init<T>(` of Compiler/ whose T owns heap memory and is no
    HeapOwner class: the arena runs no destructor for it."""
    out = []
    pat = re.compile(r"\balloc_init<([^>(]+(?:<[^>]*>)?)>\s*\(")
    comp = os.path.join(root, "Compiler")
    for d, _, files in os.walk(comp):
        for f in sorted(files):
            if not f.endswith(".k"):
                continue
            path = os.path.join(d, f)
            for n, line in enumerate(open(path, encoding="utf-8"), 1):
                for t in pat.findall(strip_comment(line)):
                    if index.owning_type(t) and not any(index.marked(c) for c in index.lookup(t)):
                        out.append("alloc_init<%s> (Compiler/%s:%d) places an owning value in an "
                                   "arena that never destroys it" % (t, os.path.relpath(path, comp), n))
    return out


def main():
    root = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.dirname(
        os.path.dirname(os.path.abspath(__file__)))
    ast = os.path.join(root, "Compiler", "AST")
    index = Index(root)
    owned_freezes = frozen_owned_writers(root)

    targets = []
    for rel in NODE_FILES:
        targets.extend(read_file(os.path.join(ast, rel), "AST/" + rel))
    for rel, names in EXTRA.items():
        targets.extend(c for c in read_file(os.path.join(ast, rel), "AST/" + rel) if c.name in names)

    missing = []
    checked = 0
    for c in targets:
        checked += 1
        for f, t, line in c.fields:
            m = re.match(r"^FrozenList<(.+)>$", t)
            if m and index.owning_type(m.group(1)) and f not in owned_freezes:
                missing.append("%s::%s (Compiler/%s:%d) is a FrozenList of owning elements "
                               "that nothing freezes with from_vec_owned" % (c.name, f, c.rel, line))
        if c.generic or c.name.split("::")[-1] in ALLOW:
            continue
        why = index.owning_class(c)
        if why and not index.marked(c):
            missing.append("%s (Compiler/%s:%d) owns heap memory (%s) but derives no HeapOwner"
                           % (c.name, c.rel, c.line, why))

    missing.extend(unregistered_alloc_inits(root, index))
    for line in missing:
        print("check_arena_owning: " + line)
    print("check_arena_owning: %d classes checked, %d allowed, %d missing"
          % (checked, len(ALLOW), len(missing)))
    sys.exit(1 if missing else 0)


if __name__ == "__main__":
    main()
