// An initializer runs its fields in the order written, not the order they
// are declared in (operators.mdx, "Evaluation order"). A field that reads a
// plain local written before a field that assigns it, but declared after
// that field, reads the old value.
import std::io

struct P { var a: i32; var b: i32 }

fn main() -> i32 {
    var x = 1
    var p = P { b: x, a: ({ x = 5; 2; }) }
    io::println(f"named: a={p.a} b={p.b}")

    x = 1
    var q: P = { .b: x, .a: ({ x = 5; 2; }) }
    io::println(f"anonymous: a={q.a} b={q.b}")

    var n = 1
    var r = P { b: n, a: n++ }
    io::println(f"increment: a={r.a} b={r.b} n={n}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT --match-full-lines
// OUT: named: a=2 b=1
// OUT-NEXT: anonymous: a=2 b=1
// OUT-NEXT: increment: a=1 b=1 n=2
