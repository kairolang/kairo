// A NON_TRANSFER value (copy and move both deleted, or a record whose field
// or payload is one) cannot leave a name by value: a returned local or
// by-value parameter would be moved (SC051E), a returned `const` parameter
// or global copied (SC182E), and an `if` or `match` arm that names a local
// moves into the expression's value while one that names any other place
// copies (moves.mdx, Copy or move: the type decides; ownership.mdx,
// NON_TRANSFER types). Each is refused at the name, not left to the build.

class Pin {
    pub var v: i32 = 0
    pub fn Pin(self) {}
    pub fn Pin(self, x: i32) { self.v = x }
    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

struct PinS {
    var v: i32
    var p: Pin
}

enum Held {
    Some { p: Pin },
    None,
}

var g_pin: Pin = Pin(3)

fn ret_local() -> Pin {
    var p = Pin(1)
    return p
}

fn ret_local_struct() -> PinS {
    var s = PinS { v: 1 }
    return s
}

fn ret_param(p: Pin) -> Pin {
    return p
}

fn ret_body(p: Pin) -> Pin = p

fn ret_nullable() -> Pin? {
    var p = Pin(1)
    return p
}

fn ret_enum() -> Held {
    var h = Held::Some { p: Pin(1) }
    return h
}

fn ret_tuple() -> (Pin, i32) {
    var t = (Pin(1), 2)
    return t
}

fn ret_const_param(const p: Pin) -> Pin {
    return p
}

fn ret_global() -> Pin {
    return g_pin
}

fn ret_if_arm(c: bool) -> Pin {
    var a = Pin(1)
    return if c => Pin(2) else => a
}

fn ret_match_arm(c: i32) -> Pin {
    var a = Pin(1)
    return match c { case 0 => Pin(2) default => a }
}

fn init_if_field(c: bool, s: *PinS, t: *PinS) -> i32 {
    var x = if c => s->p else => t->p
    return x.v
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
//
// CHECK:      non_transfer_by_value_reject.k:31:12: error [SC051E]: cannot move a value of type 'Pin': its move constructor is deleted
// CHECK-NEXT: non_transfer_by_value_reject.k:14:11: note [{{[A-Z0-9]+}}]: the move constructor is deleted here
// CHECK:      non_transfer_by_value_reject.k:36:12: error [SC051E]: cannot move a value of type 'PinS': its field 'p' is not movable
// CHECK-NEXT: non_transfer_by_value_reject.k:19:{{[0-9]+}}: note [{{[A-Z0-9]+}}]: field 'p' cannot be moved
// CHECK:      non_transfer_by_value_reject.k:40:12: error [SC051E]: cannot move a value of type 'Pin'
// CHECK:      non_transfer_by_value_reject.k:43:30: error [SC051E]: cannot move a value of type 'Pin'
// CHECK:      non_transfer_by_value_reject.k:47:12: error [SC051E]: cannot move a value of type 'Pin'
// CHECK:      non_transfer_by_value_reject.k:52:12: error [SC051E]: cannot move a value of type 'Held': {{.*}}not movable
// CHECK:      non_transfer_by_value_reject.k:57:12: error [SC051E]: cannot move a value of type
// CHECK:      non_transfer_by_value_reject.k:61:12: error [SC182E]: cannot copy a value of type 'Pin': its copy constructor is deleted
// CHECK-NEXT: non_transfer_by_value_reject.k:13:11: note [{{[A-Z0-9]+}}]: the copy constructor is deleted here
// CHECK:      non_transfer_by_value_reject.k:65:12: error [SC182E]: cannot copy a value of type 'Pin'
// CHECK:      non_transfer_by_value_reject.k:70:35: error [SC051E]: cannot move a value of type 'Pin'
// CHECK:      non_transfer_by_value_reject.k:75:50: error [SC051E]: cannot move a value of type 'Pin'
// CHECK:      non_transfer_by_value_reject.k:79:21: error [SC182E]: cannot copy a value of type 'Pin'
// CHECK:      non_transfer_by_value_reject.k:79:34: error [SC182E]: cannot copy a value of type 'Pin'
