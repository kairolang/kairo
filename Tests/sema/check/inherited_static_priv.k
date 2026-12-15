// Naming a static of a generic base through a derived class keeps the
// member's own visibility: a `priv` one stays its file's, in the derived
// class's body too, and a `prot` one is for classes deriving the base.
// inputs/inherited_static_priv_lib.k declares them.

import inputs::inherited_static_priv_lib::*

class IntSlot derives Slot<i32> {
    pub static fn call() -> i32 {
        return IntSlot::secret()
    }

    pub static fn read() -> i32 {
        return Self::hidden
    }

    pub static fn allowed() -> i32 {
        return IntSlot::guarded()
    }
}

fn main() -> i32 {
    return IntSlot::secret() + IntSlot::guarded() + IntSlot::allowed()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: {{.*}}inherited_static_priv.k:10:23: error [SC242E]: method 'secret' of 'Slot' is private
// CHECK: {{.*}}inherited_static_priv.k:14:20: error [SC242E]: static member 'hidden' of 'Slot' is private
// CHECK: {{.*}}inherited_static_priv.k:23:19: error [SC242E]: method 'secret' of 'Slot' is private
// CHECK: {{.*}}inherited_static_priv.k:23:39: error [SC242E]: method 'guarded' of 'Slot' is protected
