#!/usr/bin/env python3
"""Destruction faults: writes Kairo programs that place a counting type, and views of
temporaries of it, in every call shape, compiles and runs them, and reports each
release of one identity twice, read of a view after its owner's release, value
never released, wrong bytes or crash.

Four owners:
  move    a class with a destructor whose @move empties the source (move-only)
  twin    the same class with a defaulted @move, which leaves the source holding
          the identity: a destructor run on it releases twice
  copy    the same class with @copy: each copy is an identity of its own
  string  an owning string; a view is good while its bytes still read back, and the
          later operand allocates strings of the same size so freed bytes are reused

The counting class gives out a struct-like view, a pointer to a field and a slice
of a vector it owns. A read checks that the identity is still unreleased, and the
destructor overwrites what the views point at. Emptied destructor runs, moves and
copies are numbers, not failures; they are compared with the plain form of the same
shape (owners bound to names first, or the call without the effect under test).
A failure the plain form shows too is not caused by the shape; for the twin it can
be one of the moves that leave a source to destroy by design.

Usage:
  Scripts/destroy_fuzz.py --out DIR                  # every shape; exit 1 on a failure
  Scripts/destroy_fuzz.py --out DIR --filter 'arg_*' -j 1
  Scripts/destroy_fuzz.py --out DIR --no-reduce      # faster: keep failures as written
  Scripts/destroy_fuzz.py --emit DIR                 # write the programs, run nothing

The programs call string::push_string, so the compiler needs a builtin library
of 0.3.5 or newer; for an older install, add `-- --builtins-dir=<checkout>/Lib/builtin`.
"""
from __future__ import annotations

import argparse
import concurrent.futures as cf
import dataclasses
import fnmatch
import json
import re
import shutil
import sys
import tempfile
import threading
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from sema_fuzz import Runner, ddmin_text, find_kairo  # noqa: E402

COMMON = """import std::io::println

var g_next: i32 = 0
var g_rel: [i32; 256]
var g_moves: i32 = 0
var g_copies: i32 = 0
var g_empty: i32 = 0

struct E { var code: i32 }

fn bad(what: string, id: i32) { println(f"FAIL {what} {id}") }
"""

FINISH = """
fn main() -> i32 {
    shape()
    for var i: i32 = 0; i < g_next; ++i {
        if g_rel[i as usize] == 0 { bad("never-released", i) }
        if g_rel[i as usize] > 1 { bad("double-release", i) }
    }
    println(f"STAT moves={g_moves} copies={g_copies} empties={g_empty}")
    return 0
}
"""

MOVE_CTOR = """    @move fn Res(self, other: Self) {
        self.id = other.id
        self.mark = other.mark
        self.all = other.all
        other.id = -1
        g_moves += 1
    }"""

COPY_CTOR = """    @copy fn Res(self, const other: Self) {
        self.id = g_next
        g_next += 1
        self.mark = self.id + 1000
        self.all = [self.mark, self.mark]
        g_copies += 1
    }"""

# A destructor run on a source that should be dead releases twice.
TWIN_CTOR = "    @move fn Res(self, other: Self) = default"

COUNTING = """
fn seen(v: i32) -> i32 {
    if v < 1000 || v >= 1256 {
        bad("use-after-release", -1)
    } else if g_rel[(v - 1000) as usize] > 0 {
        bad("use-after-release", v - 1000)
    }
    return v
}

class View {
    pub var id: i32
    pub var p: *i32

    fn read(self) -> i32 {
        if g_rel[self.id as usize] > 0 { bad("use-after-release", self.id) }
        return seen(*self.p)
    }
    fn both(self, n: i32) -> i32 { return self.read() + n }
    fn op +(self, n: i32) -> i32 { return self.read() + n }
}

class Res {
    pub var id: i32
    pub var mark: i32
    pub var all: [i32]

    fn Res(self) {
        self.id = g_next
        g_next += 1
        self.mark = self.id + 1000
        self.all = [self.mark, self.mark]
    }
%s
    fn view(self) -> View { return View { id: self.id, p: &self.mark } }
    fn ptr(self) -> *i32 { return &self.mark }
    fn slice(self) -> [const i32;] { return self.all[0..2] }
    fn plus(self, n: i32) -> i32 { return seen(self.mark) + n }
    fn op finally(self) {
        self.mark = -7
        if self.id < 0 {
            g_empty += 1
        } else {
            g_rel[self.id as usize] += 1
            if self.all.size() == 2 {
                self.all[0] = -7
                self.all[1] = -7
            }
        }
    }
}

fn mk() -> Res { return Res() }

fn other(n: i32 = 1) -> i32 {
    var junk: [[i32]]
    for var i: i32 = 0; i < 64; ++i { junk.push([-7, -7]) }
    return n
}
"""

STRINGS = """
fn fill(n: i32, c: char) -> string {
    var s = string()
    for var i: i32 = 0; i < n; ++i { s.push(c) }
    return s
}

fn mks() -> string {
    var s = string()
    s.push_string("  ")
    for var i: i32 = 0; i < 40; ++i { s.push('A') }
    s.push_string("  ")
    return s
}

fn chk(s: string, want: string) {
    if s != want {
        bad("wrong-bytes", 0)
        println(s)
    }
}

fn churn() {
    var keep: [string]
    for var i: i32 = 0; i < 1500; ++i {
        keep.push(fill(44, 'Z'))
        keep.push(fill(88, 'Z'))
        keep.push(fill(40, 'Z'))
    }
}

fn other(n: i32 = 1) -> i32 {
    churn()
    return n
}

fn tail(c: char = '!') -> string {
    churn()
    return fill(1, c)
}
"""

A24, A40 = "A" * 24, "A" * 40


class Kind:
    """A view of a temporary: MK makes the owner, SFX takes the view, rd reads it."""

    def __init__(self, name, ty, mk, sfx, rd, string=False, want="", extra=()):
        self.name, self.ty, self.mk, self.sfx, self.string, self.want = name, ty, mk, sfx, string, want
        self.rd = rd
        self.extra = dict(extra)

    def preamble(self) -> str:
        return COMMON + (STRINGS if self.string else COUNTING % MOVE_CTOR)


def _string_kind(name, mk, sfx, want):
    rd = 'fn rd(v: string) -> i32 {\n    chk(v, "%s")\n    return 1\n}' % want
    return Kind(name, "string", mk, sfx, rd, True, want, {
        "op_view": '{P}\nvar s = {V} + tail()\nchk(s, "%s!")' % want,
        "receiver": '{P}\nif !{V}.ends_with(tail(\'A\')) { bad("wrong-bytes", 0) }',
        "for_header": '{P}\nfor c in {V} {\n    churn()\n    if c != \'A\' && c != \' \' { bad("wrong-bytes", 0) }\n}',
        "fstring_view": '{P}\nvar s = f"{{V}} {tail()}"\nchk(s, "%s !")' % want,
        "compare_arg": '{P}\nchk({V}, tail(\'A\') + "%s")' % want[1:],
    })


KINDS = [
    Kind("view", "View", "mk()", ".view()", "fn rd(v: View) -> i32 { return v.read() }", extra={
        "op_view": "{P}\nvar x = {V} + other()",
        "receiver": "{P}\nvar x = {V}.both(other())",
    }),
    Kind("ptr", "*i32", "mk()", ".ptr()", "fn rd(v: *i32) -> i32 { return seen(*v) }"),
    Kind("slice", "[const i32;]", "mk()", ".slice()",
         "fn rd(v: [const i32;]) -> i32 {\n    seen(v[1])\n    return seen(v[0])\n}", extra={
        "for_header": "{P}\nfor x in {V} {\n    other()\n    seen(x)\n}",
    }),
    _string_kind("range", "mks()", "[2..26]", A24),
    _string_kind("strview", "mks()", ".view()[2..42]", A40),
    _string_kind("trim", "mks()", ".trim()", A40),
    _string_kind("concat_trim", "(mks() + mks())", ".trim()", A40 + "    " + A40),
]

# name -> (declaration, names it needs)
HELPERS = {
    "read2": "fn read2(v: {T}, n: i32) -> i32 { return rd(v) + n }",
    "read2r": "fn read2r(n: i32, v: {T}) -> i32 { return rd(v) + n }",
    "read3": "fn read3(a: {T}, b: {T}, n: i32) -> i32 { return rd(a) + rd(b) + n }",
    "readv": "fn readv(a: {T}, b: {T}) -> i32 { return rd(a) + rd(b) }",
    "dflt": "fn dflt(v: {T}, n: i32 = other()) -> i32 { return rd(v) + n }",
    "thrower": "fn thrower(n: i32) panic(E) -> i32 {\n    if n > 0 { panic E { code: n } }\n    return n\n}",
    "boom": "fn boom(v: {T}, n: i32) panic(E) -> i32 {\n    var r = rd(v)\n    if n > 0 { panic E { code: r } }\n    return r\n}",
    "Holder": "class Holder {\n    pub var k: i32\n    fn Holder(self) { self.k = 0 }\n    fn read2(self, v: {T}, n: i32) -> i32 { return rd(v) + n }\n}",
    "Two": "class Two {\n    pub var a: i32\n    fn Two(self, v: {T}, n: i32) { self.a = rd(v) + n }\n}",
    "Pair": "struct Pair {\n    var a: i32\n    var b: i32\n}",
    "flag": "fn flag() -> bool { return other() > 0 }",
}

# Shapes over a view. {V} is a view of a temporary; {P} is where the plain form
# binds the owners to names. A shape is (declarations, body of shape()).
VIEW_SHAPES: dict[str, tuple[str, str]] = {
    "arg_then_call": ("", "{P}\nvar x = read2({V}, other())"),
    "call_then_arg": ("", "{P}\nvar x = read2r(other(), {V})"),
    "arg_then_literal": ("", "{P}\nvar x = read2({V}, 1)"),
    "two_views_then_call": ("", "{P}\nvar x = read3({V}, {V}, other())"),
    "view_view": ("", "{P}\nvar x = readv({V}, {V})"),
    "nested_call": ("", "{P}\nvar x = read2({V}, read2({V}, other()))"),
    "read_then_operand": ("", "{P}\nvar x = rd({V}) + other()"),
    "method_arg": ("", "var h = Holder()\n{P}\nvar x = h.read2({V}, other())"),
    "constructor": ("", "{P}\nvar t = Two({V}, other())"),
    "struct_literal": ("", "{P}\nvar t = Pair { a: rd({V}), b: other() }"),
    "tuple": ("", "{P}\nvar t = (read2({V}, other()), other())"),
    "array_literal": ("", "{P}\nvar t = [read2({V}, other()), other()]"),
    "compound_assign": ("", "var x: i32 = 0\n{P}\nx += read2({V}, other())"),
    "index_assign": ("", "var a: [i32] = [0, 0]\n{P}\na[(read2({V}, other()) & 1) as usize] = other()"),
    "fstring_hole": ("", "{P}\nvar s = f\"{rd({V})} {other()}\""),
    "fstring_call": ("", "{P}\nvar s = f\"{read2({V}, other())}\""),
    "if_condition": ("", "{P}\nif read2({V}, other()) < -100000 { println(\"no\") }"),
    "while_condition": ("", "var n: i32 = 0\n{P}\nwhile n < 2 && read2({V}, other()) > -100000 { n += 1 }"),
    "and_operand": ("", "{P}\nvar x = flag() && read2({V}, other()) > 0"),
    "or_operand": ("", "{P}\nvar x = !flag() || read2({V}, other()) > 0"),
    "coalesce_operand": ("", "var o: i32? = null\n{P}\nvar x = read2({V}, o ?? other())"),
    "match_subject": ("", "{P}\nmatch read2({V}, other()) {\n    case -100000 { println(\"no\") }\n    default { }\n}"),
    "default_argument": ("", "{P}\nvar x = dflt({V})"),
    "default_temporary": ("fn dflt2(n: i32 = read2({V}, other())) -> i32 { return n }", "var x = dflt2()"),
    "return_value": ("fn ret() -> i32 {\n{P}\nreturn read2({V}, other())\n}", "var x = ret()"),
    "early_return": ("fn early(c: bool) -> i32 {\nif c {\n{P}\nreturn read2({V}, other())\n}\nreturn 0\n}",
                     "var x = early(true)"),
    "try_expression": ("", "{P}\nvar x = try thrower(read2({V}, other())) catch e: E => -1"),
    "try_later_panics": ("", "var x: i32 = 0\ntry {\n{P}\nx = read2({V}, thrower(1))\n} catch e: E {\nx = -2\n}"),
    "call_panics": ("", "{P}\nvar x = try boom({V}, other()) catch e: E => -1"),
    "call_may_panic": ("", "{P}\nvar x = try boom({V}, other(0)) catch e: E => -1"),
    "propagated_panic": ("fn f() panic(E) -> i32 {\n{P}\nreturn read2({V}, thrower(1))\n}",
                         "var x = try f() catch e: E => -1"),
    "loop_body": ("", "for var i: i32 = 0; i < 3; ++i {\n{P}\nvar x = read2({V}, other())\n}"),
    "loop_break": ("", "for var i: i32 = 0; i < 3; ++i {\n{P}\nif read2({V}, other()) > -100000 { break }\n}"),
    "loop_continue": ("", "for var i: i32 = 0; i < 3; ++i {\n{P}\nif read2({V}, other()) > -100000 { continue }\n}"),
}
# Shapes a kind defines for itself (Kind.extra): op_view, receiver, ...

# Assignment to its own source, per owner. (preamble owner, body)
SELF_SHAPES: dict[str, tuple[str, str, str]] = {}


def _self_string(name, stmt, want):
    SELF_SHAPES[name] = ("string", "var s = mks()\n%s\nchurn()\nchk(s, \"%s\")" % (stmt, want), "")


FULL = "  " + A40 + "  "
_self_string("self_range_from", "s = s[2..]", FULL[2:])
_self_string("self_range_to", "s = s[..26]", FULL[:26])
_self_string("self_range", "s = s[2..26]", A24)
_self_string("self_trim", "s = s.trim()", A40)
_self_string("self_view", "s = s.view()", FULL)
_self_string("self_concat", "s = s.view() + s[2..10]", FULL + "A" * 8)
_self_string("self_push_str_view", "s.push_string(s.view())", FULL + FULL)
_self_string("self_push_str_range", "s.push_string(s[2..10])", FULL + "A" * 8)
_self_string("self_append_range", "s += s[2..10]", FULL + "A" * 8)
SELF_SHAPES["self_copy"] = ("string", "var s = mks()\ns = s[2..].copy()\nchurn()\nchk(s, \"%s\")" % FULL[2:], "")

_VEC = "var v: [i32] = [1001, 1002, 1003, 1004, 1005, 1006, 1007, 1008]\n%s\nother()\n" \
       "var junk: [[i32]]\nfor var i: i32 = 0; i < 16; ++i { junk.push([-7, -7, -7, -7, -7, -7, -7, -7]) }\n" \
       "if v.size() != %d || v[0] != %d { bad(\"wrong-bytes\", 0) }"
SELF_SHAPES["self_slice_variable"] = (
    "move", "var r = mk()\nvar s = r.slice()\ns = s[1..]\nother()\nif s.size() != 1 { bad(\"wrong-bytes\", 0) }\nseen(s[0])", "")
SELF_SHAPES["self_vec_extend"] = ("move", _VEC % ("v.extend_from(v[0..8])", 16, 1001), "")
SELF_SHAPES["self_vec_extend_tail"] = ("move", _VEC % ("v.extend_from(v[1..])", 15, 1001), "")
SELF_SHAPES["self_value_through_call"] = (
    "move", "var r = mk()\nr = pass(r)\nother()\nseen(r.mark)", "")
SELF_SHAPES["self_value_from_view"] = (
    "move", "var r = mk()\nr = from(r.view())\nother()\nseen(r.mark)", "")
SELF_SHAPES["self_value_in_loop"] = (
    "move", "var r = mk()\nfor var i: i32 = 0; i < 3; ++i { r = pass(r) }\nseen(r.mark)", "")

VALUE_HELPERS = {
    "take": "fn take(r: Res, n: i32) -> i32 { return seen(r.mark) + n }",
    "take_last": "fn take_last(n: i32, r: Res) -> i32 { return seen(r.mark) + n }",
    "take2": "fn take2(a: Res, b: Res) -> i32 { return seen(a.mark) + seen(b.mark) }",
    "take3": "fn take3(a: Res, b: Res, n: i32) -> i32 { return seen(a.mark) + seen(b.mark) + n }",
    "pass": "fn pass(r: Res) -> Res { return r }",
    "from": "fn from(v: View) -> Res {\n    v.read()\n    return mk()\n}",
    "mkn": "fn mkn() -> i32 {\n    var r = mk()\n    return seen(r.mark)\n}",
    "thrower": HELPERS["thrower"],
    "flag": HELPERS["flag"],
    "Box": "class Box {\n    pub var r: Res\n    fn Box(self, r: Res, n: i32) { self.r = r }\n}",
    "SBox": "struct SBox {\n    var r: Res\n    var n: i32\n}",
}

_R1 = "fn r1() -> Res { return mk() }"
_P1 = "fn r1() panic(E) -> Res { return mk() }"


def _use(decl: str, quiet: bool) -> str:
    """A caller of r1, panicking or not; the two differ only in the annotation."""
    ann = "" if quiet else "panic(E) "
    return decl + "\nfn one() " + ann + "-> i32 {\nvar x = r1()\nreturn seen(x.mark)\n}"


# Shapes that pass values. name -> (decls, body, plain decls, plain body)
VALUE_SHAPES: dict[str, tuple[str, str, str, str]] = {}


def _v(name, body, plain, decls="", pdecls=None):
    VALUE_SHAPES[name] = (decls, body, decls if pdecls is None else pdecls, plain)


_v("value_then_call", "var x = take(mk(), other())", "var x = take(mk(), 1)")
_v("value_call_then_value", "var x = take_last(other(), mk())", "var x = take_last(1, mk())")
_v("value_two_temps", "var x = take2(mk(), mk())", "var a = mk()\nvar b = mk()\nvar x = take2(a, b)")
_v("value_two_temps_call", "var x = take3(mk(), mk(), other())", "var x = take3(mk(), mk(), 1)")
_v("value_then_maker", "var x = take(mk(), mkn())", "var n = mkn()\nvar x = take(mk(), n)")
_v("value_through_call", "var x = take(pass(mk()), other())", "var x = take(pass(mk()), 1)")
_v("value_local", "var a = mk()\nvar x = take(a, other())", "var a = mk()\nvar x = take(a, 1)")
_v("value_constructor", "var t = Box(mk(), other())\nseen(t.r.mark)", "var t = Box(mk(), 1)\nseen(t.r.mark)")
_v("value_struct_literal", "var t = SBox { r: mk(), n: other() }\nseen(t.r.mark)",
   "var t = SBox { r: mk(), n: 1 }\nseen(t.r.mark)")
_v("value_tuple", "var t = (mk(), other())", "var t = (mk(), 1)")
_v("value_array", "var t = [mk(), mk()]", "var a = mk()\nvar b = mk()\nvar t = [a, b]")
_v("value_vector_push", "var xs: [Res]\nxs.push(mk())\nxs.push(mk())\nother()\nseen(xs[0].mark)",
   "var xs: [Res]\nvar a = mk()\nvar b = mk()\nxs.push(a)\nxs.push(b)\nother()\nseen(xs[0].mark)")
_v("value_receiver", "var x = mk().plus(other())", "var r = mk()\nvar x = r.plus(1)")
_v("value_receiver_chain", "var x = pass(mk()).plus(other())", "var r = pass(mk())\nvar x = r.plus(1)")
_v("value_fstring", "var s = f\"{take(mk(), other())} {other()}\"", "var s = f\"{take(mk(), 1)} {1}\"")
_v("value_if_condition", "if take(mk(), other()) < 0 { println(\"no\") }", "if take(mk(), 1) < 0 { println(\"no\") }")
_v("value_while_condition", "var n: i32 = 0\nwhile n < 2 && take(mk(), other()) > 0 { n += 1 }",
   "var n: i32 = 0\nwhile n < 2 && take(mk(), 1) > 0 { n += 1 }")
_v("value_and_operand", "var x = flag() && take(mk(), other()) > 0", "var x = true && take(mk(), 1) > 0")
_v("value_coalesce", "var o: Res? = null\nvar x = o ?? mk()\nother()\nseen(x.mark)", "var x = mk()\nother()\nseen(x.mark)")
_v("value_default", "var x = d()", "var x = d(mk())",
   "fn d(r: Res = mk()) -> i32 { return seen(r.mark) }")
_v("value_default_after_call", "var x = d(other())", "var x = d(1, mk())",
   "fn d(n: i32, r: Res = mk()) -> i32 { return seen(r.mark) + n }")
_v("value_reassign", "var x = mk()\nx = mk()\nother()\nseen(x.mark)", "var x = mk()\nvar y = mk()\nseen(y.mark)")
_v("value_return", "var x = r1()\nseen(x.mark)", "var x = mk()\nseen(x.mark)", _R1)
_v("value_return_local", "var x = r2()\nseen(x.mark)", "var x = mk()\nseen(x.mark)",
   "fn r2() -> Res {\nvar a = mk()\nreturn a\n}")
_v("value_return_early", "var x = r3(true)\nseen(x.mark)", "var x = mk()\nvar y = mk()\nseen(x.mark)",
   "fn r3(c: bool) -> Res {\nvar a = mk()\nvar b = mk()\nif c { return a }\nreturn b\n}")
_v("panic_fn_return_used", "var x = try one() catch e: E => -1", "var x = one()", _use(_P1, False), _use(_R1, True))
_v("panic_fn_return_argument", "var x = try one() catch e: E => -1", "var x = one()",
   _P1 + "\nfn one() panic(E) -> i32 { return take(r1(), 1) }", _R1 + "\nfn one() -> i32 { return take(r1(), 1) }")
_v("panic_fn_return_discarded", "try {\nr1()\n} catch e: E {\n}", "r1()", _P1, _R1)
_v("panic_fn_return_try_value", "var x = try r1() catch e: E => mk()\nseen(x.mark)", "var x = r1()\nseen(x.mark)",
   _P1, _R1)
_v("panic_with_local", "var x = try f() catch e: E => -1", "var x = f()",
   "fn f() panic(E) -> i32 {\nvar a = mk()\nvar b = mk()\nif other() > 0 { panic E { code: 1 } }\nreturn 0\n}",
   "fn f() -> i32 {\nvar a = mk()\nvar b = mk()\nreturn 0\n}")
_v("panic_in_later_argument", "try {\nvar x = take(mk(), thrower(1))\n} catch e: E {\n}", "var x = take(mk(), 1)")
_v("panic_in_later_value", "try {\nvar x = take2(mk(), f())\n} catch e: E {\n}", "var x = take2(mk(), mk())",
   "fn f() panic(E) -> Res {\nif other() > 0 { panic E { code: 1 } }\nreturn mk()\n}", "")
_v("panic_in_callee", "var x = try f(mk(), other()) catch e: E => -1", "var x = f(mk(), 0)",
   "fn f(r: Res, n: i32) panic(E) -> i32 {\nif n > 0 { panic E { code: n } }\nreturn seen(r.mark)\n}",
   "fn f(r: Res, n: i32) -> i32 { return seen(r.mark) }")
_v("panic_across_try", "try {\nvar a = mk()\nvar x = take(a, thrower(1))\n} catch e: E {\n}",
   "var a = mk()\nvar x = take(a, 1)")
_v("loop_value", "for var i: i32 = 0; i < 3; ++i { var x = take(mk(), other()) }",
   "for var i: i32 = 0; i < 3; ++i { var x = take(mk(), 1) }")
_v("loop_break_with_local", "for var i: i32 = 0; i < 3; ++i {\nvar a = mk()\nif i == 1 { break }\n}",
   "var a = mk()\nvar b = mk()")
_v("early_return_with_locals", "var x = f(true)", "var a = mk()\nvar x = seen(a.mark)",
   "fn f(c: bool) -> i32 {\nvar a = mk()\nif c { return take(mk(), other()) }\nreturn 0\n}", "")


@dataclasses.dataclass
class Case:
    shape: str
    owner: str
    preamble: str
    section: str          # what a reduction may cut
    plain: str | None     # the plain form's section, when the shape has one

    @property
    def name(self) -> str:
        return f"{self.shape}.{self.owner}"


def _section(helpers: dict[str, str], ty: str, decls: str, body: str) -> str:
    """The helpers the shape names (and those they name), its declarations and shape()."""
    main = decls + "\nfn shape() {\n" + body + "\n}\n"
    used: dict[str, str] = {}
    text, grew = main, True
    while grew:
        grew = False
        for name, code in helpers.items():
            if name not in used and re.search(r"\b%s\b" % name, text):
                used[name] = code.replace("{T}", ty)
                text, grew = text + code, True
    out = "\n".join([*used.values(), main])
    return re.sub(r"\n{2,}", "\n", out).strip("\n") + "\n"


def _fill(k: Kind, decls: str, body: str, plain: bool) -> str:
    n = 0

    def view(_):
        nonlocal n
        n += 1
        return (f"o{n - 1}" if plain else k.mk) + k.sfx

    decls = re.sub(r"\{V\}", view, decls)
    body = re.sub(r"\{V\}", view, body)
    owners = "\n".join(f"var o{i} = {k.mk}" for i in range(n)) if plain else ""
    return _section({"rd": k.rd, **HELPERS}, k.ty, decls.replace("{P}", owners), body.replace("{P}", owners))


def cases() -> list[Case]:
    out = []
    for k in KINDS:
        shapes = {**VIEW_SHAPES, **{n: ("", b) for n, b in k.extra.items()}}
        for name, (decls, body) in shapes.items():
            # Both strings hold the same bytes, so a read of the freed one looks good.
            if k.string and name == "view_view":
                continue
            # A view in a default argument has no owner to name first.
            has_plain = "{P}" in decls + body
            out.append(Case(name, k.name, k.preamble(), _fill(k, decls, body, False),
                            _fill(k, decls, body, True) if has_plain else None))
    preambles = {"string": COMMON + STRINGS, "move": COMMON + COUNTING % MOVE_CTOR,
                 "copy": COMMON + COUNTING % COPY_CTOR, "twin": COMMON + COUNTING % TWIN_CTOR}
    for name, (owner, body, plain) in SELF_SHAPES.items():
        out.append(Case(name, owner, preambles[owner], _section(VALUE_HELPERS, "", "", body),
                        _section(VALUE_HELPERS, "", "", plain) if plain else None))
    for owner in ("move", "twin", "copy"):
        for name, (decls, body, pdecls, plain) in VALUE_SHAPES.items():
            out.append(Case(name, owner, preambles[owner], _section(VALUE_HELPERS, "", decls, body),
                            _section(VALUE_HELPERS, "", pdecls, plain)))
    return out


# --- Running -----------------------------------------------------------------


@dataclasses.dataclass
class Verdict:
    fails: list[str]                 # empty: every release and read was good
    rejected: str | None = None      # the compiler's first error
    moves: int = 0
    copies: int = 0
    empties: int = 0
    out: str = ""

    def brief(self) -> str:
        if self.rejected:
            return "rejected: " + self.rejected
        return ", ".join(self.fails) or "ok"


_STAT = re.compile(r"^STAT moves=(\d+) copies=(\d+) empties=(\d+)$", re.M)


def judge(runner: Runner, program: str) -> Verdict:
    d = tempfile.mkdtemp(prefix="df-", dir=runner.work)
    try:
        Path(d, "p.k").write_text(program)
        cache = runner.work / f"cache-{threading.get_ident()}"
        c = runner.run(runner.base + ["p.k", "-o", "p", f"--cache-dir={cache}"] + runner.extra, d)
        if c.rc != 0 or not Path(d, "p").is_file():
            first = c.errors()[0].group(0) if c.errors() else f"exit {c.rc}: {c.out.strip()[-300:]}"
            return Verdict([], rejected=first, out=c.out)
        r = runner.run([str(Path(d, "p"))], d, 20)
        fails = sorted({m.group(1) for m in re.finditer(r"^FAIL ([a-z-]+)", r.out, re.M)})
        stat = _STAT.search(r.out)
        if r.rc != 0 or not stat:
            fails.append(f"crash (exit {r.rc})")
        v = Verdict(fails, out=r.out[:4000])
        if stat:
            v.moves, v.copies, v.empties = map(int, stat.groups())
        return v
    finally:
        shutil.rmtree(d, ignore_errors=True)


def reduce(runner: Runner, case: Case, kind: str, budget: int) -> str:
    """sema_fuzz's ddmin, restricted to whole lines: a cut inside a check's line
    could turn a passing check into a failing one."""
    lines = set(case.section.split("\n"))

    def still(cand: str) -> bool:
        nonlocal budget
        if budget <= 0 or not all(x in lines for x in cand.rstrip("\n").split("\n")):
            return False
        budget -= 1
        return kind in judge(runner, case.preamble + cand + FINISH).fails

    return ddmin_text(still, case.section)


# --- Main ----------------------------------------------------------------------


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", help="where results.json and the failing programs go")
    ap.add_argument("--emit", help="write every program to this directory and run nothing")
    ap.add_argument("--kairo", help="compiler (default: KAIRO_BIN, else the newest release build)")
    ap.add_argument("--filter", default="*", help="glob over shape.owner")
    ap.add_argument("-j", "--jobs", type=int, default=1)
    ap.add_argument("--timeout", type=float, default=120)
    ap.add_argument("--no-reduce", action="store_true")
    ap.add_argument("--reduce-budget", type=int, default=40)
    ap.add_argument("kairo_args", nargs="*", help="after --: flags added to every compile")
    a = ap.parse_args()
    todo = [c for c in cases() if fnmatch.fnmatch(c.name, a.filter)]
    if not todo:
        sys.exit(f"destroy_fuzz: nothing matches {a.filter}")
    if a.emit:
        d = Path(a.emit)
        d.mkdir(parents=True, exist_ok=True)
        for c in todo:
            (d / f"{c.name}.k").write_text(c.preamble + c.section + FINISH, newline="\n")
            if c.plain:
                (d / f"{c.name}.plain.k").write_text(c.preamble + c.plain + FINISH, newline="\n")
        print(f"{len(todo)} programs in {d}")
        return 0
    if not a.out:
        ap.error("--out or --emit is required")
    out = Path(a.out).resolve()
    (out / "fail").mkdir(parents=True, exist_ok=True)
    runner = Runner(find_kairo(a.kairo), a.timeout, out / ".work", a.kairo_args)
    runner.work.mkdir(parents=True, exist_ok=True)

    def one(c: Case) -> tuple[Case, Verdict, Verdict | None]:
        got = judge(runner, c.preamble + c.section + FINISH)
        plain = judge(runner, c.preamble + c.plain + FINISH) if c.plain else None
        for v, sec, suffix in ((got, c.section, ""), (plain, c.plain, ".plain")):
            if v and (v.fails or v.rejected):
                (out / "fail" / f"{c.name}{suffix}.k").write_text(c.preamble + sec + FINISH)
        return c, got, plain

    results = []
    with cf.ThreadPoolExecutor(a.jobs) as ex:
        for c, got, plain in ex.map(one, todo):
            results.append((c, got, plain))
            note = got.brief() + (f"  (plain: {plain.brief()})" if plain and (plain.fails or plain.rejected) else "")
            print(f"{c.name}: {note}", flush=True)

    # One failure per (shape, what went wrong), naming every owner that shows it.
    groups: dict[tuple[str, str], list] = {}
    for c, got, plain in results:
        for v, form in ((got, ""), (plain, " (plain form)")):
            if v and v.fails:
                groups.setdefault((c.shape + form, ", ".join(v.fails)), []).append(c)
    def report(group) -> dict:
        (title, what), cs = group
        c, plain = cs[0], title.endswith(" (plain form)")
        path = out / "fail" / f"{c.name}{'.plain' if plain else ''}.k"
        section = c.plain if plain else c.section
        if not a.no_reduce:
            section = reduce(runner, dataclasses.replace(c, section=section), what.split(", ")[0],
                             a.reduce_budget)
            path = path.with_suffix(".min.k")
            path.write_text(c.preamble + section + FINISH)
        return {"shape": title, "what": what, "owners": [x.owner for x in cs], "file": str(path),
                "program": section, "command": f"{runner.kairo} {path} -o /tmp/p && /tmp/p"}

    with cf.ThreadPoolExecutor(a.jobs) as ex:
        failures = list(ex.map(report, groups.items()))

    moves = []
    for c, got, plain in results:
        if plain and not got.rejected and not plain.rejected:
            a3, b3 = (got.moves, got.copies, got.empties), (plain.moves, plain.copies, plain.empties)
            if got.moves > plain.moves or got.copies > plain.copies:
                moves.append({"case": c.name, "moves/copies/emptied": a3, "plain": b3})
    rejected = [{"case": f"{c.name}{f}", "error": v.rejected}
                for c, got, plain in results for v, f in ((got, ""), (plain, " (plain)")) if v and v.rejected]
    (out / "results.json").write_text(json.dumps({
        "kairo": str(runner.kairo), "failures": failures, "extra_moves": moves, "rejected": rejected,
        "cases": {c.name: {"result": got.brief(), "moves": got.moves, "copies": got.copies,
                           "emptied": got.empties} for c, got, _ in results}}, indent=1))
    shutil.rmtree(runner.work, ignore_errors=True)

    for f in failures:
        print(f"\n=== {f['shape']}: {f['what']}  [{', '.join(f['owners'])}]\n{f['command']}\n{f['program']}", end="")
    print("\nmoves over the plain form (moves, copies, emptied destructor runs):")
    for m in moves:
        print(f"  {m['case']}: {m['moves/copies/emptied']} against {m['plain']}")
    print("rejected by the compiler:")
    for r in rejected:
        print(f"  {r['case']}: {r['error']}")
    print(f"{len(results)} shapes: {len(failures)} failure(s), {len(moves)} with extra moves or copies, "
          f"{len(rejected)} rejected")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
