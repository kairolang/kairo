// An `unsafe` prefix on a construction changes which constructor runs and
// nothing about who owns the object: `@create unsafe Pin(1)` builds it on
// the heap, held through the pointer, and a returned `unsafe Pin(1)` is the
// return value, reported once at the return type and not as a temporary.

class Pin {
    pub var v: i32
    pub fn Pin(self, v: i32) unsafe {
        self.v = v
    }

    fn op finally(self) = delete
}

fn heap() -> *Pin {
    return @create unsafe Pin(1)
}

fn value() -> Pin {
    return unsafe Pin(2)
}

fn temp() -> i32 {
    return (unsafe Pin(3)).v
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: undestroyable_unsafe_prefix.k:19:15: error [SC486E]: function 'value' returns a 'Pin' by value, which cannot be destroyed: its destructor is deleted
// CHECK: undestroyable_unsafe_prefix.k:24:{{[0-9]+}}: error [SC486E]: a temporary 'Pin' cannot be destroyed: its destructor is deleted
