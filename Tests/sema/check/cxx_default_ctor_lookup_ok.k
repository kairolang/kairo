// A C++ type has a default when clang's default-constructor lookup finds a
// usable one: an implicit one that builds every member, a constructor
// template whose arguments all have defaults or that takes none, and a
// library type such as `std::string`. A field of it that a constructor
// leaves out is built by that default, and so is a local with no
// initializer.

ffi "c++" import "<string>";
ffi "c++" import "cxx_default_ctor_lookup.h";

class Holder {
    pub var f: Fine
    pub var d: DefaultedTmpl
    pub var v: Variadic
    pub var i: ImplicitOk
    pub var s: cxx::std::string
    pub var k: i32 = 0
    fn Holder(self, k: i32) {
        self.k = k
    }
}

fn main() -> i32 {
    var h = Holder(1)
    var f: Fine
    var d: DefaultedTmpl
    var v: Variadic
    var i: ImplicitOk
    var s: cxx::std::string
    f.x = 5
    // 1 + 2 + 3 + 4 + 5 + 2 + 3 + 4 + 0 + 0 = 24
    var n = h.k + h.d.n + h.v.n + h.i.get() + f.x + d.n + v.n + i.get()
    return if (n + (h.s.size() as i32) + (s.size() as i32) == 24) => 0 else => 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
