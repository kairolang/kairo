// A C++ file includes an emitted header with macros of names the header
// declares already defined: an object-like `HANGUP` and `tally`, as <signal.h>
// defines SIGINT on Darwin, and a function-like `Yield()` and `min(a, b)`, as
// windows.h does. The header pushes and undefines each name it spells after
// its includes and pops them at its end, so it compiles, its functions are
// called by their own names, and the includer's macros hold after it.
// `WIDTH` comes from the header's own include of the C header the module
// imports, and Box's rebuilding `op =` makes the header include <new>: the
// names are undefined after the last include, not before.

ffi "c" import "emit_headers_macro_guard.h"

pub enum Signal derives i32 {
    HANGUP    = 1,
    INTERRUPT = 2,
}

pub fn Yield() -> i32 {
    return 7
}

pub fn min(a: i32, b: i32) -> i32 {
    return if (a < b) => a else => b
}

pub fn tally(s: Signal) -> i32 {
    return s as i32
}

pub fn WIDTH() -> i32 {
    return 5
}

pub class Box {
    pub var v: i32
    pub fn Box(self, v: i32) {
        self.v = v
    }

    @copy
    fn Box(self, const other: Self) {
        self.v = other.v + 10
    }

    fn op finally(self) {
        self.v = 0
    }
}

// --- lit wiring ---
// REQUIRES: kcc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: %FileCheck %s --check-prefix=HDR < %t.d/h/emit_headers_macro_guard.hh
// RUN: printf '#define HANGUP 99\n#define tally 98\n#define Yield() nope\n#define min(a, b) oops\n#include "h/emit_headers_macro_guard.hh"\nstatic_assert(HANGUP == 99 && tally == 98 && WIDTH == 4, "macros restored");\n#undef tally\n#undef WIDTH\nint main() { int y = (emit_headers_macro_guard::Yield)(); int m = (emit_headers_macro_guard::min)(3, 4); int c = (emit_headers_macro_guard::tally)(emit_headers_macro_guard::Signal::INTERRUPT); int w = (emit_headers_macro_guard::WIDTH)(); emit_headers_macro_guard::Box a(1), b(2); a = b; return y == 7 && m == 3 && c == 2 && w == 5 && a.v == 12 ? 0 : 1; }\n' > %t.d/use.cc
// RUN: %kcc -std=c++23 -I %t.d -I %t.d/h %t.d/use.cc %s -o %t.exe
// RUN: %t.exe

// HDR-NOT: kairo_macro_guard
// HDR-NOT: push_macro
// HDR: #include "{{.*}}emit_headers_macro_guard.h"
// HDR-NOT: push_macro
// HDR: #include <new>
// HDR-NEXT: #pragma push_macro(
// HDR-NOT: push_macro("__
// HDR: #pragma push_macro("WIDTH")
// HDR: #undef WIDTH
// HDR: #pragma pop_macro("HANGUP")
// HDR-NOT: kairo_macro_guard
