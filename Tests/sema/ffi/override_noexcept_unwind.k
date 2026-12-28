// A Kairo override of a `noexcept` C++ virtual function cannot be `@unwind`:
// its exception specification would be laxer than the one of the base. An
// override without the mark is accepted and runs through the C++ base.

import std::io
ffi "c++" import "inputs/noexcept_override.hpp"

class Loud derives Quiet {
    override fn get(self) -> i32 { return 2 }
}

eval if defined!(BAD) {
    class Thrower derives Quiet {
        @unwind override fn get(self) -> i32 { return 3 }
    }
}

fn main() -> i32 {
    var l = Loud()
    std::io::println(f"{read_quiet(&l)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: { %kairo %s -DBAD -o %t.bad 2>&1 || true; } | %FileCheck %s --check-prefix=BAD
// CHECK: 2
// BAD: override_noexcept_unwind.k:{{[0-9]+}}:{{[0-9]+}}: error [{{[A-Z0-9]+}}]: exception specification of overriding function is more lax than base version
