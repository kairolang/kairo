ffi "c++" import "ffi_define_foreign_ns_member.h"

fn ns::R::x(self) -> i32 { return self.v + 40 }
static fn ns::R::twice(a: i32) -> i32 { return a * 2 }

fn main() -> i32 {
    var r = ns::R()
    // C++: 41 + 6 = 47; Kairo: 41
    return from_cxx(&r) + r.x()
}

// --- lit wiring -----------------------------------------------------------
// `fn ns::R::x` defines the member of a C++ struct in a C++ namespace. `R`
// is in the header's table, so the qualifier is looked up by its spelling
// there; with this file's index for `R` it was R025E "no member named 'R'"
// unless the two indexes happened to agree.
//
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 88
