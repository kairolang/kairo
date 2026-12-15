// A field whose type has a constructor or a destructor keeps its place in
// the stored order; the plain fields between two such fields are ordered
// among themselves. A record that order stores in less padding is
// reported only under -Wfield-order. One whose fields still leave padding
// that declaring them in another order removes is reported without it,
// with that order. A reordered record cannot cross an `ffi "c"` signature.

class Guard {
    pub var id: i32 = 0
    fn Guard(self) { }
    @move fn Guard(self, other: Self) = default
    fn op finally(self) { }
}

struct Held {
    var a:      u8
    var b:      u64
    var first:  Guard
    var c:      u8
    var d:      u64
    var second: Guard
}

struct Wall { var a: u8; var g: Guard; var b: u64; var c: u8 }

@layout(declared)
struct Kept {
    var a:     u8
    var b:     u64
    var first: Guard
    var c:     u8
}

ffi "c" fn take_held(h: *Held) -> i32

ffi "c" fn take_kept(k: *Kept) -> i32

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -A SC394E 2>&1 || true; } | %FileCheck %s --check-prefix=PLAIN --implicit-check-not="OPT003W]: 'Held'"
// PLAIN: field_order_ctor_field.k:24:8: warning [OPT003W]: 'Wall' is 24 bytes; ordered by alignment it would be 16
// PLAIN: field_order_ctor_field.k:24:19: note [OPT003N]: order the fields b, g, a, c
// PLAIN: field_order_ctor_field.k:27:8: warning [OPT003W]: 'Kept' is 24 bytes; ordered by alignment it would be 16
// PLAIN: field_order_ctor_field.k:28:9: note [OPT003N]: order the fields b, first, a, c

// RUN: { %kairo %s --type-check-only -A SC394E -Wfield-order 2>&1 || true; } | %FileCheck %s --check-prefix=ALL
// ALL: field_order_ctor_field.k:15:8: warning [OPT003W]: 'Held' is 40 bytes in declaration order; its fields are stored reordered, in 32
// ALL: field_order_ctor_field.k:16:9: note [OPT003N]: stored in the order b, a, first, d, c, second
// ALL: field_order_ctor_field.k:24:8: warning [OPT003W]: 'Wall' is 24 bytes; ordered by alignment it would be 16

// RUN: { %kairo %s --type-check-only -A OPT003W 2>&1 || true; } | %FileCheck %s --check-prefix=FFI --implicit-check-not="error ["
// FFI: field_order_ctor_field.k:34:25: error [SC394E]: 'Held' stores its fields in another order than it declares them, so it cannot cross an 'ffi "c"' signature: C reads them in declared order
// FFI-NEXT: fix-it:"{{.*}}field_order_ctor_field.k":{15:1-15:1}:"@layout(declared) "
// FFI-NEXT: field_order_ctor_field.k:15:8: note [SC394N]: 'Held' is declared here, and its fields are reordered to leave less padding
