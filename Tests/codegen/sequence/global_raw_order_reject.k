// The globals whose initializer must run as written and is still refused:
// a `thread` global (each thread's object is made where that thread first
// reaches it), an array global, a global with an attribute (`@align`
// describes the object the name declares), and a record's `static` field.
// Each is SC001E. An `eval` global never needs the build: its field values
// are constant evaluations, which no other field can observe, so its
// fields run in declaration order with nothing to report. A `var` and a
// `static` global of the same value are built in place.

var seq: i32 = 0

fn step(d: i32) -> i32 {
    seq = seq * 10 + d
    return d
}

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

struct PinS { var v: i32; var p: Pin }
struct ES { var v: i32; var p: EPin }

eval fn twice(x: i32) -> i32 { return x * 2 }

eval K = 3

thread per_thread = PinS { p: Pin(step(1)), v: step(2) }
var arr: [PinS; 1] = [PinS { p: Pin(step(1)), v: step(2) }]
@align(64) var aligned = PinS { p: Pin(step(1)), v: step(2) }

class Holder {
    static held: PinS = PinS { p: Pin(step(1)), v: step(2) }
}

eval CONSTANT = ES { p: EPin(twice(K)), v: twice(K + 1) }
var built = PinS { p: Pin(step(1)), v: step(2) }
static stat = PinS { p: Pin(step(1)), v: step(2) }

fn main() -> i32 {
    return built.v + stat.v + aligned.v + arr[0].v + per_thread.v + CONSTANT.v
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=GONE
// GONE-NOT: internal compiler error
// The `eval` global, the `var` and the `static` one.
// GONE-NOT: global_raw_order_reject.k:48:{{[0-9]+}}: error
// GONE-NOT: global_raw_order_reject.k:49:{{[0-9]+}}: error
// GONE-NOT: global_raw_order_reject.k:50:{{[0-9]+}}: error
// A `thread` global, an array global, an `@align` global, a `static` field.
// CHECK: global_raw_order_reject.k:40:45: error [SC001E]: this field cannot run in the order written
// CHECK: global_raw_order_reject.k:40:28: note [SC001N]: written before it, but declared after it; write the fields in declaration order
// CHECK: global_raw_order_reject.k:41:47: error [SC001E]: this field cannot run in the order written
// CHECK: global_raw_order_reject.k:41:30: note [SC001N]: written before it, but declared after it; write the fields in declaration order
// CHECK: global_raw_order_reject.k:42:50: error [SC001E]: this field cannot run in the order written
// CHECK: global_raw_order_reject.k:42:33: note [SC001N]: written before it, but declared after it; write the fields in declaration order
// CHECK: global_raw_order_reject.k:45:49: error [SC001E]: this field cannot run in the order written
// CHECK: global_raw_order_reject.k:45:32: note [SC001N]: written before it, but declared after it; write the fields in declaration order
