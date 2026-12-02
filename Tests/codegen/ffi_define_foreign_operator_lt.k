ffi "c++" import "ffi_define_foreign_operator_lt.h"

fn Key::op <(const self, o: Key) -> bool { return self.v < o.v }

fn main() -> i32 {
    var a = Key()
    var b = Key()
    a.v = 1
    b.v = 2
    // C++: 10; Kairo: 1
    return from_cxx(a, b) + (if (a < b) => (1) else => (0))
}

// --- lit wiring -----------------------------------------------------------
// A Kairo definition of a C++-declared `operator<` is written out like any
// other member definition. The `<` in the operator's name is no template
// argument list; read as one, the definition went nowhere and the link
// failed on `Key::operator<(Key const&) const`.
//
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 11
