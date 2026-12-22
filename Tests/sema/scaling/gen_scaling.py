#!/usr/bin/env python3
# --- The Kairo Project -------------------------------------------------- #
#
#   Part of the Kairo Project, under the Apache License v2.0 with the
#   Kairo Runtime Library Exception.
#
#   See: https://www.kairolang.org/LICENSE
#   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
#   Copyright (c) 2026 Dhruvan Kartik
#
# ------------------------------------------------------------------------ #
"""gen_scaling.py SHAPE N: print a program with N of one construct.

Each test beside this file compiles one shape under a timeout: the size is
done at once when the work per item is constant and runs far past the limit
when each item looks at every other one.
"""

import sys

MAIN = "fn main() -> i32 { return 0 }"


def record(n, ty, value, head="struct C {", at="C", pre=""):
    """A literal of a record of `n` fields, field i typed ty(i) and given value(i)."""
    return (f"{pre}{head}\n{lines(n, lambda i: f'    var x{i}: {ty(i)}')}\n}}\n"
            + f"fn f() -> i32 {{\n    var c = {at} {{\n{lines(n, lambda i: f'        x{i}: {value(i)},')}\n    }}\n    return 0\n}}")


def lines(n, f, sep="\n"):
    return sep.join(f(i) for i in range(n))


def match_on(head, n, arm, tail="    default { return 0 }\n"):
    return f"{head} {{\n{lines(n, arm)}\n{tail}}} }}"


def adt(n):
    return (
        f"enum E {{\n{lines(n, lambda i: f'    V{i} {{ x: i32 }},')}\n}}\n"
        + match_on("fn f(const e: E) -> i32 { match e", n,
                   lambda i: f"    case .V{i}(var x) {{ return x }}", "")
    )


def op_chain(ty, op):
    """One operator over `n` + 1 operands of type `ty`."""
    return lambda n: (
        f"fn f(a: {ty}, b: {ty}) -> {ty} {{\n    return (a\n"
        + lines(n, lambda i: f"        {op} {'ab'[i % 2]}")
        + ")\n}")


SHAPES = {
    # tests of one nullable after another
    "narrow": lambda n: "fn g() -> i32? { return 1 }\nfn f() -> i32 {\n    var s = 0\n"
    + lines(n, lambda i: f"    var a{i}? = g()\n    if a{i} != null {{ s += a{i} }}")
    + "\n    return s\n}",
    # an exit of the function after each of its nullables is proven
    "returns": lambda n: "fn g() -> i32? { return 1 }\nfn f() -> i32 {\n    var s = 0\n"
    + lines(n, lambda i: f"    var a{i}? = g()\n    if a{i} == null {{ return 0 }}\n    s += a{i}")
    + "\n    return s\n}",
    # the same, with a `finally` after each
    "finallys": lambda n: "fn g() -> i32? { return 1 }\nfn h() {}\nfn f() -> i32 {\n    var s = 0\n"
    + lines(n, lambda i: f"    var a{i}? = g()\n    if a{i} == null {{ return 0 }}\n    finally {{ h() }}")
    + "\n    return s\n}",
    # a `finally` after each nullable given a value, with no exit between
    "finally_rest": lambda n: "fn h() {}\nfn f() -> i32 {\n"
    + lines(n, lambda i: f"    var a{i}: i32? = {i}\n    finally {{ h() }}")
    + "\n    return 0\n}",
    # an exit of the function after each `finally`, and no nullable
    "finally_exits": lambda n: "fn h(x: i32) {}\nfn f(x: i32) -> i32 {\n"
    + lines(n, lambda i: f"    if x == {i} {{ return {i} }}\n    finally {{ {'; '.join(['h(x)'] * 8)} }}")
    + "\n    return 0\n}",
    # functions, each calling the next, down to one with a side effect
    "calls": lambda n: "var last: i32 = 0\n"
    + lines(n, lambda i: f"fn step{i}(x: i32) -> i32 {{ return step{i + 1}(x) }}")
    + f"\nfn step{n}(x: i32) -> i32 {{ last = x; return x }}",
    # eval bindings, each read by the next
    "evals": lambda n: "eval g0: i32 = 0\n"
    + lines(n, lambda i: f"eval g{i + 1}: i32 = g{i} + 1"),
    "adt": adt,
    "ranges": lambda n: match_on(
        "fn f(c: i32) -> i32 { match c", n,
        lambda i: f"    case {10 * i}..{10 * i + 5} {{ return {i} }}"),
    "tuples": lambda n: match_on(
        "fn f(a: i32, b: i32) -> i32 { match (a, b)", n,
        lambda i: f"    case ({i}, {i + 1}) {{ return {i} }}"),
    "chars": lambda n: match_on(
        "fn f(c: char) -> i32 { match c", n,
        lambda i: f"    case '{chr(0x4E00 + i)}' {{ return {i} }}"),
    "variants": lambda n: f"enum E {{\n{lines(n, lambda i: f'    V{i},')}\n}}\n"
    + match_on("fn f(e: E) -> i32 { match e", n,
               lambda i: f"    case .V{i} {{ return {i} }}", ""),
    "struct_literal": lambda n: f"struct C {{\n{lines(n, lambda i: f'    var x{i}: i32')}\n}}\n"
    + f"fn f() -> i32 {{\n    var c = C {{\n{lines(n, lambda i: f'        x{i}: {i},')}\n    }}\n    return c.x0\n}}",
    # the same, of four widths, so the record is stored in another order
    "record_mixed": lambda n: record(n, lambda i: ("u8", "u64", "u16", "i32")[i % 4], lambda i: 1),
    # every other field zero-sized, so the field after it is placed by a stamp
    "record_zst": lambda n: record(n, lambda i: "Z" if i % 2 else "u64",
                                   lambda i: "Z {}" if i % 2 else 1, pre="struct Z {}\n"),
    # a generic record with a parameter's field among the fixed ones
    "record_generic": lambda n: record(n, lambda i: "i32" if i % 100 else "T", lambda i: 1,
                                       head="struct <T> C {", at="C<i32>"),
    "concat": lambda n: "fn f() -> string {\n    return (string(\"a\")\n"
    + lines(n, lambda i: f'        + "line {i}"')
    + ")\n}",
    "sum": lambda n: "fn f(a: i32) -> i32 {\n    return (a\n"
    + lines(n, lambda i: f"        {'-' if i % 3 == 0 else '+'} a")
    + ")\n}",
    "and": op_chain("bool", "&&"),
    "or": op_chain("bool", "||"),
    "bits": op_chain("i32", "|"),
    "narrow_bits": op_chain("i8", "^"),
    "byte_bits": op_chain("byte", "&"),
    "floats": op_chain("f64", "+"),
    # classes, each derived from the one before
    "derives": lambda n: "class C0 { pub var x: i32 = 0; fn C0(self) {} }\n"
    + lines(n, lambda i: f"class C{i + 1} derives C{i} {{ fn C{i + 1}(self) {{}} }}"),
    # methods of one class, each overriding one of its base
    "overrides": lambda n: "class B {\n"
    + lines(n, lambda i: f"    virtual fn m{i}(self) -> i32 {{ return 1 }}")
    + "\n}\nclass C derives B {\n"
    + lines(n, lambda i: f"    override fn m{i}(self) -> i32 {{ return 2 }}")
    + "\n}",
    # methods of one name, each taking its own type
    "overloads": lambda n: lines(n, lambda i: f"struct T{i} {{ var x: i32 }}")
    + "\nclass C {\n"
    + lines(n, lambda i: f"    fn g(self, const a: T{i}) -> i32 {{ return a.x }}")
    + "\n}",
    # a loop after each nullable is proven, reading it
    "loops": lambda n: "fn g() -> i32? { return 1 }\nfn f() -> i32 {\n    var s = 0\n"
    + lines(n, lambda i: f"    var a{i}? = g()\n    if a{i} == null {{ return 0 }}\n    while s < {i} {{ s += a{i} }}")
    + "\n    return s\n}",
    # an exit of the function after each local, none of them moved
    "exits": lambda n: "fn f(x: i32) -> i32 {\n"
    + lines(n, lambda i: f"    var a{i} = x + {i}\n    if x == {i} {{ return a{i} }}")
    + "\n    return 0\n}",
    "extends": lambda n: lines(
        n, lambda i: f"struct T{i} {{ var x: i32 }}\nextend T{i} {{ fn m(const self) -> i32 {{ return self.x }} }}"),
}

print(SHAPES[sys.argv[1]](int(sys.argv[2])))
print(MAIN)
