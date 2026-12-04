// Where an initializer that cannot run as written in any value built whole
// is still refused once borrowed temporaries are built in the order
// written: a value passed by value (the callee owns it, so there is no
// storage of the caller's to build it in), an array literal argument, a
// temporary in a `for` header (it lives until the loop ends, and one under
// an arm of the header has a slot only a value built whole can fill), and
// a generic body's initializer whose field values are typed only per
// instance, written against declaration order where no local holds it.
// Each is SC001E, with a note that says a local would build it as
// written. The same value passed to a `const` parameter is built.

import std::io::println

class Pin {
    pub var v: i32 = 0
    fn Pin(self) { }
    fn Pin(self, v: i32) { self.v = v }
    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

fn say(x: i32) -> i32 {
    println(f"say {x}")
    return x
}

struct PinS { var v: i32; var p: Pin }

fn show(const s: PinS) -> i32 { return s.v }

fn take(s: PinS) -> i32 { return s.v }

fn first(const a: [PinS; 1]) -> i32 { return a[0].v }

fn twice(const s: PinS) -> [i32] {
    var out: [i32]
    out.push(s.v)
    out.push(s.v)
    return out
}

fn by_value() -> i32 {
    return take(PinS { p: Pin(1), v: say(2) })
}

fn array_argument() -> i32 {
    return first([PinS { p: Pin(1), v: say(2) }])
}

fn header() -> i32 {
    var sum = 0
    for x in twice(PinS { p: Pin(1), v: say(2) }) {
        sum += x
    }

    return sum
}

fn borrowed() -> i32 {
    return show(PinS { p: Pin(1), v: say(2) })
}

class Box {
    pub var v: i32 = 0
    fn get(self, const s: string) -> i32 {
        println(s)
        return self.v
    }
}

struct Ab { var a: i32; var b: i32 }

fn <T: type> per_instance(x: T) -> Ab {
    return Ab { b: x.get("b"), a: x.get("a") }
}

fn main() -> i32 {
    var b = Box()
    var ab = per_instance(b)
    return by_value() + array_argument() + header() + borrowed() + ab.a
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: { %kairo %s -fduck-generics -o %t.exe 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s -fduck-generics -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=GONE
// GONE-NOT: internal compiler error
// GONE-NOT: I003E
// A value passed by value.
// CHECK-DAG: init_field_raw_order_left_reject.k:43:35: error [SC001E]: this field cannot run in the order written: a field whose type cannot be moved is built in place
// CHECK-DAG: init_field_raw_order_left_reject.k:43:24: note [SC001N]: written before it, but declared after it; write the fields in declaration order, or initialize a local with this value: a local is built in the order written
// An array literal argument.
// CHECK-DAG: init_field_raw_order_left_reject.k:47:37: error [SC001E]: this field cannot run in the order written: a field whose type cannot be moved is built in place
// CHECK-DAG: init_field_raw_order_left_reject.k:47:26: note [SC001N]: written before it, but declared after it; write the fields in declaration order, or initialize a local with this value: a local is built in the order written
// A temporary in a `for` header.
// CHECK-DAG: init_field_raw_order_left_reject.k:52:38: error [SC001E]: this field cannot run in the order written: a field whose type cannot be moved is built in place
// CHECK-DAG: init_field_raw_order_left_reject.k:52:27: note [SC001N]: written before it, but declared after it; write the fields in declaration order, or initialize a local with this value: a local is built in the order written
// Typed only per instance.
// CHECK-DAG: init_field_raw_order_left_reject.k:74:32: error [SC001E]: this field cannot run in the order written: a field whose type is known only per instance of the generic body is left where it is written, so it and the fields after it run in declaration order
// CHECK-DAG: init_field_raw_order_left_reject.k:74:17: note [SC001N]: written before it, but declared after it; write the fields in declaration order, or initialize a local with this value
// The `const` argument is built.
// GONE-NOT: init_field_raw_order_left_reject.k:60:
