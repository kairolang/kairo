// An imported overload pair split by SFINAE on a member of a Kairo record.
// Sema asks clang about a Kairo record through a stand-in that has the
// record's fields; a field the emitted record has public is found by its
// own name there, so `has_a<T>` reads the same as on the real record and
// Sema records the overload clang calls. A private field is no member a
// template can name in either: the other overload, in both.

ffi "c++" import "field_probe.h"

class Pub {
    pub var a: i32 = 0
    fn Pub(self, a: i32) {
        self.a = a
    }
}

class Hidden {
    priv var a: i32 = 3
    fn Hidden(self) { }
}

struct Plain {
    var a: i32 = 2
}

class NoCtor {
    var a: i32 = 4
}

class <T> Gen {
    pub var a: T
    fn Gen(self, a: T) {
        self.a = a
    }
}

fn main() -> i32 {
    var p = Pub(1)
    var h = Hidden()
    var s = Plain()
    var n = NoCtor()
    var g = Gen<i32>(8)
    var r = field_a(p)  // 1: a public field
    r += field_a(h) // 100: a private one is no member to the template
    r += field_a(s) // 2: a struct's fields are public
    r += field_a(n) // 4: so are those of a class with no constructor
    r += field_a(g) // 8: a generic record's instance
    return r        // 115
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -fsema-agreement -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=WARN --allow-empty
// WARN-NOT: I012W
// WARN-NOT: error
// RUN: %t.exe; test $? -eq 115
