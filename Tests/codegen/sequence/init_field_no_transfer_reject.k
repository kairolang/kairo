// The negative of init_field_no_transfer_run.k: a field whose type can be
// neither copied nor moved is built in place, in declaration order. A
// field written after it with an effect, but declared before it, would
// have to run after it and be built before it; that initializer is
// refused with a note at the field written first, never handed on to
// fail in the backend.

class Pin {
    pub var v: i32 = 0
    fn Pin(self) { }
    fn Pin(self, v: i32) { self.v = v }
    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

struct PinS { var v: i32; var p: Pin }
struct Outer { var n: i32; var pin: PinS }
enum E { A { n: i32, p: Pin }, B }

fn say(x: i32) -> i32 { return x }

fn flat() -> i32 {
    var s = PinS { p: Pin(4), v: say(3) }
    return s.v
}

fn nested() -> i32 {
    var o = Outer { pin: PinS { v: 3 }, n: say(1) }
    return o.n
}

fn variant() {
    var e = E::A { p: Pin(), n: say(1) }
}

fn main() -> i32 {
    return flat() + nested()
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --check-prefix=ICE
// ICE-NOT: internal compiler error
// CHECK: init_field_no_transfer_reject.k:23:31: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_no_transfer_reject.k:23:20: note [SC001N]: written before it, but declared after it
// CHECK: init_field_no_transfer_reject.k:28:41: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_no_transfer_reject.k:28:21: note [SC001N]: written before it, but declared after it
// A variant's payload keeps no field names, so its two sites are the values.
// CHECK: init_field_no_transfer_reject.k:33:33: error [SC001E]: this field cannot run in the order written
// CHECK: init_field_no_transfer_reject.k:33:23: note [SC001N]: written before it, but declared after it
// CHECK-NOT: CL001E
