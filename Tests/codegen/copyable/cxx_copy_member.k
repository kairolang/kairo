// An imported C++ record whose own `copy` has another shape (std::string's
// `copy(char*, size_type, size_type)`, OddCopy's `copy(int)`) still meets
// the Copyable lang item through its copy constructor: that member is C++'s
// operation, not Kairo's `copy`. So a std::string keys `m[k] = v`, and
// `copy(s)` and a bound's `x.copy()` run the copy constructor, while a
// concrete `o.copy(1)` still calls the C++ member.
ffi "c++" import "cxx_copy_member.h"

fn <T impl Copyable> dup(const x: T) -> T {
    return x.copy()
}

fn main() -> i32 {
    var m: {cxx::std::string: i32}
    m[make_str(3)] = 3
    m[make_str(5)] = 5
    var s = make_str(2)
    var t = dup(s)
    var u = copy(s)
    var o = make_odd(4)
    var p = dup(o)
    if m[make_str(3)] != 3 || m.size() != 2 || t.size() != 2 || u.size() != 2 {
        return 1
    }

    if p.n != 4 || o.copy(1) != 5 {
        return 2
    }

    return 100
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 100
