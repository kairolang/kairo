// enable_if_record_fields.k for records in a module: an unmarked field of
// a class with a constructor is `prot` by default there, and `prot` in a
// module is public to C++, so `has_a<T>` finds it in the record and in
// Sema's stand-in alike; so does a written `prot` field. A `priv` field
// stays hidden in both: the other overload.

ffi "c++" import "../field_probe.h"

class Unmarked {
    var a: i32 = 5
    fn Unmarked(self) { }
}

class Prot {
    prot var a: i32 = 7
    fn Prot(self) { }
}

class Hidden {
    priv var a: i32 = 3
    fn Hidden(self) { }
}

fn main() -> i32 {
    var u = Unmarked()
    var p = Prot()
    var h = Hidden()
    var r = field_a(u) // 5: an unmarked field, `prot` by default
    r += field_a(p) // 7: a written `prot` field
    r += field_a(h) // 100: a `priv` field is no member to the template
    return r        // 112
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=WARN --allow-empty
// WARN-NOT: I012W
// WARN-NOT: error
// RUN: %t.exe; test $? -eq 112
