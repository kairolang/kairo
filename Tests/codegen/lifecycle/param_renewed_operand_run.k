// A function gives its by-value parameter a new value through something that
// refers to it: a pointer, an '@inout' argument, a closure, the 'self' of a
// method or an operator. The value the call passed ends then, also where the
// operand was bound to a local ahead of the call because a later operand is a
// call.

ffi "c++" import "inputs/param_renewed_operand.hh"

import self::inputs::param_renewed_operand_lib::{
    Tag,
    ends,
}
import std::io::println

var made:  [i32; 128] = [0; 128]
var ended: [i32; 128] = [0; 128]

/// A value 0 holds nothing; every other one is counted by its number when it
/// is made and when it ends.
fn born(id: i32) {
    if id != 0 {
        made[id as usize] += 1
    }
}

fn died(id: i32) {
    if id != 0 {
        ended[id as usize] += 1
    }
}

/// How often each number made since the last row ended.
fn row(const name: string) {
    var s = name.copy() + ":"
    for var i: usize = 0; i < 128; ++i {
        if made[i] != 0 || ended[i] != 0 {
            s += f" {i} ended {ended[i]} of {made[i]},"
        }

        made[i]  = 0
        ended[i] = 0
    }

    println(s)
}

/// Its move is memberwise and leaves the number too, so only its destructor
/// tells what it holds.
class Hold {
    pub var id: i32

    fn Hold(self, id: i32) {
        self.id = id
        born(id)
    }

    @move fn Hold(self, other: Self) = default

    fn op finally(self) {
        died(self.id)
    }

    fn renew(self) {
        var y = Hold(2)
        self = y
    }

    fn renew_deep(self) {
        self.renew()
    }

    fn renew_lent(self) {
        give(&self)
    }

    fn op += (self, n: i32) {
        var y = Hold(n)
        self = y
    }

    fn op ++ (self) {
        var y = Hold(2)
        self = y
    }

    fn op () (self, n: i32) {
        var y = Hold(n)
        self = y
    }

    fn op - (self) -> i32 {
        self.renew()
        return 1
    }

    fn op [] (self, i: i32) -> i32 {
        self.renew()
        return i
    }

    fn op < (self, n: i32) -> bool {
        self.renew()
        return n > 0
    }

    fn op in (self, n: i32) -> bool {
        self.renew()
        return n > 0
    }

    @implicit fn op as (self) -> i64 {
        self.renew()
        return 1
    }

    fn op as (self) -> i32 {
        self.renew()
        return 1
    }
}

/// It has a part whose old value an assignment drops.
class Box {
    pub var part: Hold

    fn Box(self, part: Hold) {
        self.part = part
    }

    @move fn Box(self, other: Self) = default

    fn renew(self) {
        var y = Hold(2)
        self.part = y
    }

    fn at(self) -> *Hold {
        return &self.part
    }

    fn op []= (self, i: i32, n: i32) {
        var y = Hold(n)
        self.part = y
    }
}

interface Renews {
    fn renew(self)
}

extend Hold impl Renews { }

extend Hold {
    fn renew_ext(self) {
        var y = Hold(2)
        self = y
    }
}

fn give(@inout x: Hold) {
    var y = Hold(2)
    x = y
}

fn <T> set(@inout x: T, y: T) {
    x = y
}

fn op -- (@inout x: Hold) {
    var y = Hold(2)
    x = y
}

fn <T> gen_inout(x: T, c: bool, y: T) {
    set(&x, y)
}

fn <T impl Renews> gen_bound(x: T, c: bool) {
    x.renew()
}

class Taker {
    fn Taker(self) { }

    fn Taker(self, x: Hold, c: bool) {
        give(&x)
    }

    fn take(self, x: Hold, c: bool) {
        x.renew()
    }

    fn take_all(self, x: Hold, c: bool) {
        var f = fn ()|*| {
            x->renew()
        }

        f()
    }
}

@no_inline fn yes() -> bool {
    return true
}

fn by_inout(x: Hold, c: bool) {
    give(&x)
}

fn by_inout_part(x: Box, c: bool) {
    give(&x.part)
}

fn by_pointer(x: Hold, c: bool) {
    var *q = &x
    var y  = Hold(2)
    *q = y
}

fn by_pointer_part(x: Box, c: bool) {
    var *q = &x.part
    var y  = Hold(2)
    *q = y
}

fn by_closure(x: Hold, c: bool) {
    var f = fn ()|*x| {
        var y = Hold(2)
        *x = y
    }

    f()
}

fn by_method(x: Hold, c: bool) {
    x.renew()
}

fn by_method_calls(x: Hold, c: bool) {
    x.renew_deep()
}

fn by_method_lends(x: Hold, c: bool) {
    x.renew_lent()
}

fn by_method_part(x: Box, c: bool) {
    x.renew()
}

fn by_part_method(x: Box, c: bool) {
    x.part.renew()
}

fn by_type_method(x: Hold, c: bool) {
    Hold::renew(x)
}

fn by_extend(x: Hold, c: bool) {
    x.renew_ext()
}

fn by_compound(x: Hold, c: bool) {
    x += 2
}

fn by_increment(x: Hold, c: bool) {
    ++x
}

fn by_call_operator(x: Hold, c: bool) {
    x(2)
}

fn by_subscript(x: Box, c: bool) {
    x[0] = 2
}

fn by_nullable(x: Hold?, c: bool) {
    unwrap!(x).renew()
}

fn by_generic_inout(x: Hold, c: bool) {
    var y = Hold(2)
    set(&x, y)
}

fn by_pointer_from_method(x: Box, c: bool) {
    var *q = x.at()
    var y  = Hold(2)
    *q = y
}

fn by_store_through_method(x: Box, c: bool) {
    var y = Hold(0)
    *x.at() = y
}

fn by_free_decrement(x: Hold, c: bool) {
    --x
}

fn by_closure_method(x: Hold, c: bool) {
    var f = fn ()|*x| {
        x->renew()
    }

    f()
}

fn by_closure_of_all(x: Hold, c: bool) {
    var f = fn ()|*| {
        x->renew()
    }

    f()
}

fn by_closure_part(x: Box, c: bool) {
    var f = fn ()|*| {
        x->part.renew()
    }

    f()
}

fn by_closure_in_closure(x: Hold, c: bool) {
    var g = fn ()|*| {
        var f = fn ()|*| {
            x->renew()
        }

        f()
    }

    g()
}

fn by_closure_names_inner(x: Hold, c: bool) {
    var g = fn ()|*| {
        var f = fn ()|x| {
            x->renew()
        }

        f()
    }

    g()
}

fn by_closure_operator(x: Hold, c: bool) {
    var f = fn ()|*| {
        *x += 2
    }

    f()
}

fn <T impl Renews> by_closure_generic(x: T, c: bool) {
    var f = fn ()|*| {
        x->renew()
    }

    f()
}

fn by_finally(x: Hold, c: bool) {
    finally {
        x.renew()
    }

    yes()
}

fn by_branch(x: Hold, c: bool) {
    if c {
        x.renew()
    }
}

fn by_cxx_reference(x: Hold, c: bool) {
    var y = Hold(0)
    cxx_give(&x, &y)
}

fn by_cxx_pointer(x: Hold, c: bool) {
    var y = Hold(0)
    cxx_store(unsafe &x, &y)
}

fn by_tag(x: Tag, c: bool) {
    x.renew()
}

fn by_negated(x: Hold, c: bool) {
    var n = -x
}

fn by_element_read(x: Hold, c: bool) {
    var n = x[0]
}

fn by_less(x: Hold, c: bool) {
    var n = x < 3
}

fn by_in(x: Hold, c: bool) {
    var n = 3 in x
}

fn by_cast(x: Hold, c: bool) {
    var n = x as i32
}

fn by_cast_part(x: Box, c: bool) {
    var n = x.part as i32
}

fn num(n: i64) { }

fn by_implicit(x: Hold, c: bool) {
    num(x)
}

fn by_implicit_part(x: Box, c: bool) {
    var n: i64 = x.part
}

fn main() -> i32 {
    by_inout(Hold(1), yes())
    row("inout")
    by_inout_part(Box(Hold(1)), yes())
    row("inout part")
    by_pointer(Hold(1), yes())
    row("pointer")
    by_pointer_part(Box(Hold(1)), yes())
    row("pointer part")
    by_closure(Hold(1), yes())
    row("closure")
    by_method(Hold(1), yes())
    row("method")
    by_method_calls(Hold(1), yes())
    row("method calls")
    by_method_lends(Hold(1), yes())
    row("method lends")
    by_method_part(Box(Hold(1)), yes())
    row("method part")
    by_part_method(Box(Hold(1)), yes())
    row("part method")
    by_type_method(Hold(1), yes())
    row("type method")
    by_extend(Hold(1), yes())
    row("extend")
    by_compound(Hold(1), yes())
    row("compound")
    by_increment(Hold(1), yes())
    row("increment")
    by_call_operator(Hold(1), yes())
    row("call operator")
    by_subscript(Box(Hold(1)), yes())
    row("subscript")
    by_nullable(Hold(1), yes())
    row("nullable")
    by_generic_inout(Hold(1), yes())
    row("generic inout")
    by_pointer_from_method(Box(Hold(1)), yes())
    row("pointer from method")
    by_store_through_method(Box(Hold(1)), yes())
    row("store through method")
    by_free_decrement(Hold(1), yes())
    row("free decrement")
    by_closure_method(Hold(1), yes())
    row("closure method")
    by_closure_of_all(Hold(1), yes())
    row("closure of all")
    by_closure_part(Box(Hold(1)), yes())
    row("closure of all, part")
    by_closure_in_closure(Hold(1), yes())
    row("closure in closure")
    by_closure_names_inner(Hold(1), yes())
    row("closure in closure, named")
    by_closure_operator(Hold(1), yes())
    row("closure of all, operator")
    by_closure_generic(Hold(1), yes())
    row("closure of all, generic")
    var taker = Taker()
    taker.take_all(Hold(1), yes())
    row("closure of all, method")
    by_finally(Hold(1), yes())
    row("finally")
    by_branch(Hold(1), yes())
    row("branch")
    by_cxx_reference(Hold(1), yes())
    row("cxx reference")
    by_cxx_pointer(Hold(1), yes())
    row("cxx pointer")
    gen_inout<Hold>(Hold(1), yes(), Hold(2))
    row("generic body")
    gen_bound<Hold>(Hold(1), yes())
    row("generic bound")
    var t = Taker(Hold(1), yes())
    row("construction")
    t.take(Hold(1), yes())
    row("method callee")
    by_negated(Hold(1), yes())
    row("negated")
    by_element_read(Hold(1), yes())
    row("element read")
    by_less(Hold(1), yes())
    row("less")
    by_in(Hold(1), yes())
    row("in")
    by_cast(Hold(1), yes())
    row("cast")
    by_cast_part(Box(Hold(1)), yes())
    row("cast part")
    by_implicit(Hold(1), yes())
    row("implicit")
    by_implicit_part(Box(Hold(1)), yes())
    row("implicit part")
    by_tag(Tag(1), yes())
    println(f"other file: 1 ended {ends[1]}, 2 ended {ends[2]}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: inout: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: inout part: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: pointer: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: pointer part: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: closure: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: method: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: method calls: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: method lends: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: method part: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: part method: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: type method: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: extend: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: compound: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: increment: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: call operator: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: subscript: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: nullable: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: generic inout: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: pointer from method: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: store through method: 1 ended 1 of 1,
// CHECK: free decrement: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: closure method: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: closure of all: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: closure of all, part: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: closure in closure: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: closure in closure, named: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: closure of all, operator: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: closure of all, generic: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: closure of all, method: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: finally: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: branch: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: cxx reference: 1 ended 1 of 1,
// CHECK: cxx pointer: 1 ended 1 of 1,
// CHECK: generic body: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: generic bound: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: construction: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: method callee: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: negated: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: element read: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: less: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: in: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: cast: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: cast part: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: implicit: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: implicit part: 1 ended 1 of 1, 2 ended 1 of 1,
// CHECK: other file: 1 ended 1, 2 ended 1
