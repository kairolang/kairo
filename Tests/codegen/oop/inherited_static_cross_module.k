// `prot` statics of a generic base in another module
// (inputs/inherited_static_lib.k), named through the derived class inside
// its own methods, and a `pub` one from outside: each is the base
// instance's.
//
// Each check returns its own code on failure; 0 is a pass.

import inputs::inherited_static_lib::*

class IntSlot derives Slot<i32> {
    pub static fn run() -> i32 {
        IntSlot::used += 1
        return IntSlot::size() * 10 + Self::used
    }
}

class <U> PointerSlot derives Slot<*U> {
    pub static fn run() -> i32 {
        return Self::size() * 10 + PointerSlot::used
    }
}

fn main() -> i32 {
    if IntSlot::run() != 43 {
        return 1
    }

    if PointerSlot<i32>::run() != (sizeof *i32 as i32) * 10 + 2 {
        return 2
    }

    if IntSlot::twice() != 8 {
        return 3
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
