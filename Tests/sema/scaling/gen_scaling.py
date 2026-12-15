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
    "extends": lambda n: lines(
        n, lambda i: f"struct T{i} {{ var x: i32 }}\nextend T{i} {{ fn m(const self) -> i32 {{ return self.x }} }}"),
}

print(SHAPES[sys.argv[1]](int(sys.argv[2])))
print(MAIN)
