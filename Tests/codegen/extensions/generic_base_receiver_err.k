// An extension whose target the base instance does not match gives a class
// deriving that base nothing: `extend <T> P<*T>` through a P<i32>.

class <T> P { pub var v: i32 = 0 }

extend <T> P<*T> {
    pub fn pointee(self) -> i32 {
        return sizeof T as i32
    }

    pub static fn width() -> i32 {
        return sizeof T as i32
    }
}

class N derives P<i32> { }

fn main() -> i32 {
    var n = N()
    return n.pointee() + N::width()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: generic_base_receiver_err.k:20:12: error [SC063E]: no matching overload for call to 'pointee'
// CHECK: generic_base_receiver_err.k:7:9: note [I900N]: candidate not viable: the receiver is not an instance this extension applies to
// CHECK: generic_base_receiver_err.k:20:26: error [SC063E]: no matching overload for call to 'width'
