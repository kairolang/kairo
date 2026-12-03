// A rooted path `::m::f()` names the file's module `m` from the root and
// calls the same function `m::f()` does: through a nested module, to a
// static of a class in a module, to a module variable, to a member of a
// second `module m` block, from a generic body, and from inside another
// module, where the unrooted `m` would name the inner module first.

import std::io

module m {
    pub fn f() -> i32 {
        return 3
    }

    pub var v: i32 = 7

    pub module n {
        pub fn g() -> i32 {
            return 4
        }
    }

    pub class S {
        var x: i32 = 0
        pub static fn make() -> i32 {
            return 5
        }
    }
}

module m {
    pub fn b() -> i32 {
        return 8
    }
}

fn <T> gen(x: T) -> i32 {
    return ::m::f()
}

module outer {
    module m {
        pub fn f() -> i32 {
            return 30
        }
    }

    pub fn inner() -> i32 {
        return m::f()
    }

    pub fn rooted() -> i32 {
        return ::m::f()
    }
}

fn main() -> i32 {
    io::println(f"rooted {::m::f()} plain {m::f()}")
    io::println(f"nested {::m::n::g()} static {::m::S::make()}")
    io::println(f"inner {outer::inner()} rooted {outer::rooted()}")
    io::println(f"var {::m::v} second {::m::b()} generic {gen(1)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      rooted 3 plain 3
// CHECK-NEXT: nested 4 static 5
// CHECK-NEXT: inner 30 rooted 3
// CHECK-NEXT: var 7 second 8 generic 3
