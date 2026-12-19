// A pointer to non-const that a Kairo call passes in a C `...` position
// reaches a body that reads it back with `va_arg` as any type it names, so
// the walk cannot say what that body does with the object: the call is not
// known, as when a C++ body passes the object on through `...`. A pointer to
// const is not followed, a declared parameter is asked about as before, and
// an argument that is not a pointer to the object is not the object.

ffi "c++" import "inputs/variadic_direct.h"

class Res {
    pub var id: i32 = 0
    fn Res(self, id: i32) {
        self.id = id
    }

    @move fn Res(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }
}

fn written() -> i32 {
    var h = Res(1)
    steal_va<Res>(1, unsafe &h)
    return h.id
}

fn inferred() -> i32 {
    var g = Res(3)
    var h = Res(4)
    take_va(1, unsafe &g, unsafe &h)
    return h.id
}

fn const_pointer() -> i32 {
    var h = Res(5)
    var cp: unsafe *const Res = unsafe &h
    read_va<Res>(1, cp)
    return h.id
}

fn declared_only() -> i32 {
    var h = Res(6)
    look_va<Res>(unsafe &h)
    return h.id
}

fn other_object() -> i32 {
    var h = Res(7)
    var g = Res(8)
    steal_va<Res>(1, unsafe &g)
    return h.id
}

fn main() -> i32 {
    return written() + inferred() + const_pointer() + declared_only() + other_object()
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only -fstrict-cxx-moves --error-format=basic 2>&1 || true; } | %FileCheck %s --check-prefix=STRICT
// RUN: { %kairo %s --type-check-only -fno-strict-cxx-moves --print-unchecked-assumptions --error-format=basic 2>&1 || true; } | %FileCheck %s --check-prefix=OFF

// STRICT: variadic_direct.k:25:12: error [SC052E]: 'h' is used after being moved
// STRICT: variadic_direct.k:24:5: note {{.*}}: 'h' was moved here, by the call to 'steal_va'
// STRICT: variadic_direct.k:32:12: error [SC052E]: 'h' is used after being moved
// STRICT: variadic_direct.k:31:5: note {{.*}}: 'h' was moved here, by the call to 'take_va'
// STRICT-NOT: error

// OFF: variadic_direct.k:24:5: unchecked assumption: 'steal_va' is assumed not to move out of 'h': it reads a pointer to it from a C `...` argument
// OFF: variadic_direct.k:31:5: unchecked assumption: 'take_va' is assumed not to move out of 'h': it reads a pointer to it from a C `...` argument
// OFF: variadic_direct.k:51:5: unchecked assumption: 'steal_va' is assumed not to move out of 'g': it reads a pointer to it from a C `...` argument
// OFF-NOT: unchecked assumption
// OFF-NOT: error
