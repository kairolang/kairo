#!/usr/bin/env python3
"""Writes a wide Kairo project (layered imports, a few core files with 200+
importers) with its kairo_compile.json.

  gen_wide.py <outdir> [--files N] [--seed S]

Entry: main.k. Check: cd <outdir> && kairo --type-check-only -I . main.k
The same N and seed write the same bytes on every host. Analyzer/Dev/live_bench.py
(--gen) and the wide_graph tests use generate().
"""
import argparse, json, os, random


def core(i):
    """Core file i: the types and the interface everything else uses."""
    body = [f"pub interface Shape{i} {{", f"    fn area{i}(const self) -> i32", "}", "",
            f"pub struct Point{i} {{", "    pub var x: i32 = 0", "    pub var y: i32 = 0", "}", "",
            f"pub struct <T> Box{i} {{", "    pub var item: T", "    pub var count: i32 = 0", "}", "",
            f"pub fn mix{i}(a: i32, b: i32) -> i32 {{", f"    return (a * 31) + b + {i}", "}", "",
            f"pub fn <T> pick{i}(a: T, b: T, first: bool) -> T {{", "    if first {", "        return a", "    }", "    return b", "}", ""]
    for k in range(14):
        body += [f"pub fn util{i}_{k}(p: Point{i}) -> i32 {{", "    var acc: i32 = p.x", f"    for var j: i32 = 0; j < {k + 2}; ++j {{",
                 f"        acc = mix{i}(acc, p.y + j)", "    }", "    return acc", "}", ""]
    return body


def unit(n, deps, cores, rng):
    """A non-core file n: imports `cores` (core ids) and `deps` (file names)."""
    out = [f"import core::c{c}::*" for c in cores] + [f"import {d.replace('/', '::')}::*" for d in deps] + [""]
    c = cores[0]
    out += [f"pub class Node{n} impl Shape{c} {{", "    pub var w: i32 = 0", "    pub var h: i32 = 0",
            "    pub var values: [i32]", "",
            f"    fn Node{n}(self, w: i32, h: i32) {{", "        self.w = w", "        self.h = h", "    }", "",
            f"    pub fn area{c}(const self) -> i32 {{", "        return self.w * self.h", "    }", "",
            "    pub fn total(const self) -> i32 {", "        var s: i32 = 0",
            "        for var i: usize = 0; i < self.values.size(); ++i {", "            s += self.values[i]", "        }",
            "        return s", "    }", "}", "",
            f"pub fn <T impl Shape{c}> measure{n}(s: *const T) -> i32 {{", f"    return s->area{c}()", "}", ""]
    funcs = rng.randint(4, 30)
    for k in range(funcs):
        c = rng.choice(cores)
        out += [f"pub fn f{n}_{k}(seed: i32) -> i32 {{",
                f"    var p = Point{c}()", "    p.x = seed", f"    p.y = seed + {k}",
                f"    var node = Node{n}(p.x, p.y)", "    node.values.push(seed)",
                f"    var acc: i32 = util{c}_{k % 14}(p) + node.total() + measure{n}(const &node)"]
        if deps:
            d = rng.choice(deps).rsplit("/", 1)[1][1:]
            out += [f"    acc = mix{c}(acc, f{d}_{rng.randint(0, 3)}(seed))"]
        out += [f"    var b = Box{c}<i32>{{item: acc, count: {k}}}",
                f"    acc = pick{c}(b.item, b.count, seed > 0)",
                "    return acc", "}", ""]
    return out


def generate(out, total, seed=1):
    """Writes the project; returns the names of the files only main imports
    that sit in the deepest layer (leaves with one importer)."""
    rng = random.Random(seed)
    ncore = 6
    body = total - ncore - 1
    # Layer sizes: a narrow lower half and a long tail of leaves.
    sizes = [max(1, int(body * f)) for f in (0.06, 0.10, 0.16, 0.20)]
    sizes.append(body - sum(sizes))
    layers, n = [], 0
    for li, size in enumerate(sizes):
        layer = []
        for _ in range(size):
            layer.append((n, f"l{li}/m{n}"))
            n += 1
        layers.append(layer)
    for c in range(ncore):
        write(out, f"core/c{c}.k", core(c))
    used = set()
    for li, layer in enumerate(layers):
        for num, name in layer:
            # c0 is imported by about every file, c1 by half, the rest less.
            cores = [0] + [c for c, p in ((1, .5), (2, .35), (3, .2), (4, .1), (5, .1)) if rng.random() < p]
            deps = []
            if li:
                pool = layers[li - 1]
                deps = [d[1] for d in rng.sample(pool, min(len(pool), rng.randint(1, 3)))]
                if li > 1 and rng.random() < .3:
                    deps.append(rng.choice(layers[li - 2])[1])
            used.update(deps)
            write(out, name + ".k", unit(num, deps, cores, rng))
    roots = [name for layer in layers for _, name in layer if name not in used]
    main = [f"import {r.replace('/', '::')}::*" for r in roots] + ["", "fn main() -> i32 {", "    var s: i32 = 0"]
    main += [f"    s += f{r.rsplit('/m', 1)[1]}_0(1)" for r in roots]
    main += ["    return s", "}", ""]
    write(out, "main.k", main)
    write_commands(out, ["main.k"])
    return [name for _, name in layers[-1]]


def write_commands(out, entries):
    with open(os.path.join(out, "kairo_compile.json"), "w", newline="\n") as f:
        json.dump({"version": 1, "entries": [{"entry": e, "args": ["-I", "."], "directory": "."} for e in entries],
                   "default_args": ["-I", "."]}, f, indent=2)


def write(out, rel, lines):
    p = os.path.join(out, rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("outdir")
    ap.add_argument("--files", type=int, default=850)
    ap.add_argument("--seed", type=int, default=1)
    a = ap.parse_args()
    generate(a.outdir, a.files, a.seed)
