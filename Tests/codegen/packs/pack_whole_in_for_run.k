// Inside `for x in xs` a pack written expanded as the argument of a pack
// parameter (`Seq<T...>`) is still the whole pack: it is the type of the
// pack, not of the element the body is on.

class <...E> Seq { pub var n: i32 }

fn <...T> count(...args: T) -> i32 {
    var n = 0
    for arg in args {
        var s = Seq<T...> { n: 2 }
        n += s.n
    }
    return n
}

fn main() -> i32 { return count(1, 2.5, true) }    // 6

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX: ::Seq<T ...> s = ::{{.*}}Seq<T ...> {

// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 6
