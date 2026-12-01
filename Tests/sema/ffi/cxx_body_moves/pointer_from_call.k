// A pointer a call returns reaches the object the call was given: through a
// method on the object (`h.get()`) or a by-pointer argument (`same(&x)`), a
// body that moves `*q` moves the object. A pointer from another object, or one
// a method returns that points at its argument, does not move the receiver.

ffi "c++" import "inputs/ptr_from_call.h"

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

fn getter() -> i32 {
    var h = Holder<Res>()
    steal_via_getter(&h)
    return h.t.id
}

fn free_call() -> i32 {
    var r = Res(1)
    steal_via_free_call(&r)
    return r.id
}

fn getter_inline() -> i32 {
    var h = Holder<Res>()
    steal_via_getter_inline(&h)
    return h.t.id
}

fn other_object() -> i32 {
    var h = Holder<Res>()
    var o = Holder<Res>()
    steal_from_other(&h, &o)
    return h.t.id
}

fn other_address() -> i32 {
    var h = Holder<Res>()
    var r = Res(2)
    steal_via_other(&h, &r)
    return h.t.id + r.id
}

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only -fno-strict-cxx-moves 2>&1 || true; } | %FileCheck %s
// CHECK: pointer_from_call.k:23:12: error [SC052E]: 'h' is used after being moved
// CHECK: pointer_from_call.k:22:5: note {{.*}}: 'h' was moved here, by the call to 'steal_via_getter'
// CHECK: pointer_from_call.k:29:12: error [SC052E]: 'r' is used after being moved
// CHECK: pointer_from_call.k:28:5: note {{.*}}: 'r' was moved here, by the call to 'steal_via_free_call'
// CHECK: pointer_from_call.k:35:12: error [SC052E]: 'h' is used after being moved
// CHECK: pointer_from_call.k:34:5: note {{.*}}: 'h' was moved here, by the call to 'steal_via_getter_inline'
// CHECK-NOT: 'h' is used after being moved
// CHECK: pointer_from_call.k:49:21: error [SC052E]: 'r' is used after being moved
// CHECK: pointer_from_call.k:48:5: note {{.*}}: 'r' was moved here, by the call to 'steal_via_other'
// CHECK-NOT: error
