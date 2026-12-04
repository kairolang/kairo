// The negative of init_field_raw_order_run.k. An initializer whose fields
// cannot run as written in any value built whole (a field that can be
// neither copied nor moved, and a field written after it but declared
// before it) is built field by field only where its storage is a local's
// own. Everywhere else it has no storage of its own to be built in, and
// is refused: an argument, a returned value, a temporary, an element of
// an array local, a value that converts on its way into the local, a
// `for` header's variable, a global, a field's default. So is one whose
// record has a base, a variant's payload, and a local of a constant
// evaluation or of a constructor. The note says a local would do only
// where one would.

import std::io::println

class Pin {
    pub var v: i32 = 0
    fn Pin(self) { }
    fn Pin(self, v: i32) { self.v = v }
    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

class EPin {
    pub var v: i32 = 0
    eval fn EPin(self) { }
    eval fn EPin(self, v: i32) { self.v = v }
    @copy fn EPin(self, const other: Self) = delete
    @move fn EPin(self, other: Self) = delete
}

fn say(x: i32) -> i32 {
    println(f"say {x}")
    return x
}

struct PinS { var v: i32; var p: Pin }
struct ES { var v: i32; var p: EPin }
class Base { pub var b: i32 = 0 }
class Derived derives Base { pub var v: i32 = 0; pub var p: Pin }
enum Held { Empty, Full { v: i32, p: Pin } }
struct Holder { var s: PinS = PinS { p: Pin(1), v: say(2) } }

var global = PinS { p: Pin(1), v: say(2) }

fn show(const s: PinS) -> i32 { return s.v }

fn argument() -> i32 {
    return show(PinS { p: Pin(1), v: say(2) })
}

fn returned() -> PinS {
    return PinS { p: Pin(1), v: say(2) }
}

fn temporary() -> i32 {
    return PinS { p: Pin(1), v: say(2) }.v
}

fn array_local() -> i32 {
    var a: [PinS; 1] = [PinS { p: Pin(1), v: say(2) }]
    return a[0].v
}

fn nullable() -> i32 {
    var n: PinS? = PinS { p: Pin(1), v: say(2) }
    return 0
}

fn for_header() -> i32 {
    var sum = 0
    for var s = PinS { p: Pin(1), v: say(2) }; sum < 1; sum += 1 { }
    return sum
}

// The local is built field by field; the argument inside it is not one.
fn argument_in_local() -> i32 {
    var s = PinS { p: Pin(show(PinS { p: Pin(1), v: say(2) })), v: say(3) }
    return s.v
}

fn with_base() -> i32 {
    var d = Derived { p: Pin(1), v: say(2) }
    return d.v
}

fn payload() -> i32 {
    var h = Held::Full { p: Pin(1), v: say(2) }
    return 0
}

eval fn twice(x: i32) -> i32 { return x * 2 }

eval fn constant(n: i32) -> i32 {
    var s = ES { p: EPin(twice(n)), v: twice(n + 1) }
    return s.v + s.p.v
}

class Built {
    pub var n: i32 = 0
    fn Built(self) {
        var s = PinS { p: Pin(1), v: say(2) }
        self.n = s.v
    }
}

fn main() -> i32 {
    var b = Built()
    return argument() + temporary() + array_local() + nullable() + for_header() + argument_in_local() + with_base() + payload() + constant(1) + b.n
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=GONE
// GONE-NOT: internal compiler error
// GONE-NOT: CL001E
// The local of argument_in_local is built as written: only its argument is refused.
// GONE-NOT: init_field_raw_order_reject.k:77:65: error
//
// A field's default and a global.
// CHECK: init_field_raw_order_reject.k:41:49: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_raw_order_reject.k:41:38: note [SC001N]: written before it, but declared after it
// CHECK: init_field_raw_order_reject.k:43:32: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_raw_order_reject.k:43:21: note [SC001N]: written before it, but declared after it
// A value with no storage of its own; a local of the same value has it.
// CHECK: init_field_raw_order_reject.k:48:35: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_raw_order_reject.k:48:24: note [SC001N]: written before it, but declared after it; write the fields in declaration order, or initialize a local with this value: a local is built in the order written
// CHECK: init_field_raw_order_reject.k:52:30: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_raw_order_reject.k:52:19: note [SC001N]: {{.*}}or initialize a local with this value
// CHECK: init_field_raw_order_reject.k:56:30: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_raw_order_reject.k:56:19: note [SC001N]: {{.*}}or initialize a local with this value
// CHECK: init_field_raw_order_reject.k:60:43: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_raw_order_reject.k:60:32: note [SC001N]: {{.*}}or initialize a local with this value
// CHECK: init_field_raw_order_reject.k:65:38: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_raw_order_reject.k:65:27: note [SC001N]: {{.*}}or initialize a local with this value
// CHECK: init_field_raw_order_reject.k:71:35: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_raw_order_reject.k:71:24: note [SC001N]: {{.*}}or initialize a local with this value
// CHECK: init_field_raw_order_reject.k:77:50: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_raw_order_reject.k:77:39: note [SC001N]: {{.*}}or initialize a local with this value
// A record with a base, a variant's payload, a constant evaluation and a
// constructor's local: no local of the value is built field by field.
// CHECK: init_field_raw_order_reject.k:82:34: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_raw_order_reject.k:82:23: note [SC001N]: written before it, but declared after it; write the fields in declaration order{{$}}
// CHECK: init_field_raw_order_reject.k:87:40: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_raw_order_reject.k:87:29: note [SC001N]: written before it, but declared after it; write the fields in declaration order{{$}}
// CHECK: init_field_raw_order_reject.k:94:37: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_raw_order_reject.k:94:18: note [SC001N]: written before it, but declared after it; write the fields in declaration order{{$}}
// CHECK: init_field_raw_order_reject.k:101:35: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_raw_order_reject.k:101:24: note [SC001N]: written before it, but declared after it; write the fields in declaration order{{$}}
